import Foundation

/// O limite do Claude em fases, para a linha de progresso da pílula fechada: aviso (a partir de 85%), crítico (95%) e esgotado (100%).
/// Pura: sai do dado de uso e da hora, sem nada de tela. Vale para a janela de 5 horas e para a semana; mostra a mais apertada das duas.
struct UsageLimit: Equatable {
    enum Window: Equatable { case fiveHour, week }
    enum Stage: Equatable { case warning, critical, exhausted }

    let window: Window
    let stage: Stage
    /// A largura da linha, de 0 a 1: o uso antes do limite; depois de esgotar, o tempo que ainda falta para voltar (a linha esvazia).
    let progress: Double
    /// Até voltar. Só no esgotado.
    let remaining: TimeInterval?
    let resetsAt: Date?

    static let warningFrom = 0.85
    static let criticalFrom = 0.95
    static let exhaustedFrom = 0.995
    static let staleAfter = UsageFootnoteModel.staleAfter
    static let fiveHourLength: TimeInterval = 5 * 3_600
    static let weekLength: TimeInterval = 7 * 86_400

    var label: String { window == .fiveHour ? "5h" : "7d" }

    static func evaluate(_ usage: UsageInfo?, now: Date = Date()) -> UsageLimit? {
        guard let u = usage else { return nil }
        if let at = u.receivedAt, now.timeIntervalSince(at) > staleAfter { return nil }      // dado velho: o limite pode já ter voltado
        var found: [UsageLimit] = []
        func consider(_ window: Window, _ value: Double?, _ resets: Date?, length: TimeInterval) {
            guard let v = value else { return }
            if v >= exhaustedFrom, let r = resets, r > now {
                let left = r.timeIntervalSince(now)
                found.append(UsageLimit(window: window, stage: .exhausted, progress: min(max(left / length, 0), 1), remaining: left, resetsAt: r))
            } else if v >= warningFrom {
                found.append(UsageLimit(window: window, stage: v >= criticalFrom ? .critical : .warning, progress: min(v, 1), remaining: nil, resetsAt: resets))
            }
        }
        consider(.fiveHour, u.effectiveFiveHour(now: now), u.upcomingFiveHourReset(now: now), length: fiveHourLength)
        consider(.week, u.effectiveSevenDay(now: now), u.upcomingSevenDayReset(now: now), length: weekLength)
        // Esgotado vale mais que aviso; entre dois esgotados, o que volta por último (a semana); entre avisos, o mais alto.
        let exhausted = found.filter { $0.stage == .exhausted }
        if let last = exhausted.max(by: { ($0.remaining ?? 0) < ($1.remaining ?? 0) }) { return last }
        return found.max(by: { $0.progress < $1.progress })
    }

    /// "1h 20m" (até um dia) ou "sex 09:00" (a semana): quando o limite volta.
    func resetText(now: Date = Date(), calendar: Calendar = .current) -> String? {
        guard let r = remaining, let at = resetsAt else { return nil }
        if r < 86_400 { return UsageFootnoteModel.duration(r) }
        let f = DateFormatter(); f.calendar = calendar; f.locale = Locale(identifier: "pt_BR"); f.timeZone = calendar.timeZone
        f.dateFormat = "EEE HH:mm"
        return f.string(from: at).replacingOccurrences(of: ".", with: "").lowercased()
    }
}
