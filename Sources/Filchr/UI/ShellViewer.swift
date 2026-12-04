import SwiftUI
import AppKit

/// O que ocupa a direita da aba Projetos na tela cheia, além do terminal.
enum ViewerScope: Equatable { case none, file, diff }

extension ShellState {
    /// Na tela cheia o arquivo aberto ocupa a direita; na pílula, só se foi aberto por ela (o painel mostra o arquivo no lugar da lista).
    var viewerScope: ViewerScope { projectsUI.diff != nil ? .diff : (!tabs.isEmpty && !editorHidden && isFullscreen ? .file : .none) }

    /// Abre um arquivo do projeto numa aba ao lado do terminal. `pin`: fixa a aba (clique duplo); sem ele a aba é de prévia e o próximo clique a reaproveita.
    func openFile(root: String, relative: String, pin: Bool = false) {
        projectsUI.diff = nil; changes.closeDiff()
        editorHidden = false
        tabs.open(FileTarget(root: root, relative: relative), pin: pin)
    }

    /// Abre o diff de um arquivo no painel. As abas de arquivo (e o que há de não salvo nelas) continuam abertas por baixo.
    func openDiff(_ t: DiffTarget) { editorHidden = false; showDiff(t) }

    private func showDiff(_ t: DiffTarget) { projectsUI.diff = t; changes.openDiff(t) }

    /// Fecha o que está à vista no painel: o diff, ou a aba do arquivo (perguntando antes se há alterações).
    func closeViewer() {
        if projectsUI.diff != nil { projectsUI.diff = nil; changes.closeDiff() }
        else if let a = tabs.active { tabs.requestClose(a.id) }
    }

    /// Fechar a janela ou sair com alterações não salvas: mostra a aba que as tem, com a pergunta, e nada fecha.
    func askAboutUnsavedTab() {
        guard let t = tabs.firstDirty else { return }
        if projectsUI.diff != nil { projectsUI.diff = nil; changes.closeDiff() }
        editorHidden = false
        tabs.requestClose(t.id)
    }

    /// ⌘\: mostra ou esconde o painel de arquivo. Sem nada aberto não há o que mostrar.
    func toggleEditor() { if !tabs.isEmpty || projectsUI.diff != nil { editorHidden.toggle() } }

    /// Abre o projeto na barra lateral: o grupo que o contém (se houver) também abre, senão o projeto aberto ficava escondido atrás do grupo fechado
    /// e o clique no ±N ou no ↗ "só abria a coluna".
    func focusProject(_ path: String) {
        var target = path
        let want = sessionChanges.canonicalPath(path)          // o mesmo projeto pode vir por outro caminho (atalho de pasta, /var × /private/var)
        for g in projects?.projects ?? [] where g.isGroup {
            if let child = g.children.first(where: { $0.path == path }) ?? g.children.first(where: { sessionChanges.canonicalPath($0.path) == want }) {
                projectsUI.expanded.insert(g.path); target = child.path
            }
        }
        projectsUI.expandedProject = target
    }

    /// Abre o projeto com a seção de Mudanças aberta (o selo ● N e o ⌘⇧D).
    func showChanges(of project: String) {
        focusProject(project); projectsUI.show(.changes); projectsUI.onlyChanges.insert(project)
        projectsUI.listFocused = true; NSApp?.keyWindow?.makeFirstResponder(nil)          // ⌘⇧D e o selo ● N: as setas já navegam pelas mudanças
        changes.loadStats(repo: project)
    }

    /// A raiz do projeto que está em uso: o aberto na lista ou o que contém a pasta do terminal à vista.
    func currentProjectRoot() -> String? {
        if let p = projectsUI.expandedProject { return p }
        guard let dir = terminal?.directory, let catalog = projects else { return nil }
        return ProjectMatch.root(containing: dir, among: catalog.projects.flatMap { $0.isGroup ? $0.children : [$0] }.map(\.path))
    }

    /// ⌘⇧D: abre as mudanças do projeto em uso, na aba Projetos.
    func showChangesOfCurrentProject() {
        guard let root = currentProjectRoot() else { return }
        revealSidebar()
        showChanges(of: root)
    }

    func openQuickOpen() {
        guard let root = currentProjectRoot(), !switcherOpen else { return }
        quickOpenRoot = root
        files.load(root: root)
        quickOpenOpen = true
    }

    func closeQuickOpen() {
        quickOpenOpen = false
        DispatchQueue.main.async { [weak self] in if let v = self?.terminal?.view { v.window?.makeFirstResponder(v) } }
    }

    /// O teclado volta ao terminal à vista (a lista larga o foco).
    func focusTerminal() {
        projectsUI.listFocused = false
        DispatchQueue.main.async { [weak self] in if let v = self?.terminal?.view { v.window?.makeFirstResponder(v) } }
    }

    /// "Ver mudanças" numa sessão: abre o projeto dela já na seção da sessão (na tela cheia, ou na aba Sessão dentro do projeto, na pílula).
    func showSessionChanges(repo: String, sessionID: String) {
        // O projeto na lista pode estar registrado por um atalho da pasta: usa o caminho que a lista conhece.
        let repo = projects?.projects.flatMap { $0.isGroup ? $0.children : [$0] }.first { sessionChanges.canonicalPath($0.path) == sessionChanges.canonicalPath(repo) }?.path ?? repo
        sessionChanges.refresh(sessionID: sessionID, force: true)
        focusProject(repo); projectsUI.show(.session); projectsUI.onlyChanges.insert(repo)
        projectsUI.listFocused = true; NSApp?.keyWindow?.makeFirstResponder(nil)
        setFullscreen(true)          // a pílula só avisa e encaminha: ver o que mudou é no app (e traz a janela para a frente se já estiver aberta)
        revealSidebar()
    }

    /// Seção do projeto que o app abre ao chegar da pílula.
    enum AppSection { case changes, files }

    /// O "↗" da pílula: abre o app no projeto, com Mudanças ou Arquivos já abertos. Ler, ver diff e editar acontece só lá.
    func openInApp(project: String, section: AppSection) {
        focusProject(project)
        switch section {
        case .changes: projectsUI.show(.changes); projectsUI.onlyChanges.insert(project)
        case .files: projectsUI.show(.files); files.load(root: project)
        }
        changes.loadStats(repo: project)
        projectsUI.listFocused = true; NSApp?.keyWindow?.makeFirstResponder(nil)
        setFullscreen(true)
        revealSidebar()
    }

    func toggleFolder(project: String, path: String) {
        let key = project + "|" + path
        if projectsUI.openFolders.contains(key) { projectsUI.openFolders.remove(key) } else { projectsUI.openFolders.insert(key) }
    }

    /// As pastas abertas de um projeto, como caminhos relativos.
    func openFolders(of project: String) -> Set<String> {
        let prefix = project + "|"
        return Set(projectsUI.openFolders.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }
}

extension Color {
    init(_ c: SyntaxColor) { self.init(.sRGB, red: c.r, green: c.g, blue: c.b, opacity: 1) }
}
extension NSColor {
    convenience init(_ c: SyntaxColor) { self.init(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1) }
}
extension SyntaxColor {
    init(_ color: Color) {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .white
        self.init(Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
    }
}

/// O texto do arquivo aberto, num NSTextView: abre já editável (desfazer do sistema, busca ⌘F e seleção), com cor de sintaxe do tema escolhido.
/// Só se reescreve quando o código troca o texto; a cor se refaz alguns instantes depois de parar de digitar.
struct FileEditorView: NSViewRepresentable {
    @ObservedObject var viewer: FileViewerStore
    var theme: SyntaxTheme = SyntaxThemes.theme(id: SyntaxThemes.defaultID)
    var highlight = true
    var onFocusChange: ((Bool) -> Void)? = nil          // a pílula não recolhe enquanto se digita

    private static let fontSize: CGFloat = 12

    final class Coordinator: NSObject, NSTextViewDelegate {
        let viewer: FileViewerStore
        var version = -1
        var wraps: Bool?
        weak var textView: NSTextView?
        var theme: SyntaxTheme?
        var language: SyntaxLanguage = .plain
        var highlight = true
        var work: DispatchWorkItem?
        var paintedText: String?
        init(_ v: FileViewerStore) { viewer = v }
        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            viewer.edit(tv.string)
        }

        /// Cores base do tema no campo (cursor, seleção, texto digitado) e, depois, as cores de cada trecho.
        func configure(_ tv: NSTextView, theme t: SyntaxTheme, language l: SyntaxLanguage, highlight h: Bool) {
            let themeChanged = theme != t || language != l || highlight != h
            theme = t; language = l; highlight = h
            if themeChanged {
                tv.insertionPointColor = NSColor(t.foreground)
                tv.selectedTextAttributes = [.backgroundColor: NSColor(t.foreground).withAlphaComponent(0.25)]
                tv.typingAttributes = [.foregroundColor: NSColor(t.foreground), .font: regular]
                paintedText = nil
            }
            guard paintedText != tv.string else { return }
            schedule(tv, delay: themeChanged || tv.string.utf16.count < 20_000 ? 0.0 : 0.15)
        }

        private var regular: NSFont { NSFont.monospacedSystemFont(ofSize: FileEditorView.fontSize, weight: .regular) }
        private var bold: NSFont { NSFont.monospacedSystemFont(ofSize: FileEditorView.fontSize, weight: .bold) }

        func schedule(_ tv: NSTextView, delay: Double) {
            work?.cancel()
            let text = tv.string, lang = highlight ? language : .plain
            let item = DispatchWorkItem { [weak self, weak tv] in
                let spans = SyntaxHighlighter.spans(text, language: lang)
                DispatchQueue.main.async {
                    guard let self, let tv, tv.string == text, let theme = self.theme else { return }
                    self.apply(spans, to: tv, theme: theme, text: text)
                }
            }
            work = item
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay, execute: item)
        }

        private func apply(_ spans: [SyntaxSpan], to tv: NSTextView, theme: SyntaxTheme, text: String) {
            guard let storage = tv.textStorage else { return }
            let full = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor(theme.foreground), range: full)
            storage.addAttribute(.font, value: regular, range: full)
            for s in spans where s.location + s.length <= storage.length {
                storage.addAttribute(.foregroundColor, value: NSColor(theme.color(s.kind)), range: s.range)
                if s.kind == .heading { storage.addAttribute(.font, value: bold, range: s.range) }
            }
            storage.endEditing()
            paintedText = text
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(viewer) }

    func makeNSView(context: Context) -> NSScrollView {
        let tv = FocusAwareTextView()
        tv.onFocusChange = onFocusChange
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.documentView = tv
        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        tv.delegate = context.coordinator
        tv.drawsBackground = false
        tv.font = NSFont.monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.usesFindBar = true
        tv.isIncrementalSearchingEnabled = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.textContainerInset = NSSize(width: 10, height: 10)
        tv.setAccessibilityLabel("Texto do arquivo")
        context.coordinator.textView = tv
        FileEditorRegistry.current = tv
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        let c = context.coordinator
        if c.version != viewer.textVersion {
            c.version = viewer.textVersion
            tv.string = viewer.text
            tv.undoManager?.removeAllActions()           // desfazer não volta para o arquivo anterior
            tv.scrollToBeginningOfDocument(nil)
            c.paintedText = nil
        }
        tv.isEditable = viewer.canEdit
        let wrap = FileEditorView.wraps(viewer.target?.relative ?? "")
        if c.wraps != wrap {
            c.wraps = wrap
            tv.isHorizontallyResizable = !wrap
            tv.textContainer?.widthTracksTextView = wrap
            tv.textContainer?.containerSize = NSSize(width: wrap ? scroll.contentSize.width : 10_000_000, height: 10_000_000)
            scroll.hasHorizontalScroller = !wrap
            tv.needsLayout = true
        }
        let first = String(viewer.text.prefix(120)).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        c.configure(tv, theme: theme, language: SyntaxLanguage.detect(path: viewer.target?.relative ?? "", firstLine: first), highlight: highlight)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.work?.cancel()
        if FileEditorRegistry.current === coordinator.textView { FileEditorRegistry.current = nil }
    }

    /// Texto corrido (Markdown, .txt) quebra a linha; código e configuração rolam para o lado.
    static func wraps(_ path: String) -> Bool { ["md", "markdown", "txt", "text", "rtf"].contains((path as NSString).pathExtension.lowercased()) }
}

/// O campo de texto do arquivo aberto (para o ⌘F e o Esc saberem onde está o foco).
@MainActor
enum FileEditorRegistry {
    static weak var current: NSTextView?

    static func showFind() {
        guard let tv = current else { return }
        tv.window?.makeFirstResponder(tv)
        let item = NSMenuItem(); item.tag = NSTextFinder.Action.showFindInterface.rawValue
        tv.performTextFinderAction(item)
    }

    /// Esc com a barra de busca aberta fecha só a barra. true = tratado.
    static func hideFindIfVisible() -> Bool {
        guard let tv = current, let scroll = tv.enclosingScrollView, scroll.isFindBarVisible else { return false }
        let item = NSMenuItem(); item.tag = NSTextFinder.Action.hideFindInterface.rawValue
        tv.performTextFinderAction(item)
        tv.window?.makeFirstResponder(tv)
        return true
    }
}

/// Avisa quando o campo de texto ganha ou perde o foco do teclado.
final class FocusAwareTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onFocusChange?(true) }; return ok }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { onFocusChange?(false) }; return ok }
}


/// A que projeto da lista pertence uma pasta (pura, para testar).
enum ProjectMatch {
    /// O projeto que é a própria pasta ou a contém; com vários, o mais específico (o caminho mais longo).
    static func root(containing dir: String, among roots: [String]) -> String? {
        roots.filter { dir == $0 || dir.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }
}
