import Foundation

/// Alertas do módulo de agentes, lidos do `SessionStore` sem alterá-lo: pedidos de aprovação (em fila), erros,
/// conclusões ainda não vistas e o uso do limite. É o adaptador que liga o que existe ao contrato novo.
@MainActor
final class AgentsAlertSource: AlertSource {
    private let store: SessionStore
    init(store: SessionStore) { self.store = store }

    var alerts: [Alert] {
        var out: [Alert] = []
        let pending = store.pending
        for (i, p) in pending.enumerated() {
            out.append(Alert(
                id: "agents.approval.\(p.id)", module: .agents, type: .approval, state: .needsYou, source: p.tool,
                title: p.project, caption: Self.caption(for: p),
                detail: p.manual ? "Responda no terminal" : (p.command.isEmpty ? p.toolName : p.command),
                queue: AlertQueue(position: i + 1, total: pending.count),
                actions: Self.actions(for: p, canAlways: store.suggestedRule(for: p) != nil), ref: p.id,
                wing: WingSummary(glyph: "needsYou", text: pending.count > 1 ? "\(pending.count)" : ""),
                since: p.askedAt ?? p.updatedAt))
        }
        let exhausted = store.limit?.stage == .exhausted
        for s in store.sessions where s.status == .error && !s.idleHidden && !(exhausted && s.message == "rate_limit") {      // o limite esgotado já tem a sua linha na pílula: o ✕ vermelho não explicava nada
            out.append(Alert(
                id: "agents.error.\(s.id)", module: .agents, type: .error, state: .error, source: s.tool,
                title: s.project, detail: s.message,
                actions: [AlertAction(id: "open", title: "Abrir")], ref: s.id,
                wing: WingSummary(glyph: "error"), since: s.updatedAt))
        }
        let unseen = store.sessions.filter(\.isUnseenDone)
        if let latest = unseen.max(by: { $0.updatedAt < $1.updatedAt }) {
            out.append(Alert(
                id: "agents.done", module: .agents, type: .done, state: .done, source: latest.tool,
                title: unseen.count == 1 ? latest.project : "\(unseen.count) concluídas",
                detail: unseen.count == 1 ? latest.message : "",
                actions: [AlertAction(id: "open", title: "Abrir")], ref: unseen.count == 1 ? latest.id : nil,
                wing: WingSummary(glyph: "done", text: "\(unseen.count)"), since: latest.updatedAt))
        }
        if let v = store.fiveHourNow {
            let pct = Int((v * 100).rounded())
            out.append(Alert(
                id: "agents.usage", module: .agents, type: .usage,
                state: nil,                                                // o aviso do limite é a linha de progresso da pílula, não um alerta de erro
                title: "Uso do limite (5h)", detail: "\(pct)%",
                wing: WingSummary(glyph: "usage", text: "\(pct)%"), since: store.clock, urgent: v >= SessionStore.tokenThreshold))          // a partir de 85% sobe para logo depois do pedido
        }
        return out
    }

    /// Legenda do cartão: "projeto · ferramenta", marcando o que é perigoso.
    static func caption(for p: AgentSession) -> String {
        let s = "\(p.project) · " + (p.manual ? "precisa de você" : p.toolName)
        return NotchLayout.isRiskyPending(p) ? "⚠︎ " + s + " · perigoso" : s
    }

    /// As ações de um pedido, como já eram: pergunta pede o terminal; comando arriscado só se aprova depois de ler o comando inteiro.
    static func actions(for p: AgentSession, canAlways: Bool = false) -> [AlertAction] {
        if p.manual { return [AlertAction(id: "terminal", title: "Abrir terminal", symbol: "terminal")] }
        let deny = AlertAction(id: "deny", title: "Negar", symbol: "xmark", role: .dismiss)
        if Risk.isRisky(p) { return [deny, AlertAction(id: "expand", title: "Ver o comando inteiro", symbol: "arrow.up.left.and.arrow.down.right")] }
        let approve = AlertAction(id: "approve", title: "Aprovar", symbol: "checkmark", role: .confirm)
        guard canAlways else { return [deny, approve] }
        return [deny, AlertAction(id: "always", title: "Sempre permitir neste projeto", symbol: "checkmark.seal", role: .neutral), approve]
    }
}

/// Alerta da música: só informativo (neutro), enquanto algo toca e a visão escolhida mostra música (como a pílula já fazia).
@MainActor
final class MusicAlertSource: AlertSource {
    private let music: MusicStore
    private let clock: () -> Date
    init(music: MusicStore, clock: @escaping () -> Date = { Date() }) { self.music = music; self.clock = clock }

    var alerts: [Alert] {
        guard music.hasMusic, let now = music.nowPlaying, now.isPlaying else { return [] }      // a barra aparece em qualquer aba, enquanto toca
        return [Alert(id: "music.playing", module: .music, type: .music, state: nil, source: "Spotify",
                      title: now.track.title, detail: now.track.artist,
                      wing: WingSummary(glyph: "music"), since: clock())]
    }
}
