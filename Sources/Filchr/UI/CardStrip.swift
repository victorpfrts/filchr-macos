import SwiftUI

/// A conta de largura de uma faixa horizontal de cards: a largura máxima quando cabem folgados, encolhendo até a mínima para caberem todos.
/// Abaixo da mínima a faixa rola. Pura: serve a Agentes e a Repos, cada um com os seus limites.
enum CardStripLayout {
    static func width(count: Int, available: CGFloat, min lo: CGFloat, max hi: CGFloat, spacing: CGFloat = 8, padding: CGFloat = 0) -> CGFloat {
        guard count > 0 else { return hi }
        let room = available - padding * 2 - spacing * CGFloat(count - 1)
        return Swift.min(hi, Swift.max(lo, (room / CGFloat(count)).rounded(.down)))
    }

    /// Mesmo na largura mínima os cards passam da borda: a faixa rola (e a borda esmaece, avisando que há mais).
    static func overflows(count: Int, available: CGFloat, min lo: CGFloat, max hi: CGFloat, spacing: CGFloat = 8, padding: CGFloat = 0) -> Bool {
        guard count > 0 else { return false }
        let w = width(count: count, available: available, min: lo, max: hi, spacing: spacing, padding: padding)
        return CGFloat(count) * w + spacing * CGFloat(count - 1) + padding * 2 > available + 0.5
    }
}

/// Uma faixa horizontal de cards que se ajusta à largura: encolhe até o mínimo, depois rola, com a borda direita esmaecida e o card escolhido
/// sempre trazido para a vista.
struct AdaptiveCardStrip<Item: Identifiable, Card: View>: View where Item.ID: Hashable {
    let items: [Item]
    let selected: Item.ID?
    let minWidth: CGFloat
    let maxWidth: CGFloat
    var spacing: CGFloat = 8
    var height: CGFloat
    @ViewBuilder let card: (Item, CGFloat) -> Card

    var body: some View {
        GeometryReader { g in
            let w = CardStripLayout.width(count: items.count, available: g.size.width, min: minWidth, max: maxWidth, spacing: spacing)
            let overflows = CardStripLayout.overflows(count: items.count, available: g.size.width, min: minWidth, max: maxWidth, spacing: spacing)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: spacing) {
                        ForEach(items) { item in card(item, w).id(item.id) }
                    }
                    .padding(.vertical, 2)
                }
                .onChange(of: selected) { _, new in
                    guard let new else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(new, anchor: .center) }
                }
            }
            .mask(HStack(spacing: 0) {
                Color.black
                if overflows { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 36) }
            })
        }
        .frame(height: height)
    }
}
