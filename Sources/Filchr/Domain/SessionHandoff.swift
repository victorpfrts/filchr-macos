import Foundation
import Darwin

/// "Continuar no Filchr" para uma conversa que roda fora (Terminal.app, Orca…): o Filchr encerra o Claude de fora com cuidado e retoma a MESMA conversa
/// (`claude --resume <id>`) num terminal dele. O que passa de um dono para o outro é a identidade da conversa (o id no transcript), não o processo.
enum HandoffPlan: Equatable {
    case ready                       // parada, esperando você: dá para mover agora
    case waitForTurn                 // trabalhando: o caminho seguro é esperar o turno acabar
    case blockedByApproval           // pedindo permissão: encerrar agora perderia a decisão que ela espera
    case unavailable(String)         // não dá, e o motivo
}

enum SessionHandoff {
    static let terminateGrace: Duration = .seconds(5)
    static let forceGrace: Duration = .seconds(2)

    /// O que fazer com esta sessão. Nunca sugere agir sobre trabalho em andamento sem você pedir.
    static func plan(for s: AgentSession, inFilchrTerminal: Bool, inPtyd: Bool, isOwnClaude: (Int32) -> Bool) -> HandoffPlan {
        if inFilchrTerminal { return .unavailable("Esta conversa já está num terminal do Filchr.") }
        if inPtyd { return .unavailable("Esta conversa já vive no ptyd: use \u{201C}Mostrar\u{201D} em Ajustes › Terminais em segundo plano.") }
        guard s.pid > 1 else { return .unavailable("A sessão não informou qual processo é o Claude (ela abriu antes de o Filchr saber disso). Feche-a no terminal de origem e retome pelo histórico.") }
        guard !s.cwd.isEmpty else { return .unavailable("A sessão não informou a pasta onde roda.") }
        guard isOwnClaude(s.pid) else { return .unavailable("O processo desta sessão não é mais um Claude seu (ela já pode ter fechado).") }
        switch s.status {
        case .waitingApproval: return .blockedByApproval
        case .working: return .waitForTurn
        case .done, .error: return .ready
        }
    }

    enum Result: Equatable { case moved, notClaude, stillRunning, openFailed }

    /// As ações com efeito, trocáveis nos testes.
    struct Deps {
        var isOwnClaude: (Int32) -> Bool
        var signal: (Int32, Int32) -> Void
        var isAlive: (Int32) -> Bool
        var open: (_ id: String, _ cwd: String) -> Bool
        var dismiss: (String) -> Void
        var sleep: (Duration) async -> Void

        static func live(open: @escaping (String, String) -> Bool, dismiss: @escaping (String) -> Void) -> Deps {
            Deps(isOwnClaude: ProcessProbe.isOwnClaude, signal: { _ = kill($0, $1) },
                 isAlive: { kill($0, 0) == 0 || errno == EPERM }, open: open, dismiss: dismiss, sleep: { try? await Task.sleep(for: $0) })
        }
    }

    /// Encerra o Claude de fora (SIGTERM; `force` usa SIGKILL), espera ele sumir e só então abre a conversa no Filchr e tira o card de fora.
    /// `stillRunning`: não saiu no prazo. Quem chama pergunta antes de forçar: o Filchr nunca força sozinho.
    /// Na thread principal do começo ao fim: `open` cria um terminal (AppKit) e `dismiss` mexe na lista de sessões, e depois de cada `await` uma função sem
    /// isolamento continuaria num pool de segundo plano (foi o que derrubou o app).
    @MainActor
    static func run(_ s: AgentSession, force: Bool = false, deps: Deps) async -> Result {
        guard deps.isOwnClaude(s.pid) else { return .notClaude }
        deps.signal(s.pid, force ? SIGKILL : SIGTERM)
        let step: Duration = .milliseconds(100)
        let total = force ? forceGrace : terminateGrace
        var waited: Duration = .zero
        while deps.isAlive(s.pid), waited < total { await deps.sleep(step); waited += step }
        if deps.isAlive(s.pid) { return .stillRunning }
        guard deps.open(s.id, s.cwd) else { return .openFailed }
        deps.dismiss(s.id)
        return .moved
    }
}

extension ProcessProbe {
    /// O pid é um `claude` do mesmo usuário do app (nunca age sobre processo alheio).
    static func isOwnClaude(_ pid: Int32) -> Bool {
        guard pid > 1, looksLikeClaude(pid) else { return false }
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return false }
        return info.pbi_uid == getuid()
    }
}

/// As conversas que o dono pediu para mover "quando terminar". Cada mudança nas sessões reavalia: parou (turno concluído), move; sumiu ou deixou de poder, descarta.
@MainActor
final class HandoffQueue: ObservableObject {
    static let shared = HandoffQueue()
    @Published private(set) var waiting: [String: Date] = [:]      // id da sessão → desde quando
    static let expiresAfter: TimeInterval = 2 * 3600

    var plan: (AgentSession) -> HandoffPlan = { _ in .unavailable("não configurado") }
    var perform: (AgentSession) -> Void = { _ in }
    var now: () -> Date = Date.init

    func wait(_ id: String) { waiting[id] = now() }
    func cancel(_ id: String) { waiting[id] = nil }
    func isWaiting(_ id: String) -> Bool { waiting[id] != nil }

    func evaluate(_ sessions: [AgentSession]) {
        for (id, since) in waiting {
            guard now().timeIntervalSince(since) < Self.expiresAfter, let s = sessions.first(where: { $0.id == id }) else { waiting[id] = nil; continue }
            switch plan(s) {
            case .ready: waiting[id] = nil; perform(s)
            case .waitForTurn, .blockedByApproval: continue
            case .unavailable: waiting[id] = nil
            }
        }
    }
}

extension ShellState {
    /// Abre a conversa (`claude --resume <id>`) num terminal do Filchr, na pasta dela. false: a pasta não existe mais.
    @discardableResult
    func continueConversation(id: String, cwd: String) -> Bool {
        resume(ConversationSummary(id: id, path: "", cwd: cwd, title: "", updatedAt: .now, bytes: 0))
    }
}
