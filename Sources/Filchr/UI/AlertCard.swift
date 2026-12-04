import SwiftUI

/// O cartão de alerta: quem pede, o que é, e as ações. Desenha qualquer `Alert`, não só aprovações de agentes:
/// o estado "mini" da pílula passa a servir a qualquer módulo (reunião, CI, pedido do Claude por ferramenta...).
struct AlertCard: View {
    let alert: Alert
    var perform: (AlertAction) -> Void
    var onTapBody: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if alert.module == .ci { CISourceChip() }
                    else if let source = alert.source, AgentKind(tool: source) != .claude { AgentChip(tool: source) }       // quem está pedindo, quando não é o Claude (a estrela já diz)
                    Text(captionText).font(.system(size: Typo.caption, weight: .medium)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
                }
                Text(alert.detail)
                    .font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.primary))
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture { onTapBody?() }
            HStack(spacing: 12) {          // afastados: recusar e aceitar não ficam colados
                ForEach(alert.actions) { button($0) }
            }
        }
    }

    private var captionText: String {
        var s = alert.caption.isEmpty ? alert.title : alert.caption
        if let q = alert.queue, q.total > 1 { s += " · " + q.label }
        return s
    }

    @ViewBuilder private func button(_ a: AlertAction) -> some View {
        if let symbol = a.symbol {
            IconButton(symbol: symbol, tint: Self.tint(a.role), label: a.title) { perform(a) }
        } else {
            TextActionButton(title: a.title, prominent: a.id == alert.actions.last?.id) { perform(a) }
        }
    }

    static func tint(_ role: AlertAction.Role) -> Color {
        switch role { case .confirm: return .ok; case .dismiss: return .bad; case .neutral: return .claude }
    }
}


/// A etiqueta do módulo de CI no cartão de alerta (o AgentChip é só para agentes).
struct CISourceChip: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.triangle.pull").font(.system(size: 8.5))
            Text("Azure")
        }
        .font(.system(size: Typo.caption, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(Ink.secondary))
        .padding(.horizontal, 5).padding(.vertical, 1.5).background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
        .accessibilityElement(children: .ignore).accessibilityLabel("Azure DevOps")
    }
}
