import Foundation
import CryptoKit

/// Limites de leitura e edição de arquivos (ADR 2026-10-07). Um só lugar para ajustar.
enum FileLimits {
    static let maxBytes = 1_000_000            // maior arquivo que abre
    static let sniffBytes = 8 * 1024           // quanto se olha do começo para decidir se é binário
    static let maxTreeEntries = 20_000         // arquivos listados na árvore de um projeto
}

/// A "marca" do arquivo no disco: com ela se sabe se outro programa (o Claude, um git checkout) mexeu depois que o Filchr leu.
struct FileMark: Equatable {
    let modified: Date
    let size: Int
    let digest: String          // SHA-256 do conteúdo

    static func digest(of data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// Lê data, tamanho e hash do arquivo agora. nil = não existe ou não dá para ler.
    static func read(at url: URL) -> FileMark? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attrs[.modificationDate] as? Date, let size = (attrs[.size] as? NSNumber)?.intValue else { return nil }
        guard size <= FileLimits.maxBytes, let data = try? Data(contentsOf: url) else { return FileMark(modified: date, size: size, digest: "") }
        return FileMark(modified: date, size: data.count, digest: digest(of: data))
    }

    /// Só data e tamanho (barato, para olhar de tempos em tempos). Igual não prova que o conteúdo é igual; diferente prova que mudou.
    static func quick(at url: URL) -> (modified: Date, size: Int)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attrs[.modificationDate] as? Date, let size = (attrs[.size] as? NSNumber)?.intValue else { return nil }
        return (date, size)
    }
}

/// Por que um arquivo não abre (ou não grava). Cada caso vira uma mensagem própria na tela.
enum FileBlock: Equatable {
    case outsideProject
    case missing
    case isFolder
    case noPermission
    case tooLarge(Int)
    case binary
    case notUTF8
    case unreadable(String)
}

/// Regras puras sobre arquivos: o caminho tem de estar dentro do projeto, o conteúdo tem de ser texto UTF-8 pequeno.
enum FilePolicy {
    /// O caminho real (links simbólicos resolvidos) de `relative` dentro de `root`. nil = cai fora do projeto.
    static func resolve(root: String, relative: String) -> URL? {
        guard !relative.hasPrefix("/"), !relative.isEmpty else { return nil }          // um caminho relativo nunca começa com /
        let rootURL = URL(fileURLWithPath: root).resolvingSymlinksInPath().standardizedFileURL
        let url = rootURL.appendingPathComponent(relative).resolvingSymlinksInPath().standardizedFileURL
        let prefix = rootURL.path.hasSuffix("/") ? rootURL.path : rootURL.path + "/"
        return url.path.hasPrefix(prefix) ? url : nil
    }

    /// Decide pelo conteúdo: grande demais, binário (byte nulo no começo) ou UTF-8 inválido. nil = é texto que pode abrir.
    static func classify(_ data: Data) -> FileBlock? {
        if data.count > FileLimits.maxBytes { return .tooLarge(data.count) }
        if data.prefix(FileLimits.sniffBytes).contains(0) { return .binary }
        if String(data: data, encoding: .utf8) == nil { return .notUTF8 }
        return nil
    }

    /// Quebras de linha misturadas (CRLF e LF no mesmo arquivo, ou um CR solto). Regravar um arquivo assim uniformizaria tudo e encheria o diff
    /// do git de linhas que não eram para mudar: ele abre, mas só para ler.
    static func hasMixedLineEndings(_ data: Data) -> Bool {
        var crlf = 0, lf = 0, cr = 0, prev: UInt8 = 0
        for b in data {
            if b == 0x0A { if prev == 0x0D { crlf += 1; cr -= 1 } else { lf += 1 } }
            else if b == 0x0D { cr += 1 }
            prev = b
        }
        return cr > 0 || (crlf > 0 && lf > 0)
    }

    /// Marcas de conflito de merge no texto (o arquivo abre, mas só para ler).
    static func hasConflictMarkers(_ text: String) -> Bool {
        var open = false, mid = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.hasPrefix("<<<<<<< ") { open = true }
            else if open, line.hasPrefix("=======") { mid = true }
            else if open, mid, line.hasPrefix(">>>>>>> ") { return true }
        }
        return false
    }
}

/// Um arquivo de texto lido do disco, pronto para mostrar. O texto vem com quebras de linha "\n" e sem BOM; `crlf` e `bom` dizem como regravar.
struct FileContent: Equatable {
    let url: URL
    let text: String
    let mark: FileMark
    let crlf: Bool
    let bom: Bool
    let readOnlyReason: String?          // nil = pode editar
}

enum FileLoad: Equatable {
    case text(FileContent)
    case blocked(FileBlock)
}

enum FileLoader {
    static let utf8BOM = Data([0xEF, 0xBB, 0xBF])

    /// Lê um arquivo do projeto. Mexe em disco: chamar fora da thread principal. `readOnly`: o lugar onde está não edita (a pílula).
    nonisolated static func load(root: String, relative: String, readOnly: Bool = false) -> FileLoad {
        guard let url = FilePolicy.resolve(root: root, relative: relative) else { return .blocked(.outsideProject) }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { return .blocked(.missing) }
        if isDir.boolValue { return .blocked(.isFolder) }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let date = attrs[.modificationDate] as? Date, let size = (attrs[.size] as? NSNumber)?.intValue else { return .blocked(.unreadable("não foi possível ler os dados do arquivo")) }
        if size > FileLimits.maxBytes { return .blocked(.tooLarge(size)) }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .blocked(.noPermission) }
        let data: Data
        do { data = try Data(contentsOf: url) } catch { return .blocked(.unreadable(error.localizedDescription)) }
        if let block = FilePolicy.classify(data) { return .blocked(block) }
        let bom = data.starts(with: utf8BOM)
        guard var text = String(data: bom ? data.dropFirst(utf8BOM.count) : data, encoding: .utf8) else { return .blocked(.notUTF8) }
        let crlf = text.contains("\r\n")
        if crlf { text = text.replacingOccurrences(of: "\r\n", with: "\n") }
        let reason: String?
        if FilePolicy.hasConflictMarkers(text) { reason = "Conflito de merge: resolva fora do Filchr." }
        else if FilePolicy.hasMixedLineEndings(data) { reason = "Quebras de linha mistas (CRLF e LF): editar aqui as uniformizaria. Edite fora do Filchr." }
        else if readOnly { reason = "Somente leitura aqui. Abra a tela cheia para editar." }
        else if !FileManager.default.isWritableFile(atPath: url.path) { reason = "Sem permissão para gravar neste arquivo." }
        else { reason = nil }
        return .text(FileContent(url: url, text: text, mark: FileMark(modified: date, size: data.count, digest: FileMark.digest(of: data)), crlf: crlf, bom: bom, readOnlyReason: reason))
    }
}

enum WriteResult: Equatable {
    case saved(FileMark)
    case conflict(diskMissing: Bool)       // o arquivo mudou (ou sumiu) no disco depois que foi lido
    case failed(String)
}

/// A única porta por onde o Filchr grava em arquivos do usuário (ADR 2026-10-07). Só ela escreve; a política decide antes.
protocol FileWriting: Sendable {
    /// Grava `text` no arquivo. Sem `overwrite`, só grava se a marca no disco ainda for `expecting` (concorrência otimista).
    func write(text: String, root: String, relative: String, expecting: FileMark, crlf: Bool, bom: Bool, overwrite: Bool) -> WriteResult
}

struct DiskFileWriter: FileWriting {
    func write(text: String, root: String, relative: String, expecting: FileMark, crlf: Bool, bom: Bool, overwrite: Bool) -> WriteResult {
        guard let url = FilePolicy.resolve(root: root, relative: relative) else { return .failed("o arquivo está fora da pasta do projeto") }
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if exists, isDir.boolValue { return .failed("o caminho é uma pasta") }
        if !overwrite {
            guard exists else { return .conflict(diskMissing: true) }
            guard let now = FileMark.read(at: url) else { return .failed("não foi possível ler o arquivo antes de gravar") }
            if now.digest != expecting.digest || now.size != expecting.size { return .conflict(diskMissing: false) }
        }
        var body = crlf ? text.replacingOccurrences(of: "\n", with: "\r\n") : text
        if !crlf, text.contains("\r\n") { body = text }
        var data = Data(body.utf8)
        if bom { data = FileLoader.utf8BOM + data }
        if data.count > FileLimits.maxBytes { return .failed("o arquivo passaria de \(FileLimits.maxBytes / 1_000_000) MB") }

        let tmp = url.deletingLastPathComponent().appendingPathComponent(".filchr-\(UUID().uuidString).tmp")
        do {
            try data.write(to: tmp)
            if exists, let perms = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.posixPermissions] {
                try FileManager.default.setAttributes([.posixPermissions: perms], ofItemAtPath: tmp.path)
            }
            if exists { _ = try FileManager.default.replaceItemAt(url, withItemAt: tmp) }
            else { try FileManager.default.moveItem(at: tmp, to: url) }
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return .failed(error.localizedDescription)
        }
        guard let mark = FileMark.read(at: url) else { return .failed("gravou, mas não foi possível reler o arquivo") }
        return .saved(mark)
    }
}

/// Mensagens de cada motivo de um arquivo não abrir. Puro: a tela só desenha.
enum FilePresentation {
    struct Message: Equatable { let title: String; let detail: String?; let canReveal: Bool }

    static func message(for b: FileBlock, name: String) -> Message {
        switch b {
        case .outsideProject: return Message(title: "Fora das suas pastas", detail: "O Filchr só abre o que está dentro das pastas que você adicionou.", canReveal: false)
        case .missing: return Message(title: "O arquivo não existe mais", detail: "Pode ter sido removido ou renomeado, por exemplo numa troca de branch.", canReveal: false)
        case .isFolder: return Message(title: "Isto é uma pasta", detail: nil, canReveal: true)
        case .noPermission: return Message(title: "Sem permissão para ler", detail: "O macOS negou a leitura de \(name).", canReveal: true)
        case .tooLarge(let n): return Message(title: "Não exibido: arquivo grande", detail: "\(name) tem \(sizeText(n)). O limite de leitura é \(FileLimits.maxBytes / 1_000_000) MB.", canReveal: true)
        case .binary: return Message(title: "Não exibido: arquivo binário", detail: "Só arquivos de texto abrem aqui.", canReveal: true)
        case .notUTF8: return Message(title: "Não exibido: codificação desconhecida", detail: "\(name) não é UTF-8. Para não mostrar caracteres trocados, o arquivo não abre.", canReveal: true)
        case .unreadable(let why): return Message(title: "Não foi possível ler o arquivo", detail: why, canReveal: true)
        }
    }

    static func sizeText(_ bytes: Int) -> String {
        bytes >= 1_000_000 ? String(format: "%.1f MB", Double(bytes) / 1_000_000).replacingOccurrences(of: ".", with: ",")
            : bytes >= 1_000 ? "\(bytes / 1_000) KB" : "\(bytes) B"
    }
}
