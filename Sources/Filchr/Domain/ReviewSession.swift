import Foundation

/// A revisão em andamento de um repositório: os comentários (salvos em disco), a linha que está sendo comentada e o envio ao Claude.
@MainActor
final class ReviewSession: ObservableObject {
    struct Compose: Equatable { var path: String; var side: ReviewComment.Side; var line: Int; var quote: [String] }
    struct Status: Equatable { var text: String; var isError: Bool }

    /// Sem repositório: serve de valor padrão às telas que não têm revisão (a comparação do conflito).
    static let inactive = ReviewSession(repo: "")

    let repo: String
    @Published private(set) var comments: [ReviewComment]
    @Published private(set) var staleIDs: Set<UUID> = []
    @Published var composing: Compose?
    @Published var draftText = ""
    @Published var previewing = false
    @Published private(set) var status: Status?
    @Published private(set) var sending = false

    private let store: ReviewStore
    var sessions: () -> [AgentSession]
    var titleFor: (AgentSession) -> String? = { _ in nil }
    var routeFor: (AgentSession) -> MessageRoute? = { MessageRouter.route(for: $0) }
    var canTypeNow: (AgentSession) -> Bool = { MessageRouter.canTypeNow($0) }
    var deliver: (String, AgentSession) async -> Result<Void, TerminalSender.Failure> = { await MessageRouter.send($0, to: $1) }
    var now: () -> Date = Date.init

    init(repo: String, store: ReviewStore = ReviewStore(), sessions: @escaping () -> [AgentSession] = { [] }) {
        self.repo = repo; self.store = store; self.sessions = sessions
        comments = repo.isEmpty ? [] : store.load(repo: repo)
    }

    var isActive: Bool { !repo.isEmpty }
    var pending: [ReviewComment] { comments.filter { !$0.isSent } }
    func comments(in path: String) -> [ReviewComment] { comments.filter { $0.path == path } }

    // MARK: comentar

    func startComposing(path: String, line: DiffLine) {
        let side: ReviewComment.Side = line.kind == .removed ? .old : .new
        guard let n = side == .new ? line.newNumber : line.oldNumber else { return }
        let target = Compose(path: path, side: side, line: n, quote: [line.text])
        composing = composing == target ? nil : target
        draftText = ""
    }

    func commit() {
        guard let c = composing else { return }
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        comments.append(ReviewComment(path: c.path, side: c.side, line: c.line, endLine: c.line, quote: c.quote, text: text, createdAt: now()))
        composing = nil; draftText = ""; status = nil; previewing = false
        persist()
    }

    func cancelComposing() { composing = nil; draftText = "" }

    func remove(_ id: UUID) { comments.removeAll { $0.id == id }; staleIDs.remove(id); persist(); if pending.isEmpty { previewing = false } }

    func discardPending() {
        comments.removeAll { !$0.isSent }; staleIDs = []; previewing = false; status = Status(text: "Rascunho descartado.", isError: false); persist()
    }

    func clearSent() { comments.removeAll { $0.isSent }; persist() }

    /// O diff foi lido de novo: os comentários ainda não enviados deste arquivo acompanham o trecho (movido) ou ficam marcados como desatualizados.
    func reconcile(_ file: FileDiff) {
        var changed = false
        for i in comments.indices where comments[i].path == file.path && !comments[i].isSent {
            switch ReviewAnchor.reconcile(comments[i], in: file) {
            case .ok: staleIDs.remove(comments[i].id)
            case .moved(let to):
                let delta = to - comments[i].line
                comments[i].line += delta; comments[i].endLine += delta; staleIDs.remove(comments[i].id); changed = true
            case .stale: staleIDs.insert(comments[i].id)
            }
        }
        if changed { persist() }
    }

    // MARK: envio

    /// Para onde a revisão iria: a sessão mais adequada do repositório.
    var destination: AgentSession? { ReviewDestination.candidates(repo: repo, sessions: sessions()).first }

    enum Readiness: Equatable { case ready(AgentSession, MessageRoute), blocked(String) }
    var readiness: Readiness {
        guard let d = destination else { return .blocked("Nenhuma sessão do Claude aberta neste projeto. Use Copiar.") }
        guard let route = routeFor(d) else { return .blocked("Esta sessão não recebe mensagens do Filchr (abra o Claude pelo Filchr ou pelo comando \u{201C}Filchr claude\u{201D}). Use Copiar.") }
        guard canTypeNow(d) else { return .blocked("Há um pedido de permissão aberto nesta sessão. Responda a ele e envie depois.") }
        return .ready(d, route)
    }

    var destinationLabel: String? { destination.map { titleFor($0) ?? $0.project } }

    /// A mensagem como seria enviada pela rota atual (canal: várias linhas; terminal: uma linha).
    func messageText() -> String {
        let style = style(for: readiness)
        return ReviewFormatter.message(pending, style: style, staleIDs: staleIDs)
    }

    private func style(for r: Readiness) -> ReviewFormatter.Style {
        if case .ready(_, let route) = r, route == .channel { return .multiline }
        return .oneLine
    }

    /// Texto para copiar: sempre em várias linhas, que é o que se lê melhor fora do terminal.
    func copyText() -> String { ReviewFormatter.message(pending, style: .multiline, staleIDs: staleIDs) }

    func send() async {
        guard !pending.isEmpty, !sending else { return }
        guard case .ready(let dest, _) = readiness else { if case .blocked(let why) = readiness { status = Status(text: why, isError: true) }; return }
        sending = true; defer { sending = false }
        let sentIDs = Set(pending.map(\.id))
        var text = messageText()
        if !ReviewFormatter.fits(text, style: style(for: readiness)) {
            guard let url = store.writeSent(pending, staleIDs: staleIDs, now: now()) else {
                status = Status(text: "Não consegui gravar a revisão em \(store.dir.path).", isError: true); return
            }
            text = ReviewFormatter.pointer(to: url.path, count: pending.count)
        }
        switch await deliver(text, dest) {
        case .success:
            for i in comments.indices where sentIDs.contains(comments[i].id) { comments[i].sentAt = now() }
            previewing = false; persist()
            status = Status(text: "Revisão enviada a \(titleFor(dest) ?? dest.project).", isError: false)
        case .failure(let why):
            status = Status(text: Self.explain(why), isError: true)
        }
    }

    static func explain(_ f: TerminalSender.Failure) -> String {
        switch f {
        case .unavailable: return "A sessão não aceita mensagens agora."
        case .empty: return "Não há texto para enviar."
        case .rejected: return "A sessão recusou a mensagem. Tente de novo ou use Copiar."
        case .unconfirmed: return "O Claude não confirmou a entrega em 4 s. Confira a sessão antes de tentar de novo."
        }
    }

    private func persist() { if isActive { store.save(comments, repo: repo) } }
}

/// Uma revisão por repositório, criada quando o diff abre. As sessões vêm de quem abre (a casca).
@MainActor
final class ReviewSessions {
    static let shared = ReviewSessions()
    private var byRepo: [String: ReviewSession] = [:]

    func session(for repo: String, sessions: @escaping () -> [AgentSession], titleFor: @escaping (AgentSession) -> String?) -> ReviewSession {
        if let s = byRepo[repo] { s.sessions = sessions; s.titleFor = titleFor; return s }
        let s = ReviewSession(repo: repo, sessions: sessions)
        s.titleFor = titleFor
        byRepo[repo] = s
        return s
    }
}
