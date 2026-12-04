import SwiftUI

/// Uma linha de limite: "5h ▬▬▬ 43%" (o rótulo diz qual janela; quando reinicia aparece no balão). Ao passar o mouse, barra e textos ficam foscos (tom mais claro e dessaturado)
/// e, se o mouse parar ali por um instante, abre um balão com o detalhe.
struct UsageMeter: View {
    let title: String
    /// Rótulo curto da janela: "5h" ou "7d".
    let label: String
    let value: Double
    let resetsAt: Date?
    let now: Date
    /// Distância do balão até o topo desta linha. Cada linha desce ~15 pt, então quem está abaixo compensa para o balão ficar na mesma altura.
    var tipOffset: CGFloat = 34

    @State private var hovering = false
    @State private var showTip = false
    @State private var dwell: Task<Void, Never>?

    static let tipDelay: Duration = .milliseconds(250)

    var body: some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                .foregroundStyle(.white.opacity(hovering ? Ink.primary : Ink.secondary))
                .frame(width: 18, alignment: .trailing)
            Capsule().fill(.white.opacity(hovering ? 0.22 : 0.13))
                .overlay(alignment: .leading) {
                    GeometryReader { g in
                        Capsule().fill(Color.level(value))
                            .saturation(hovering ? 0.55 : 1).brightness(hovering ? 0.2 : 0).opacity(hovering ? 0.8 : 1)
                            .frame(width: g.size.width * min(max(value, 0), 1))
                    }
                }
                .frame(height: 5).frame(maxWidth: .infinity)
            Text("\(Int((value * 100).rounded()))%")
                .font(.system(size: Typo.meta, weight: .semibold, design: .rounded)).monospacedDigit()
                .foregroundStyle(Color.level(value))
                .saturation(hovering ? 0.55 : 1).brightness(hovering ? 0.2 : 0).opacity(hovering ? 0.85 : 1)
                .frame(width: 28, alignment: .trailing)
        }
        .frame(height: 12)
        .contentShape(Rectangle())
        .animation(.easeInOut(duration: 0.35), value: hovering)
        .onHover { inside in
            hovering = inside
            dwell?.cancel()
            if inside {
                dwell = Task {
                    try? await Task.sleep(for: Self.tipDelay)
                    if !Task.isCancelled { withAnimation(.easeOut(duration: 0.16)) { showTip = true } }
                }
            } else {
                showTip = false          // ao sair, fecha na hora
            }
        }
        .overlay(alignment: .topTrailing) {
            if showTip {
                tip.offset(y: tipOffset).transition(.opacity.combined(with: .offset(y: -4))).allowsHitTesting(false)
            }
        }
    }

    private var tip: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: Typo.meta, weight: .bold))
            Text("\(Int((value * 100).rounded()))% usado · restam \(max(100 - Int((value * 100).rounded()), 0))%")
            if let r = resetsAt {
                Text("Reinicia em \(ResetFormat.short(r.timeIntervalSince(now))) (\(ResetFormat.moment(r, now: now)))")
                    .foregroundStyle(.white.opacity(Ink.secondary))
            }
        }
        .font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.primary))
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(width: 210, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Radius.card).fill(Color(white: 0.11)))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
        .fixedSize()
    }
}
