import Foundation

/// Textos da seção "o que o Claude mudou nesta sessão". Puro: a coluna e a aba da pílula só desenham o que sai daqui.
enum SessionChangesPresentation {
    /// Quanto atraso entre o início da sessão e o retrato ainda conta como "o início da sessão".
    static let startTolerance: TimeInterval = 90

    /// O fuso dos horários da legenda. Só os testes de captura o fixam (para a imagem sair igual em qualquer Mac).
    nonisolated(unsafe) static var timeZone: TimeZone = .current

    static func time(_ d: Date, timeZone: TimeZone = SessionChangesPresentation.timeZone) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "pt_BR"); f.timeZone = timeZone; f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    /// "Sessão · 3", ou só "Sessão" enquanto ainda não foi calculado.
    static func title(count: Int?) -> String { count.map { "Sessão · \($0)" } ?? "Sessão" }

    /// De onde vem a comparação. Se o Filchr viu a sessão só depois de ela começar (o app abriu no meio dela), diz isso em vez de fingir que é o início.
    static func caption(baseline: SessionBaseline, session: AgentSession?, timeZone: TimeZone = SessionChangesPresentation.timeZone) -> String {
        let at = time(baseline.createdAt, timeZone: timeZone)
        guard let session, baseline.createdAt.timeIntervalSince(session.startedAt) > startTolerance else { return "Desde o início da sessão (\(at))" }
        return "Desde \(at), quando o Filchr viu a sessão"
    }

    static func emptyText(baseline: SessionBaseline, timeZone: TimeZone = SessionChangesPresentation.timeZone) -> String { "Nada mudou desde \(time(baseline.createdAt, timeZone: timeZone))." }
}
