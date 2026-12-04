import Foundation

/// Adapter "real": lê JSON Lines de ~/.filchr/events.jsonl.
/// Um hook do Claude Code (ou script) faz append; decisões saem em ~/.filchr/decisions/<id>.
/// Sessão: {"id","tool","project","cwd","status":"working|waiting|done|error","toolName","command","message","manual","startedAt"}
/// Uso:    {"type":"usage","five":0.35,"fiveResets":<epoch>,"seven":0.67,"sevenResets":<epoch>}   (frações 0...1)
/// Remoção: {"type":"remove","id":"abc"}
final class FileEventProvider: SessionProvider {
    private let dir = HookCommand.dir
    private var eventsURL: URL { dir.appendingPathComponent("events.jsonl") }
    private var offset: UInt64 = 0
    private var source: DispatchSourceFileSystemObject?

    func start(onEvent: @escaping @MainActor (SessionEvent) -> Void) {
        let fm = FileManager.default
        try? fm.createDirectory(at: dir.appendingPathComponent("decisions"), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: eventsURL.path) { fm.createFile(atPath: eventsURL.path, contents: nil) }
        // Ignora histórico: só eventos novos. O pid permite ao hook saber se o app está vivo.
        offset = (try? fm.attributesOfItem(atPath: eventsURL.path)[.size] as? UInt64) ?? 0
        try? "\(getpid())".write(to: dir.appendingPathComponent("app.pid"), atomically: true, encoding: .utf8)
        // Reconstrói as sessões que ainda estão vivas (o Claude segue aberto), como estavam no último evento.
        // 16 MB, não 1 MB: com várias sessões ativas, 1 MB cobre minutos, e uma conversa parada mas aberta caía fora da janela.
        let tail = (try? Data(contentsOf: eventsURL, options: .mappedIfSafe).suffix(16_777_216)) ?? Data()
        for s in Self.recoverSessions(in: tail, isAlive: { ProcessProbe.isClaudeAlive($0) }) {
            Task { @MainActor in onEvent(.upsert(s)) }
        }
        // Recupera o último uso conhecido, para a porcentagem já aparecer ao abrir (a exibição descarta a janela vencida).
        // A janela cresce (64 KB, 1 MB, 16 MB): com muitos eventos depois do último uso, os 64 KB finais não o continham e a linha sumia.
        let all = (try? Data(contentsOf: eventsURL, options: .mappedIfSafe)) ?? Data()
        for window in [65_536, 1_048_576, 16_777_216] {
            if let u = Self.lastUsage(in: all.suffix(window)) { Task { @MainActor in onEvent(.usage(u)) }; break }
            if all.count <= window { break }
        }

        let fd = open(eventsURL.path, O_EVTONLY)
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend], queue: .main)
        src.setEventHandler { [weak self] in self?.readNew(onEvent) }
        src.setCancelHandler { close(fd) }
        src.resume()
        source = src
        readNew(onEvent)
    }

    func respond(sessionID: String, approve: Bool) {
        let url = dir.appendingPathComponent("decisions/\(sessionID)")
        try? (approve ? "approve" : "deny").write(to: url, atomically: true, encoding: .utf8)
    }

    private func readNew(_ onEvent: @escaping @MainActor (SessionEvent) -> Void) {
        guard let h = try? FileHandle(forReadingFrom: eventsURL) else { return }
        defer { try? h.close() }
        try? h.seek(toOffset: offset)
        guard let data = try? h.readToEnd(), !data.isEmpty else { return }
        offset += UInt64(data.count)
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            switch Self.parse(o) {
            case .some(let e): Task { @MainActor in onEvent(e) }
            case .none: continue
            }
        }
    }

    /// Sessões vivas no fim do histórico: o último estado de cada uma, menos as encerradas (remove) e as cujo processo
    /// do Claude não existe mais. Sem pid conhecido não há como saber se vive, então ficam de fora.
    static func recoverSessions(in data: Data, isAlive: (Int32) -> Bool) -> [AgentSession] {
        var last: [String: AgentSession] = [:]
        for line in data.split(separator: UInt8(ascii: "\n")) {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            switch parse(o) {
            case .upsert(let s)?: last[s.id] = s
            case .remove(let id)?: last[id] = nil
            default: break
            }
        }
        return last.values.filter { $0.pid > 0 && isAlive($0.pid) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// O último evento de uso num trecho do arquivo (a 1ª linha pode estar cortada, então é ignorada se não for JSON).
    static func lastUsage(in data: Data) -> UsageInfo? {
        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], o["type"] as? String == "usage",
                  case .usage(let u)? = parse(o) else { continue }
            return u
        }
        return nil
    }

    /// Traduz uma linha JSON em evento de domínio (separado para ser testável).
    static func parse(_ o: [String: Any], now: Date = .now) -> SessionEvent? {
        func date(_ v: Any?) -> Date? { (v as? Double).map { Date(timeIntervalSince1970: $0) } }
        switch o["type"] as? String {
        case "usage":
            guard let five = o["five"] as? Double else { return nil }
            return .usage(UsageInfo(fiveHour: five, fiveHourResetsAt: date(o["fiveResets"]),
                                    sevenDay: o["seven"] as? Double, sevenDayResetsAt: date(o["sevenResets"]), receivedAt: date(o["at"])))
        case "remove":
            return (o["id"] as? String).map { .remove(id: $0) }
        default:
            guard let id = o["id"] as? String else { return nil }
            return .upsert(AgentSession(
                id: id, tool: o["tool"] as? String ?? "Agent", project: o["project"] as? String ?? "?",
                cwd: o["cwd"] as? String ?? "", status: AgentStatus(rawValue: o["status"] as? String ?? "") ?? .working,
                toolName: o["toolName"] as? String ?? "", command: o["command"] as? String ?? "",
                message: o["message"] as? String ?? "", manual: o["manual"] as? Bool ?? false,
                transcript: o["transcript"] as? String ?? "", termApp: o["termApp"] as? String ?? "", orcaHandle: OrcaRoute.handle(o["orcaHandle"] as? String ?? "", termApp: o["termApp"] as? String ?? ""), pid: Int32((o["pid"] as? Int) ?? 0),
                preview: ApprovalPreview(json: o["preview"] as? [String: Any]), todo: TodoProgress(json: o["todos"] as? [String: Any]),
                phase: AgentPhase(rawValue: o["phase"] as? String ?? "") ?? (AgentStatus(rawValue: o["status"] as? String ?? "") == .working ? .thinking : .idle),
                startedAt: date(o["startedAt"]) ?? date(o["at"]) ?? now, askedAt: nil, updatedAt: date(o["at"]) ?? now))
        }
    }
}
