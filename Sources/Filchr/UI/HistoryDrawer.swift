import SwiftUI

/// Agrupa as conversas por dia, para a gaveta: Hoje, Ontem, Esta semana (até 7 dias) e Mais antigas. Puro, com o calendário e a data injetados.
enum HistoryGroups {
    struct Group: Identifiable, Equatable { let title: String; let items: [ConversationSummary]; var id: String { title } }

    static func group(_ items: [ConversationSummary], query: String, now: Date = Date(), calendar: Calendar = .current, limit: Int = 200) -> [Group] {
        let q = SwitcherItems.normalize(query.trimmingCharacters(in: .whitespaces))
        let hits = q.isEmpty ? items : items.filter { SwitcherItems.normalize($0.title + " " + $0.project).contains(q) }
        var buckets: [String: [ConversationSummary]] = [:]
        for c in hits.prefix(limit) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: c.updatedAt), to: calendar.startOfDay(for: now)).day ?? 0
            let key = days <= 0 ? "Hoje" : days == 1 ? "Ontem" : days < 7 ? "Esta semana" : "Mais antigas"
            buckets[key, default: []].append(c)
        }
        return ["Hoje", "Ontem", "Esta semana", "Mais antigas"].compactMap { t in buckets[t].map { Group(title: t, items: $0) } }
    }
}

/// A gaveta do histórico na tela cheia: busca, conversas agrupadas por dia (rolagem) e ↑↓ ↩. Escolher uma abre a leitura no detalhe da aba Agentes.
struct HistoryDrawer: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var shell: ShellState
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    var body: some View {
        let groups = HistoryGroups.group(shell.recentConversations(live: store.sessions), query: query)
        let flat = groups.flatMap(\.items)
        let sel = min(selected, max(0, flat.count - 1))
        ZStack(alignment: .topLeading) {
            Color.black.opacity(0.35).ignoresSafeArea().onTapGesture { shell.closeHistoryDrawer() }        // clicar fora fecha
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    TextField("Buscar conversa…", text: $query).textFieldStyle(.plain).font(.system(size: Typo.title)).foregroundStyle(.white).focused($focused)
                        .onKeyPress(.downArrow) { selected = flat.isEmpty ? 0 : min(sel + 1, flat.count - 1); return .handled }
                        .onKeyPress(.upArrow) { selected = max(sel - 1, 0); return .handled }
                        .onKeyPress(.escape) { shell.closeHistoryDrawer(); return .handled }
                        .onKeyPress(keys: [.return], phases: .down) { _ in
                            if flat.indices.contains(sel) { shell.openHistoryInFullscreen(flat[sel].id) }
                            return .handled
                        }
                    Text("\(flat.count)").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                }
                .padding(.horizontal, 10).frame(height: 32).background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card))
                if flat.isEmpty {
                    Text(query.isEmpty ? "Nenhuma conversa antiga ainda." : "Nada com “\(query)”.").font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).padding(8)
                    Spacer(minLength: 0)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(groups) { g in
                                    Text(g.title.uppercased()).font(.system(size: Typo.caption, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).padding(.top, 8).padding(.leading, 4)
                                    ForEach(g.items) { c in
                                        row(c, selected: flat.firstIndex(of: c) == sel).id(c.id)
                                            .onHover { if $0, let i = flat.firstIndex(of: c) { selected = i } }
                                    }
                                }
                            }
                        }
                        .scrollIndicators(.hidden)
                        .onChange(of: sel) { _, i in if flat.indices.contains(i) { proxy.scrollTo(flat[i].id) } }
                    }
                }
                Text("↑↓ escolhe · ↩ abre · esc fecha").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).padding(.leading, 2)
            }
            .padding(10).frame(width: 320).frame(maxHeight: .infinity, alignment: .top)
            .background(Color(white: 0.07, opacity: 0.97))
            .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1) }
            .shadow(color: .black.opacity(0.5), radius: 20, x: 6)
        }
        .onAppear { focused = true; selected = 0 }
        .onChange(of: query) { _, _ in selected = 0 }
    }

    private func row(_ c: ConversationSummary, selected: Bool) -> some View {
        Button { shell.openHistoryInFullscreen(c.id) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(c.title).font(.system(size: Typo.body, weight: .medium)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(1)
                Text("\(c.project) · \(CIPresentation.age(c.updatedAt, now: Date()))").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: NotchLayout.historyRow)
            .background(Color.white.opacity(selected ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: Radius.card)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).pointerCursor()
    }
}
