import SwiftUI

/// ⌘P: abrir um arquivo do projeto pelo nome (casamento aproximado). Modal: o teclado é do campo; Esc e ⌘P fecham.
struct QuickOpenView: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var files: ProjectFilesStore
    let root: String
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    private var results: [String] { FuzzyMatch.rank(query: query, paths: files.paths(root: root), limit: 40) }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.35).contentShape(Rectangle()).onTapGesture { shell.closeQuickOpen() }
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                    TextField("Abrir arquivo em \((root as NSString).lastPathComponent)…", text: $query)
                        .textFieldStyle(.plain).font(.system(size: Typo.screen)).foregroundStyle(.white).focused($focused)
                        .onSubmit { openSelected() }
                        .onKeyPress(.downArrow) { move(1); return .handled }
                        .onKeyPress(.upArrow) { move(-1); return .handled }
                }
                .padding(.horizontal, 14).frame(height: 42)
                Divider().overlay(Color.white.opacity(0.1))
                let list = results
                if files.listings[root] == nil {
                    hint("Lendo os arquivos…")
                } else if list.isEmpty {
                    hint(query.isEmpty ? "Este projeto não tem arquivos." : "Nenhum arquivo com “\(query)”.")
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(list.enumerated()), id: \.offset) { i, path in
                                    row(path, chosen: i == min(selection, list.count - 1)).id(i).onTapGesture { open(path) }
                                }
                            }.padding(6)
                        }
                        .scrollIndicators(.hidden).frame(maxHeight: 340)
                        .onChange(of: selection) { _, new in proxy.scrollTo(new) }
                    }
                }
            }
            .frame(width: 560)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 8)
            .padding(.top, 120)
        }
        .onAppear { focused = true }
        .onChange(of: query) { _, _ in selection = 0 }
    }

    private func row(_ path: String, chosen: Bool) -> some View {
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        return HStack(spacing: 8) {
            Text(name).font(.system(size: Typo.title, design: .monospaced)).foregroundStyle(.white).lineLimit(1)
            Text(dir).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(chosen ? Color.white.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
        .contentShape(Rectangle())
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).frame(maxWidth: .infinity).padding(18)
    }

    private func move(_ step: Int) { selection = min(max(selection + step, 0), max(results.count - 1, 0)) }

    private func openSelected() {
        let list = results
        guard !list.isEmpty else { return }
        open(list[min(selection, list.count - 1)])
    }

    private func open(_ path: String) {
        shell.closeQuickOpen()
        shell.choice = .projects
        shell.focusProject(root)
        shell.openFile(root: root, relative: path)
    }
}
