import Foundation

/// Simula agentes para validar a UI: fila de aprovações, conclusões e uso subindo.
final class MockProvider: SessionProvider {
    private var handler: (@MainActor (SessionEvent) -> Void)?
    private var timer: Timer?
    private var usage = 0.78
    private var sessions: [AgentSession] = [
        .init(id: "1", project: "agent-notch", cwd: NSHomeDirectory(), status: .working, toolName: "Edit", command: "OrderService.cs", startedAt: .now.addingTimeInterval(-761), updatedAt: .now),
        .init(id: "2", project: "acme-app", cwd: NSHomeDirectory(), status: .working, toolName: "Bash", command: "swift build", startedAt: .now.addingTimeInterval(-483), updatedAt: .now.addingTimeInterval(-5)),
        .init(id: "3", project: "api-gateway", cwd: NSHomeDirectory(), status: .done, message: "Concluído: 14 testes passando", startedAt: .now.addingTimeInterval(-1880), updatedAt: .now.addingTimeInterval(-60)),
    ]
    private let risky = [("Bash", "git push --force origin main"), ("Bash", "rm -rf .build"), ("Write", "/Users/x/app/.env")]
    private let normal = [("Bash", "npm test"), ("Edit", "Program.cs"), ("Bash", "git commit -m wip")]

    func start(onEvent: @escaping @MainActor (SessionEvent) -> Void) {
        handler = onEvent
        Task { @MainActor in
            self.sessions.forEach { onEvent(.upsert($0)) }
            onEvent(.usage(UsageInfo(fiveHour: self.usage, fiveHourResetsAt: .now.addingTimeInterval(8280))))
        }
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
    }

    func respond(sessionID: String, approve: Bool) {
        guard let i = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[i].status = .working
    }

    private func tick() {
        usage = min(0.97, usage + 0.02)
        let u = UsageInfo(fiveHour: usage, fiveHourResetsAt: .now.addingTimeInterval(8280))
        Task { @MainActor in self.handler?(.usage(u)) }
        guard let i = sessions.indices.filter({ sessions[$0].status == .working }).randomElement() else { return }
        sessions[i].updatedAt = .now
        switch Int.random(in: 0..<4) {
        case 0: let r = (risky + normal).randomElement()!; sessions[i].status = .waitingApproval; sessions[i].toolName = r.0; sessions[i].command = r.1
        case 1: sessions[i].status = .done; sessions[i].toolName = ""; sessions[i].message = "Concluído: testes passando"
        default: break
        }
        let s = sessions[i]
        Task { @MainActor in self.handler?(.upsert(s)) }
    }
}
