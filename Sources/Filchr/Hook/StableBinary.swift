import Foundation

/// Caminho estável do executável para os hooks, o statusline e o canal.
/// O settings.json do Claude guarda `~/.filchr/bin/Filchr`, um link simbólico para o binário real:
/// rebuild, troca de `.build` por `dist/Filchr.app` ou mudança de pasta só repontam o link (`Filchr install`),
/// sem reescrever o settings.json e sem deixar os hooks apontando para um arquivo que sumiu.
enum StableBinary {
    static var linkURL: URL { HookCommand.dir.appendingPathComponent("bin/Filchr") }

    /// Cria (ou repõe) o link para `target` e devolve o caminho a gravar no settings.json.
    /// Se algo der errado (disco, permissão), devolve o próprio `target`: o hook continua funcionando, só sem a proteção.
    @discardableResult
    static func ensureLink(to target: String, at link: URL = linkURL, fm: FileManager = .default) -> String {
        if URL(fileURLWithPath: target).standardizedFileURL.path == link.standardizedFileURL.path { return link.path }
        do {
            try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == target { return link.path }
            try? fm.removeItem(at: link)
            try fm.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: target))
            return link.path
        } catch {
            return target
        }
    }

    /// Para onde o link aponta hoje (nil se não existe ou está quebrado).
    static func resolvedTarget(of link: URL = linkURL, fm: FileManager = .default) -> String? {
        guard let dest = try? fm.destinationOfSymbolicLink(atPath: link.path), fm.isExecutableFile(atPath: dest) else { return nil }
        return dest
    }
}
