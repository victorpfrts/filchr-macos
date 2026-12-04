import SwiftUI

/// O bloco "Recentes" no fim da lista de Agentes: sempre recolhido (só o título) até você clicar; aberto, mostra uma lista que rola, como a dos repositórios em Projetos.
struct HistoryBlock: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var shell: ShellState
    @ObservedObject var history: HistoryStore
    let liveSessions: [AgentSession]

    var body: some View {
        let all = shell.recentConversations(live: liveSessions)
        let expanded = shell.historyExpanded
        VStack(spacing: NotchLayout.historyGap) {
            HistoryHeader(title: "Recentes · \(all.count)", open: expanded) { withAnimation(Anim.morph) { shell.historyExpanded.toggle() } }
            if expanded {
                GeometryReader { g in
                    ScrollView {
                        LazyVStack(spacing: NotchLayout.historyGap) { ForEach(all.prefix(120)) { HistoryRow(conversation: $0, store: store, shell: shell) } }
                    }
                    .scrollIndicators(.hidden)
                    .environment(\.hoverClip, g.frame(in: .named(HoverField.space)))
                }
                .frame(height: viewport(all.count))
            }
        }
        .padding(.bottom, expanded ? 0 : NotchLayout.historyBottom)      // o respiro de cima (8) vem do espaçamento da lista de sessões onde o bloco entra
    }

    private func viewport(_ count: Int) -> CGFloat {
        let rows = min(count, NotchLayout.historyExpandedRows)
        return CGFloat(rows) * NotchLayout.historyRow + CGFloat(max(rows - 1, 0)) * NotchLayout.historyGap
    }
}

struct HistoryRow: View {
    let conversation: ConversationSummary
    @ObservedObject var store: SessionStore
    @ObservedObject var shell: ShellState
    @State private var hovering = false

    var body: some View {
        Button { if !shell.resume(conversation) { store.openHistory(conversation) } } label: {   // retoma direto; só cai na leitura se a pasta sumiu
            VStack(alignment: .leading, spacing: 1) {
                Text(conversation.title).font(.system(size: Typo.body, weight: .medium)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(1)
                Text("\(conversation.project) · \(CIPresentation.age(conversation.updatedAt, now: Date()))")
                    .font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: NotchLayout.historyRow)
            .background(Color.white.opacity(hovering ? 0.1 : 0.05), in: RoundedRectangle(cornerRadius: Radius.card)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerCursor().onHover { hovering = $0 }
        .accessibilityLabel("\(conversation.title), \(conversation.project)")
    }
}

/// O título do bloco: o mesmo desenho dos grupos da aba Projetos (seta, texto em caixa alta de 10 pt, brilho e fundo ao passar o mouse).
private struct HistoryHeader: View {
    let title: String
    let open: Bool
    let onToggle: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.white.opacity(hovering ? 0.85 : 0.45)).frame(width: 10)
                .offset(x: hovering && !open ? 2 : 0)
            Text(title).font(.system(size: Typo.caption, weight: .medium)).monospacedDigit().textCase(.uppercase)
                .foregroundStyle(.white.opacity(hovering ? Ink.primary : Ink.tertiary)).lineLimit(1)
            Spacer(minLength: 6)
        }
        .padding(.horizontal, 8).frame(height: NotchLayout.historyHeader)
        .background(Color.white.opacity(hovering ? 0.07 : 0), in: RoundedRectangle(cornerRadius: Radius.card))
        .animation(.easeOut(duration: 0.12), value: hovering)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(perform: onToggle)
        .pointerCursor()
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(title), \(open ? "aberto" : "recolhido")")
    }
}
