import Foundation

/// Textos curtos das notas (idade, prazo, lixeira), sem SwiftUI para serem testáveis.
enum NoteLabels {
    /// "agora", "há 5 min", "há 2 h", "há 3 d".
    static func age(_ interval: TimeInterval) -> String {
        let m = Int(max(interval, 0) / 60)
        if m < 1 { return "agora" }
        if m < 60 { return "há \(m) min" }
        let h = m / 60
        return h < 24 ? "há \(h) h" : "há \(h / 24) d"
    }

    /// Duração restante, curta: "35 min", "2 h", "6 d".
    static func remaining(_ interval: TimeInterval) -> String {
        let m = max(Int((interval / 60).rounded(.up)), 1)
        if m < 60 { return "\(m) min" }
        let h = Int((Double(m) / 60).rounded(.up))
        return h < 24 ? "\(h) h" : "\(Int((Double(h) / 24).rounded(.up))) d"
    }

    /// Selo discreto de uma nota que vence em menos de 24 h ("expira em 2 h"). Notas fixadas e sem prazo não têm.
    static func expiryBadge(_ n: Note, now: Date) -> String? {
        guard !n.pinned, !n.isTrashed, let exp = n.expiresAt else { return nil }
        let left = exp.timeIntervalSince(now)
        return left > 0 && left <= 86_400 ? "expira em \(remaining(left))" : nil
    }

    /// Linha de baixo do título: quem criou e há quanto tempo, ou que está fixada.
    static func subtitle(_ n: Note, now: Date) -> String {
        let who = n.origin ?? "você"
        let when = age(now.timeIntervalSince(n.updatedAt))
        return n.pinned ? "fixada · \(who) · \(when)" : "\(who) · \(when)"
    }

    /// Frase do editor sobre o prazo: "expira em 7 dias", "fixada, não expira".
    static func expiryLine(_ n: Note, now: Date) -> String {
        if n.pinned { return "fixada, não expira" }
        guard let exp = n.expiresAt else { return "sem prazo" }
        let left = exp.timeIntervalSince(now)
        return left <= 0 ? "expirou" : "expira em \(remaining(left))"
    }

    /// Na lixeira: quanto falta para sumir de vez.
    static func trashLine(_ n: Note, now: Date, retention: TimeInterval) -> String {
        guard let d = n.deletedAt else { return "" }
        let gone = d.addingTimeInterval(retention).timeIntervalSince(now)
        return "apagada \(age(now.timeIntervalSince(d))) · some em \(remaining(gone))"
    }
}
