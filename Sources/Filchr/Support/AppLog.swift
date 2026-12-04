import Foundation

/// O registro do app: um arquivo de texto em `~/.filchr/logs/filchr.log`, com rotação (1 MB, 3 cópias). Serve para entender o que aconteceu quando
/// algo some ou quebra sem você estar olhando. Nunca grava segredos, títulos de PR nem texto de conversa: só eventos, contagens e erros.
final class AppLog: @unchecked Sendable {
    enum Level: String { case info = "INFO", warn = "WARN", error = "ERRO", health = "SAUDE" }

    static let defaultDirectory = HookCommand.dir.appendingPathComponent("logs")
    static let shared = AppLog(directory: defaultDirectory)

    private let directory: URL
    private let maxBytes: Int
    private let keep: Int
    private let lock = NSLock()
    private let now: () -> Date
    var file: URL { directory.appendingPathComponent("filchr.log") }

    init(directory: URL, maxBytes: Int = 1_000_000, keep: Int = 3, now: @escaping () -> Date = Date.init) {
        self.directory = directory; self.maxBytes = maxBytes; self.keep = keep; self.now = now
    }

    func write(_ level: Level, _ message: String) {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        rotateIfNeeded(fm)
        let stamp = ISO8601DateFormatter().string(from: now())
        let line = "\(stamp) [\(level.rawValue)] \(message.replacingOccurrences(of: "\n", with: " ⏎ "))\n"
        if let h = try? FileHandle(forWritingTo: file) { defer { try? h.close() }; _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)) }
        else { try? Data(line.utf8).write(to: file, options: .atomic); try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
    }

    func info(_ m: String) { write(.info, m) }
    func warn(_ m: String) { write(.warn, m) }
    func error(_ m: String) { write(.error, m) }

    private func rotateIfNeeded(_ fm: FileManager) {
        guard let size = (try? fm.attributesOfItem(atPath: file.path))?[.size] as? Int, size >= maxBytes else { return }
        for i in stride(from: keep - 1, through: 1, by: -1) {
            let from = directory.appendingPathComponent("filchr.log.\(i)"), to = directory.appendingPathComponent("filchr.log.\(i + 1)")
            try? fm.removeItem(at: to); try? fm.moveItem(at: from, to: to)
        }
        let first = directory.appendingPathComponent("filchr.log.1")
        try? fm.removeItem(at: first); try? fm.moveItem(at: file, to: first)
        try? fm.removeItem(at: directory.appendingPathComponent("filchr.log.\(keep + 1)"))
    }

    /// As últimas linhas (para mostrar nos Ajustes).
    func tail(_ lines: Int = 40) -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Array(text.split(separator: "\n").suffix(lines)).map(String.init)
    }
}

/// Um arquivo "rodando" que existe enquanto o app está vivo. Se ele ainda está lá na próxima abertura, a última execução terminou de forma
/// inesperada (queda, travamento ou desligamento forçado). Sinais de encerramento normal (SIGTERM, SIGHUP, SIGINT) o removem.
struct RunMarker {
    let url: URL
    var pid: () -> Int32 = { getpid() }
    var isAlive: (Int32) -> Bool = { $0 > 1 && kill($0, 0) == 0 }

    struct Previous: Equatable { let pid: Int32; let startedAt: Date }

    /// Marca esta execução como em curso e diz como terminou a anterior (nil = terminou bem, ou é a primeira vez).
    @discardableResult
    func begin(now: Date = Date()) -> Previous? {
        var previous: Previous?
        if let text = try? String(contentsOf: url, encoding: .utf8) {
            let parts = text.split(separator: " ").map(String.init)
            if parts.count == 2, let p = Int32(parts[0]), let t = Double(parts[1]), p != pid(), !isAlive(p) { previous = Previous(pid: p, startedAt: Date(timeIntervalSince1970: t)) }
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? "\(pid()) \(now.timeIntervalSince1970)".write(to: url, atomically: true, encoding: .utf8)
        return previous
    }

    func end() { try? FileManager.default.removeItem(at: url) }
}
