import Foundation

/// A lista de terminais que o app reabre ao iniciar. Guarda só tipo e pasta: nada do que foi digitado nem da tela.
enum TerminalRestore {
    struct Entry: Codable, Equatable {
        let kind: TerminalSession.Kind
        let directory: String
        /// A conversa do Claude que rodava neste terminal (nil: não se sabe, e o Claude retoma a última da pasta).
        let sessionID: String?
        init(kind: TerminalSession.Kind, directory: String, sessionID: String? = nil) { self.kind = kind; self.directory = directory; self.sessionID = sessionID }
        private enum CodingKeys: String, CodingKey { case kind, directory, sessionID }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            kind = try c.decode(String.self, forKey: .kind) == "claude" ? .claude : .shell
            directory = try c.decode(String.self, forKey: .directory)
            sessionID = try c.decodeIfPresent(String.self, forKey: .sessionID)
        }
        func encode(to e: Encoder) throws {
            var c = e.container(keyedBy: CodingKeys.self)
            try c.encode(kind == .claude ? "claude" : "shell", forKey: .kind); try c.encode(directory, forKey: .directory)
            try c.encodeIfPresent(sessionID, forKey: .sessionID)
        }
    }
    static let key = "filchr.terminals.restore.v1"
    static func save(_ entries: [Entry], to d: UserDefaults) { d.set(try? JSONEncoder().encode(entries), forKey: key) }
    static func load(from d: UserDefaults) -> [Entry] { d.data(forKey: key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? [] }
}
