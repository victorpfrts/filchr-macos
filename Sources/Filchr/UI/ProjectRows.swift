import SwiftUI

/// Linha da coluna com o hover só de cor (desenho aprovado, parte 6): o texto sobe para branco em 120 ms, e a mãozinha aparece.
/// Some a animação se o macOS pedir para reduzir o movimento. O hover vem da posição do mouse do app (a pílula nunca é o app ativo).
struct HoverRow<Content: View>: View {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder let content: (Bool) -> Content

    var body: some View {
        content(hovering)
            .hoverTracking(pointer: true) { hovering = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
    }
}

/// As medidas de uma linha de mudança, de arquivo ou de seção: a tela cheia (altura fixa, que a lista usa na conta do tamanho) e a pílula (altura pelo conteúdo).
struct RowStyle {
    let leading: CGFloat
    let height: CGFloat?
    let nameSize: CGFloat
    let countSize: CGFloat

    static let column = RowStyle(leading: 28, height: ProjectsMetrics.subRowHeight, nameSize: 11, countSize: 10)
    static let pill = RowStyle(leading: 6, height: nil, nameSize: 11.5, countSize: 10.5)
}

extension DiffPresentation.Row {
    /// A cor do status do git: novo em verde, apagado e conflito em vermelho, fora do git apagado, o resto (modificado) em amarelo.
    var statusColor: Color {
        switch code { case "A": return .ok; case "D", "U": return .bad; case "?": return .white.opacity(0.5); default: return .warn }
    }
}

/// Uma linha de mudança (status, caminho e +/−). A MESMA na pílula e na tela cheia: o que muda é só o `style`.
struct ChangeRowView: View {
    let row: DiffPresentation.Row
    let chosen: Bool
    var style: RowStyle = .column
    let onOpen: () -> Void

    var body: some View {
        HoverRow { hot in
            Button(action: onOpen) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(FileTreeStyle.statusLetter(row.code)).font(.system(size: style.nameSize, weight: .bold, design: .monospaced)).foregroundStyle(FileTreeStyle.statusColor(row.code)).frame(width: 12)
                    (Text(row.directory).foregroundStyle(.white.opacity(hot ? Ink.secondary : Ink.tertiary)) + Text(row.name).foregroundStyle(.white.opacity(hot || chosen ? 1 : Ink.secondary)))
                        .font(.system(size: style.nameSize + 1)).lineLimit(1).truncationMode(.head)          // a mesma letra e cor de git da árvore; o caminho em fonte normal
                    Spacer(minLength: 4)
                    Text(DiffPresentation.countsText(row)).font(.system(size: style.countSize)).monospacedDigit()
                        .foregroundStyle(.white.opacity(hot ? Ink.secondary : Ink.tertiary)).lineLimit(1).fixedSize()
                }
                .padding(.leading, style.leading).padding(.trailing, 8).padding(.vertical, style.height == nil ? 4 : 0).frame(height: style.height)
                .background(chosen ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(row.path), \(DiffPresentation.countsText(row))")
        }
    }
}

/// Uma linha da árvore de arquivos: guias de indentação (uma linha por nível), pasta com seta, arquivo, e as mudanças do git DENTRO da árvore
/// (letra do status e +/− no arquivo; contagem na pasta, mesmo fechada). Com um arquivo aberto (`openPath`), o ramo que o contém ganha o realce e o resto esmaece.
struct FileNodeRowView: View {
    let row: FileTreeRow
    let chosen: Bool
    var style: RowStyle = .column
    var openPath: String? = nil          // o arquivo aberto no painel, relativo ao projeto
    let onTap: () -> Void
    var onDoubleTap: (() -> Void)? = nil          // arquivo: clique duplo fixa a aba (o simples abre a aba de prévia)

    private static let guideWidth: CGFloat = 12

    /// A pasta contém o arquivo aberto (ou é ele): faz parte do ramo realçado.
    private var inBranch: Bool {
        guard let open = openPath else { return true }
        return row.path == open || open.hasPrefix(row.path + "/")
    }

    /// A guia do nível `level` (0 = a mais à esquerda) liga a pasta que contém o arquivo aberto a esta linha?
    private func guideHot(_ level: Int) -> Bool {
        guard let open = openPath else { return false }
        let mine = row.path.split(separator: "/"), theirs = open.split(separator: "/")
        return theirs.count > level + 1 && mine.count > level && mine.prefix(level + 1) == theirs.prefix(level + 1)
    }

    private var statusColor: Color { FileTreeStyle.statusColor(row.status) }
    private var statusLetter: String { FileTreeStyle.statusLetter(row.status) }
    private var noise: Bool { FileTreeStyle.isNoise(row.name) }

    var body: some View {
        HoverRow { hot in
            Button(action: onTap) {
                HStack(spacing: 0) {
                    ForEach(0..<row.depth, id: \.self) { level in
                        Color.clear.frame(width: Self.guideWidth).overlay(alignment: .leading) {
                            Rectangle().fill(.white.opacity(guideHot(level) ? 0.32 : 0.09)).frame(width: 1).padding(.leading, 5)
                        }
                    }
                    HStack(spacing: 5) {
                        if row.isFolder { Image(systemName: row.isOpen ? "chevron.down" : "chevron.right").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.white.opacity(hot ? 0.85 : 0.4)).frame(width: 10) }
                        else { Spacer().frame(width: 10) }
                        FileIcon(name: row.name, isFolder: row.isFolder, open: row.isOpen).opacity(noise && !hot ? 0.5 : 1)
                        // Fonte normal (mono só para código); o que o git costuma ignorar (node_modules, dist…) fica apagado.
                        Text(row.name).font(.system(size: style.nameSize + 1))
                            .foregroundStyle(.white.opacity(hot || chosen || (openPath != nil && inBranch) ? 1 : (openPath != nil || noise ? 0.42 : (row.isFolder ? 0.72 : 0.8)))).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        if row.isFolder, row.changeCount > 0 {
                            Circle().fill(Color.warn).frame(width: 5, height: 5).padding(.trailing, 4)          // uma marca só na pasta: tem mudança dentro (quantas, no balão)
                                .help(row.changeCount == 1 ? "1 mudança dentro" : "\(row.changeCount) mudanças dentro")
                                .accessibilityLabel("\(row.changeCount) mudanças")
                        } else if row.status != nil {
                            if let a = row.added, let d = row.removed, a + d > 0 {
                                HStack(spacing: 4) {
                                    Text("+\(a)").foregroundStyle(Color.ok); Text("−\(d)").foregroundStyle(Color.bad)
                                }.font(.system(size: Typo.caption)).monospacedDigit().opacity(0.85)
                            }
                            Text(statusLetter).font(.system(size: Typo.caption, weight: .bold, design: .monospaced)).foregroundStyle(statusColor).frame(width: 12)
                        }
                    }
                }
                .padding(.leading, style.leading).padding(.trailing, 8)
                .padding(.vertical, style.height == nil ? 3 : 0).frame(height: style.height)
                .background(chosen ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { if !row.isFolder { onDoubleTap?() } })
            .accessibilityLabel((row.isFolder ? "pasta \(row.name)" : row.path) + (row.status != nil ? ", com mudança" : "") + (row.changeCount > 0 ? ", \(row.changeCount) mudanças dentro" : ""))
        }
    }
}

/// O título de uma seção sob o projeto ("MUDANÇAS · 3", "ARQUIVOS") com a seta de abrir e fechar. Só existe na tela cheia.
struct SectionRowView: View {
    let title: String
    let open: Bool
    let cursor: Bool
    let onTap: () -> Void

    var body: some View {
        HoverRow { hot in
            Button(action: onTap) {
                HStack(spacing: 6) {
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 8, weight: .bold)).frame(width: 10)
                    Text(title.uppercased()).font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit().tracking(0.5)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white.opacity(hot ? Ink.primary : Ink.tertiary)).padding(.leading, 26).frame(height: ProjectsMetrics.sectionHeight)
                .background(cursor ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: Radius.control)).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}

/// As regras de aparência da árvore (puras, para testar): a letra e a cor do git, e o que é "ruído" de build.
enum FileTreeStyle {
    /// Pastas e arquivos que o git costuma ignorar (dependências, saída de build, caches). Não lê o .gitignore: é só para apagar o tom.
    static let noiseNames: Set<String> = ["node_modules", "dist", "build", ".build", "DerivedData", ".next", ".nuxt", ".turbo", "coverage", "out", "target",
                                          ".venv", "venv", "__pycache__", ".DS_Store", ".git", ".idea", ".vscode", ".cache", "Pods", ".swiftpm"]
    static func isNoise(_ name: String) -> Bool { noiseNames.contains(name) }

    /// Uma marca só: M (mudou) amarelo, A (novo, também o que o git ainda não segue) verde, D (apagado) e U (conflito) vermelho.
    static func statusLetter(_ status: String?) -> String {
        guard let s = status else { return "" }
        return s == "?" ? "A" : s
    }
    static func statusColor(_ status: String?) -> Color {
        switch status { case "A", "?": return .ok; case "D", "U": return .bad; default: return .warn }
    }

    /// O ícone e a cor de um arquivo pelo tipo: poucos tipos, o resto é um documento em cinza.
    static func icon(for name: String) -> (symbol: String, tint: Color) {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return ("swift", Color(red: 0.94, green: 0.50, blue: 0.32))
        case "js", "mjs", "cjs", "jsx": return ("curlybraces", Color(red: 0.88, green: 0.78, blue: 0.36))
        case "ts", "tsx": return ("curlybraces", Color(red: 0.42, green: 0.63, blue: 0.92))
        case "json": return ("curlybraces.square", Color(red: 0.88, green: 0.70, blue: 0.36))
        case "md", "markdown", "txt": return ("doc.text", Color(red: 0.50, green: 0.69, blue: 0.91))
        case "yml", "yaml", "toml", "plist", "xml": return ("list.bullet.indent", Color(red: 0.78, green: 0.56, blue: 0.85))
        case "html", "css", "scss", "vue", "svelte": return ("chevron.left.forwardslash.chevron.right", Color(red: 0.92, green: 0.56, blue: 0.40))
        case "sh", "zsh", "bash": return ("terminal", Color(red: 0.45, green: 0.80, blue: 0.55))
        case "png", "jpg", "jpeg", "gif", "svg", "webp", "icns": return ("photo", Color(red: 0.55, green: 0.75, blue: 0.75))
        case "py": return ("chevron.left.forwardslash.chevron.right", Color(red: 0.45, green: 0.65, blue: 0.90))
        default: return ("doc", Color.white.opacity(0.45))
        }
    }
}

/// O ícone de uma linha da árvore ou de uma aba: pasta em cinza, arquivo com a cor do tipo.
struct FileIcon: View {
    let name: String
    var isFolder = false
    var open = false
    var body: some View {
        let icon = isFolder ? (symbol: open ? "folder" : "folder", tint: Color.white.opacity(0.45)) : FileTreeStyle.icon(for: name)
        Image(systemName: icon.symbol).font(.system(size: 10, weight: .medium)).foregroundStyle(icon.tint)
            .frame(width: 14).accessibilityHidden(true)
    }
}
