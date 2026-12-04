import Foundation

/// Qual arquivo de qual projeto está aberto no visualizador.
struct FileTarget: Equatable {
    let root: String
    let relative: String
    var name: String { (relative as NSString).lastPathComponent }
}

/// O arquivo aberto na tela cheia: o texto na tela, se há alterações e o que acontece ao salvar (ADR 2026-10-07).
/// O texto abre já editável. Só grava com `save()` (⌘S), e nunca por cima de uma mudança feita por outro programa sem confirmação.
@MainActor
final class FileViewerStore: ObservableObject {
    enum State: Equatable { case idle, loading, loaded, blocked(FileBlock) }
    enum Banner: Equatable {
        case saved
        case conflict(diskMissing: Bool)       // mudou (ou sumiu) no disco e há alterações suas
        case confirmOverwrite                  // "Salvar por cima": segunda confirmação
        case saveFailed(String)
        case reloaded                          // mudou no disco sem alterações suas: recarregado
        case confirmLeave                      // há alterações e você pediu para sair
    }
    enum Pending: Equatable { case open(FileTarget), close }
    /// "Ver diferenças" do conflito: o que está no disco contra o seu texto.
    enum Comparison: Equatable { case loading, ready(FileDiff), tooLarge, unavailable(String) }
    enum Leave { case save, discard, keepEditing }

    @Published private(set) var state: State = .idle
    @Published private(set) var target: FileTarget?
    @Published private(set) var content: FileContent?
    @Published private(set) var text = ""
    @Published private(set) var banner: Banner?
    @Published private(set) var isSaving = false
    @Published private(set) var comparison: Comparison?
    /// Aumenta quando o texto é trocado por código (abrir, recarregar, descartar): o campo de texto só se reescreve quando isto muda, para não pular o cursor enquanto se digita.
    @Published private(set) var textVersion = 0
    private(set) var pending: Pending?

    var isDirty: Bool { content.map { $0.text != text } ?? false }
    var readOnlyReason: String? { content?.readOnlyReason }
    var canEdit: Bool { state == .loaded && content?.readOnlyReason == nil }
    var isOpen: Bool { state != .idle }

    private let loader: @Sendable (FileTarget, Bool) -> FileLoad
    private let writer: FileWriting
    private let markReader: @Sendable (URL) -> FileMark?
    private var generation = 0
    private var readOnlyOpen = false
    private var proceedAfterSave = false
    private var afterClose: (() -> Void)?          // o que fazer depois de fechar (por exemplo abrir um diff)
    private var announceReload = false          // a próxima leitura é uma recarga por mudança externa: avisar

    init(loader: @escaping @Sendable (FileTarget, Bool) -> FileLoad = { FileLoader.load(root: $0.root, relative: $0.relative, readOnly: $1) },
         writer: FileWriting = DiskFileWriter(),
         markReader: @escaping @Sendable (URL) -> FileMark? = { FileMark.read(at: $0) }) {
        self.loader = loader; self.writer = writer; self.markReader = markReader
    }

    // MARK: abrir e fechar

    /// Abre sem perguntar (descarta o que estiver na tela). `readOnly`: a tela onde abriu não edita (a pílula).
    func open(_ t: FileTarget, readOnly: Bool = false, announceReload: Bool = false) {
        generation += 1
        let mine = generation
        self.announceReload = announceReload
        target = t; readOnlyOpen = readOnly; state = .loading; banner = nil; comparison = nil; pending = nil; content = nil; text = ""; textVersion += 1
        let read = loader
        Task { [weak self] in
            let result = await Task.detached { read(t, readOnly) }.value
            guard let self, self.generation == mine else { return }
            self.apply(result)
        }
    }

    private func apply(_ load: FileLoad) {
        switch load {
        case .text(let c):
            content = c; text = c.text; state = .loaded; textVersion += 1
            if announceReload { banner = .reloaded }
        case .blocked(let b): content = nil; text = ""; state = .blocked(b); textVersion += 1
        }
    }

    /// Abrir outro arquivo: com alterações, pergunta antes.
    func requestOpen(_ t: FileTarget, readOnly: Bool = false) {
        if t == target, state != .idle { return }
        if isDirty { pending = .open(t); banner = .confirmLeave; readOnlyOpen = readOnly } else { open(t, readOnly: readOnly) }
    }

    /// Voltar ao terminal: com alterações, pergunta antes.
    func requestClose(then: (() -> Void)? = nil) {
        if isDirty { pending = .close; banner = .confirmLeave; afterClose = then } else { close(); then?() }
    }

    func close() {
        generation += 1
        state = .idle; target = nil; content = nil; text = ""; banner = nil; comparison = nil; pending = nil; proceedAfterSave = false; afterClose = nil; textVersion += 1
    }

    func resolveLeave(_ choice: Leave) {
        guard pending != nil else { return }
        switch choice {
        case .keepEditing: pending = nil; banner = nil; afterClose = nil
        case .discard: proceed()
        case .save: proceedAfterSave = true; save()
        }
    }

    private func proceed() {
        let p = pending; pending = nil; proceedAfterSave = false
        switch p {
        case .open(let t): open(t, readOnly: readOnlyOpen)
        case .close: let then = afterClose; close(); then?()
        case nil: break
        }
    }

    // MARK: editar e salvar

    func edit(_ new: String) {
        guard canEdit, new != text else { return }
        text = new
        if banner == .saved || banner == .reloaded { banner = nil }
    }

    func discardChanges() {
        guard let c = content else { return }
        text = c.text; textVersion += 1
        if banner == .confirmLeave { banner = nil; pending = nil }
    }

    func askOverwrite() { if case .conflict = banner { banner = .confirmOverwrite } }
    func cancelOverwrite() { if banner == .confirmOverwrite { banner = .conflict(diskMissing: false) } }

    func clearSavedBanner() { if banner == .saved { banner = nil } }

    func save(overwrite: Bool = false) {
        guard canEdit, let c = content, let t = target, !isSaving else { return }
        guard isDirty || overwrite else { if proceedAfterSave { proceed() }; return }
        isSaving = true
        let body = text, w = writer
        Task { [weak self] in
            let result = await Task.detached { w.write(text: body, root: t.root, relative: t.relative, expecting: c.mark, crlf: c.crlf, bom: c.bom, overwrite: overwrite) }.value
            guard let self else { return }
            self.isSaving = false
            guard self.target == t else { return }          // trocou de arquivo enquanto gravava: o resultado não é desta tela
            switch result {
            case .saved(let mark):
                self.comparison = nil
                self.content = FileContent(url: c.url, text: body, mark: mark, crlf: c.crlf, bom: c.bom, readOnlyReason: nil)
                self.banner = .saved
                if self.proceedAfterSave { self.proceed() }
            case .conflict(let missing):
                self.proceedAfterSave = false; self.banner = .conflict(diskMissing: missing)
            case .failed(let why):
                self.proceedAfterSave = false; self.banner = .saveFailed(why)
            }
        }
    }

    /// Compara o que está no disco agora com o seu texto (para decidir entre recarregar e salvar por cima).
    func showComparison() {
        guard let t = target, canEdit else { return }
        comparison = .loading
        let mine = text, read = loader, ro = readOnlyOpen, gen = generation
        Task { [weak self] in
            let result: Comparison = await Task.detached {
                switch read(t, ro) {
                case .blocked(.missing): return .unavailable("O arquivo não existe mais no disco.")
                case .blocked: return .unavailable("Não foi possível ler o arquivo do disco.")
                case .text(let disk):
                    return TextDiff.fileDiff(old: disk.text, new: mine, path: t.relative).map { .ready($0) } ?? .tooLarge
                }
            }.value
            guard let self, self.generation == gen, self.comparison == .loading else { return }
            self.comparison = result
        }
    }

    func hideComparison() { comparison = nil }

    /// Descarta o seu texto e relê o arquivo do disco.
    func reloadFromDisk() {
        guard let t = target else { return }
        open(t, readOnly: readOnlyOpen)
    }

    // MARK: mudança feita por outro programa

    /// Olha o disco: se o arquivo mudou desde a leitura, recarrega (sem alterações suas) ou avisa (com alterações suas). Chamar de tempos em tempos e ao voltar o foco ao app.
    func checkExternal() async {
        guard state == .loaded, let c = content, let t = target, !isSaving else { return }
        if case .conflict = banner { return }
        if banner == .confirmOverwrite || banner == .confirmLeave { return }
        let read = markReader, url = c.url
        let now = await Task.detached { read(url) }.value
        guard self.target == t, self.content == c, !isSaving else { return }          // algo mudou enquanto olhava
        guard let now else {
            if isDirty { banner = .conflict(diskMissing: true) } else { generation += 1; content = nil; text = ""; state = .blocked(.missing); textVersion += 1 }
            return
        }
        guard now.digest != c.mark.digest || now.size != c.mark.size else { return }
        if isDirty { banner = .conflict(diskMissing: false) }
        else { open(t, readOnly: readOnlyOpen, announceReload: true) }
    }
}
