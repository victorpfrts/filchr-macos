import Foundation

/// Compatibilidade com o nome antigo (AgentNotch): variáveis de ambiente, pasta de dados, preferências e canal MCP.
/// Pode sair quando ninguém mais tiver instalação ou sessão do nome antigo.
enum Legacy {
    static let oldDirName = ".agentnotch"
    static let newDirName = ".filchr"
    static let oldDefaultsDomain = "AgentNotch"      // sem bundle, o macOS usa o nome do executável como domínio
    static let oldDefaultsPrefix = "agentnotch."
    static let newDefaultsPrefix = "filchr."
    static let oldChannelSource = "agentnotch"

    /// FILCHR_<nome>, com AGENTNOTCH_<nome> como reserva.
    static func env(_ name: String, in environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        environment["FILCHR_" + name] ?? environment["AGENTNOTCH_" + name]
    }

    /// Move ~/.agentnotch para ~/.filchr na primeira execução e deixa um atalho no lugar: sessões do Claude abertas
    /// antes da migração ainda chamam o executável antigo, que continua gravando em ~/.agentnotch.
    @discardableResult
    static func migrateDataDir(home: URL = FileManager.default.homeDirectoryForCurrentUser, fm: FileManager = .default) -> Bool {
        let old = home.appendingPathComponent(oldDirName), new = home.appendingPathComponent(newDirName)
        guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { return false }
        guard (try? fm.moveItem(at: old, to: new)) != nil else { return false }
        try? fm.createSymbolicLink(at: old, withDestinationURL: new)
        return true
    }

    /// Copia as preferências do domínio antigo para o novo, trocando o prefixo das chaves. Nunca sobrescreve.
    static func migrateDefaults(into defaults: UserDefaults = .standard, from oldDomain: [String: Any]? = nil) {
        let old = oldDomain ?? UserDefaults.standard.persistentDomain(forName: oldDefaultsDomain) ?? [:]
        for (key, value) in old where key.hasPrefix(oldDefaultsPrefix) {
            let new = newDefaultsPrefix + key.dropFirst(oldDefaultsPrefix.count)
            if defaults.object(forKey: new) == nil { defaults.set(value, forKey: new) }
        }
    }

    /// O binário solto (swift run) grava no domínio "Filchr"; o .app, em com.victorfrts.filchr. Ao abrir o .app,
    /// completa o que faltar com as chaves filchr.* do domínio do binário solto. Nunca sobrescreve, então repetir é inofensivo.
    static let looseBinaryDomain = "Filchr"
    static func migrateLooseBinaryDefaults(into defaults: UserDefaults = .standard, from domain: [String: Any]? = nil, bundleID: String? = Bundle.main.bundleIdentifier) {
        guard bundleID != nil, bundleID != looseBinaryDomain else { return }       // só faz sentido dentro do .app
        let old = domain ?? UserDefaults.standard.persistentDomain(forName: looseBinaryDomain) ?? [:]
        for (key, value) in old where key.hasPrefix(newDefaultsPrefix) && defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}
