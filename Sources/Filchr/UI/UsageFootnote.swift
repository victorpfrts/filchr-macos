import SwiftUI

/// O uso do Claude em uma linha discreta, no estilo do rodapé do Orca: "5h 64% · 1h 38m   7d 42% · 4d 2h". Cinza; só o número muda de cor, a partir de 90%.
enum UsageFootnoteModel {
    struct Window: Equatable { let label: String; let percent: Int; let resets: String?; let hot: Bool; var exhausted: Bool { percent >= 100 } }
    enum Result: Equatable { case windows([Window]), stale(String) }

    static let hotThreshold = 0.9
    static let staleAfter: TimeInterval = 12 * 3_600      // sem dado novo há mais que isto: o número pode estar errado

    /// "27m", "1h 38m", "4d 2h". Menos de um minuto vira "1m" (nunca "0m").
    static func duration(_ seconds: TimeInterval) -> String {
        let m = max(1, Int((seconds / 60).rounded(.up)))
        if m < 60 { return "\(m)m" }
        if m < 1_440 { return m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h \(m % 60)m" }
        let d = m / 1_440, h = (m % 1_440) / 60
        return h == 0 ? "\(d)d" : "\(d)d \(h)h"
    }

    static func model(_ u: UsageInfo, now: Date = Date()) -> Result {
        if let at = u.receivedAt, now.timeIntervalSince(at) > staleAfter {
            return .stale("sem dado de uso há \(duration(now.timeIntervalSince(at)))")
        }
        var out: [Window] = []
        let five = u.effectiveFiveHour(now: now)
        out.append(Window(label: "5h", percent: Int((five * 100).rounded()), resets: u.upcomingFiveHourReset(now: now).map { duration($0.timeIntervalSince(now)) }, hot: five >= hotThreshold))
        if let seven = u.effectiveSevenDay(now: now) {
            out.append(Window(label: "7d", percent: Int((seven * 100).rounded()), resets: u.upcomingSevenDayReset(now: now).map { duration($0.timeIntervalSince(now)) }, hot: seven >= hotThreshold))
        }
        return .windows(out)
    }
}

struct UsageFootnoteView: View {
    @ObservedObject var store: SessionStore

    var body: some View {
        if let u = store.usage {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                switch UsageFootnoteModel.model(u, now: ctx.date) {
                case .stale(let why):
                    Text(why).help("O Claude não manda o uso há tempo. Rode `Filchr install` para religar a linha de status.")
                case .windows(let list):
                    HStack(spacing: 12) {
                        ForEach(list, id: \.label) { w in
                            HStack(spacing: 4) {
                                Text(w.label)
                                Text("\(w.percent)%").foregroundStyle(w.exhausted ? Color.bad : (w.hot ? Color.warn : .white.opacity(Ink.tertiary))).fontWeight(w.hot ? .semibold : .regular)
                                if let r = w.resets { Text("· \(r)") }
                            }
                        }
                    }
                }
            }
            .font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            .accessibilityElement(children: .ignore).accessibilityLabel(accessibility(u))
        }
    }

    private func accessibility(_ u: UsageInfo) -> String {
        guard case .windows(let list) = UsageFootnoteModel.model(u, now: Date()) else { return "Uso do Claude desatualizado" }
        return list.map { "janela de \($0.label): \($0.percent)% usado" + ($0.resets.map { ", reinicia em \($0)" } ?? "") }.joined(separator: "; ")
    }
}
