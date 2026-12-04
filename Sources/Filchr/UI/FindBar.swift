import SwiftUI

/// A barra de busca do terminal (⌘F), no canto de cima. ↩ vai ao próximo achado, ⇧↩ ao anterior, Esc fecha.
struct FindBar: View {
    @ObservedObject var shell: ShellState
    let session: TerminalSession
    @State private var query = ""
    @State private var summary: (index: Int, total: Int) = (0, 0)
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            TextField("Buscar no terminal", text: $query)
                .textFieldStyle(.plain).font(.system(size: Typo.body)).foregroundStyle(.white).frame(width: 150).focused($focused)
                .onKeyPress(keys: [.return], phases: .down) { press in step(forward: !press.modifiers.contains(.shift)); return .handled }
                .onKeyPress(.escape) { shell.closeFind(); return .handled }
            Text(counter).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).frame(minWidth: 44, alignment: .trailing)
            Button { shell.closeFind() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.6)) }
                .buttonStyle(.plain).accessibilityLabel("Fechar a busca")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
        .padding(8)
        .onAppear { focused = true }
        .onChange(of: shell.findFocusTick) { _, _ in focused = true }
        .onChange(of: query) { _, q in summary = session.find(q, restart: true) }
    }

    private var counter: String {
        if query.isEmpty { return "" }
        return summary.total == 0 ? "nada" : "\(summary.index) de \(summary.total)"
    }
    private func step(forward: Bool) { summary = session.find(query, forward: forward) }
}
