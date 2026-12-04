import SwiftUI
import AppKit

/// Hospeda a view do terminal (AppKit) dentro da pílula. A mesma view é reaproveitada ao voltar, então nada do que rodava se perde.
/// O contêiner do terminal: a cada layout manda o terminal se repintar (ao voltar da tela cheia a mesma view muda de contêiner e de tamanho, e a janela da
/// pílula ainda encolhe depois). NUNCA muda o frame do terminal aqui: isso, dentro do layout de um NSHostingView, derrubava o app com uma exceção
/// de "needs update constraints" (relatório de queda de 2026-10-06). O tamanho continua por conta do autoresizing.
final class TerminalContainerView: NSView {
    nonisolated(unsafe) private static var counter = 0
    /// Quem nasceu depois é o que está na tela agora. Ao sair da tela cheia o contêiner antigo (da tela cheia) e o novo (da pílula) existem ao mesmo tempo
    /// por um instante, e os dois reclamavam o mesmo terminal a cada atualização: o antigo, já fora da tela, podia ficar com ele e a pílula mostrava um quadro preto.
    let generation: Int
    var dismantled = false

    override init(frame: NSRect) { Self.counter += 1; generation = Self.counter; super.init(frame: frame) }
    required init?(coder: NSCoder) { fatalError("init(coder:) não é usado") }

    /// Este contêiner (`candidate`) deve tomar o terminal de quem o tem agora (`owner`)? Sim se ninguém o tem, se o dono já saiu (desmontado ou sem janela)
    /// ou se o dono é mais antigo. Nunca toma de um contêiner mais novo e vivo.
    static func shouldClaim(owner: NSView?, candidate: TerminalContainerView) -> Bool {
        guard let owner else { return true }
        if owner === candidate { return false }
        guard let o = owner as? TerminalContainerView else { return true }
        return o.dismantled || o.window == nil || o.generation < candidate.generation
    }

    override func layout() {
        super.layout()
        for v in subviews { v.needsDisplay = true }
    }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); needsDisplay = true }
}

struct TerminalHost: NSViewRepresentable {
    let session: TerminalSession
    let onFocusChange: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let container = TerminalContainerView()
        attach(session.view, to: container)
        session.view.onFocusChange = onFocusChange
        return container
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.subviews.filter { $0 !== session.view }.forEach { $0.removeFromSuperview() }      // outro terminal que estava aqui sai
        if let c = nsView as? TerminalContainerView, session.view.superview !== c, TerminalContainerView.shouldClaim(owner: session.view.superview, candidate: c) { attach(session.view, to: c) }
        session.view.onFocusChange = onFocusChange
    }
    static func dismantleNSView(_ nsView: NSView, coordinator: ()) { (nsView as? TerminalContainerView)?.dismantled = true; nsView.subviews.forEach { $0.removeFromSuperview() } }

    private func attach(_ v: NSView, to container: NSView) {
        v.removeFromSuperview()
        v.frame = container.bounds
        v.autoresizingMask = [.width, .height]
        container.addSubview(v)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak container] in container?.subviews.forEach { $0.needsDisplay = true } }      // depois de a janela terminar de redimensionar
    }
}

/// O terminal dentro da pílula: o mesmo cabeçalho da conversa (voltar, nome, branch, tipo) e o terminal de verdade embaixo.
struct TerminalPanel: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var store: SessionStore
    let session: TerminalSession
    @State private var branch: String?
    @State private var newMenuOpen = false          // o menu do "＋" das abas (nova conversa)

    private var name: String { shell.displayName(session).replacingOccurrences(of: " · Claude", with: "") }

    var body: some View {
        if shell.newNotch() { tabbedBody } else { classicBody }
    }

    /// Notch novo (desenho A, 2026-11-16): uma faixa de abas no lugar dos chips e do título; o terminal num painel com o filete de estado.
    private var tabbedBody: some View {
        VStack(spacing: 8) {
            TerminalTabs(shell: shell, current: session, menuOpen: $newMenuOpen).frame(height: NotchLayout.terminalHeader - 6)
            TerminalHost(session: session) { store.setFieldFocused($0) }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .overlay(alignment: .top) { TerminalStateStripe(shell: shell, store: store, session: session) }
                .overlay(alignment: .topTrailing) { if shell.findOpen { FindBar(shell: shell, session: session) } }
                .clipShape(RoundedRectangle(cornerRadius: Radius.panel))
                .overlay(alignment: .bottom) { if let t = shell.fontToast { FontToast(text: t) } }
        }
        .overlay(alignment: .topTrailing) {
            if newMenuOpen {
                NewConversationMenu(shell: shell, current: session) { withAnimation(Hover.ease) { newMenuOpen = false } }.padding(.top, NotchLayout.terminalHeader - 8)
            }
        }
        .overlay { if shell.switcherOpen { SwitcherView(store: store, shell: shell, compact: true).clipShape(RoundedRectangle(cornerRadius: Radius.card)) } }
        .onDisappear { store.setFieldFocused(false) }
    }

    private var classicBody: some View {
        VStack(spacing: 6) {
            if shell.terminalList.count > 1 { TerminalChips(shell: shell, current: session) }
            HStack(spacing: 8) {
                IconButton(symbol: "chevron.left", tint: .white.opacity(0.75), label: "Voltar para os projetos") { shell.hideTerminal(byUser: true) }
                Text(name).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                if let branch { Text(branch).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1) }
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    if let st = shell.claudeState(of: session) { ClaudeStateStar(state: st, size: 11) }
                    Text(session.kind == .claude ? "Claude" : (shell.claudeState(of: session) != nil ? "Claude" : "terminal")).font(.system(size: Typo.meta))
                        .foregroundStyle(shell.claudeState(of: session)?.tint ?? (session.kind == .claude ? Color.claude : .white.opacity(Ink.secondary)))          // a cor do estado, igual à da estrela ao lado
                }
                .padding(.horizontal, 9).padding(.vertical, 3).background(Color.white.opacity(0.1), in: Capsule())
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", tint: .white.opacity(0.75), label: "Tela cheia") { shell.setFullscreen(true) }
                IconButton(symbol: "xmark", tint: .white.opacity(0.75), label: "Encerrar este terminal") { shell.endTerminal() }
            }
            .frame(height: NotchLayout.terminalHeader - 6)
            TerminalHost(session: session) { store.setFieldFocused($0) }
                .padding(.horizontal, 10).padding(.vertical, 8)          // respiro entre a borda e o texto, na mesma cor do terminal
                .overlay(alignment: .top) { TerminalStateStripe(shell: shell, store: store, session: session) }
                .overlay(alignment: .topTrailing) { if shell.findOpen { FindBar(shell: shell, session: session) } }
                .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                .overlay(alignment: .bottom) { if let t = shell.fontToast { FontToast(text: t) } }
                .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.07), lineWidth: 1))      // o foco é o cursor (cheio/vazado), não uma moldura laranja
        }
        .overlay { if shell.switcherOpen { SwitcherView(store: store, shell: shell, compact: true).clipShape(RoundedRectangle(cornerRadius: Radius.card)) } }
        .onAppear { readBranch() }
        .onDisappear { store.setFieldFocused(false) }
    }

    private func readBranch() {
        let dir = session.directory
        DispatchQueue.global(qos: .utility).async {
            let b = GitBranch.read(repo: URL(fileURLWithPath: dir))
            DispatchQueue.main.async { branch = b }
        }
    }
}

/// As abas do terminal na pílula (notch novo): ‹ volta à tela única; uma aba por terminal aberto, com a estrela do Claude na cor do estado
/// (ou o ícone de terminal), o nome e, na ativa ou com o mouse em cima, o ✕ que fecha (pergunta antes se há o que perder); "＋" abre a busca
/// "Abrir em…" da tela única. Muitas abas rolam para o lado.
struct TerminalTabs: View {
    @ObservedObject var shell: ShellState
    let current: TerminalSession
    @Binding var menuOpen: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in          // o estado do Claude muda sem aviso: relê a cada segundo
            HStack(spacing: 4) {
                HoverGlyphButton(symbol: "chevron.left", size: 11, frame: 24, label: "Voltar") { withAnimation(Anim.morph) { shell.hideTerminal(byUser: true) } }
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 2) {
                            ForEach(shell.tabTerminals(current: current)) { t in TerminalTab(shell: shell, session: t, on: t === current).id(t.id) }
                        }
                    }
                    .onAppear { proxy.scrollTo(current.id) }
                    .onChange(of: current.id) { _, id in withAnimation(Hover.ease) { proxy.scrollTo(id) } }
                }
                // O "＋" fica fora da rolagem: com muitas abas ele não some. Abre o menu de nova conversa (pasta atual, fixados, outra pasta).
                HoverGlyphButton(symbol: "plus", size: 11, frame: 24, label: "Nova conversa") { withAnimation(Hover.ease) { menuOpen.toggle() } }
                    .help("Nova conversa ou terminal (⌘T: nesta pasta)")
            }
        }
    }
}

/// Uma aba de terminal: ativa com fundo; as outras acendem com o mouse. O ✕ aparece na ativa e com o mouse em cima.
struct TerminalTab: View {
    @ObservedObject var shell: ShellState
    let session: TerminalSession
    let on: Bool
    @State private var hovering = false

    var body: some View {
        let claude = shell.claudeState(of: session)
        let confirming = shell.confirmingEnd == session.id
        HStack(spacing: 6) {
            Group {
                if let claude { ClaudeStateStar(state: claude, size: 11) }
                else { Image(systemName: "apple.terminal").font(.system(size: 10)).foregroundStyle(session.exitCode == nil ? Color.ink2 : Color.ink3) }
            }
            .frame(width: 14)
            Text(confirming ? "Encerrar?" : shell.displayName(session).replacingOccurrences(of: " · Claude", with: ""))
                .font(.system(size: Typo.meta, weight: on ? .semibold : .regular)).foregroundStyle(on ? Color.ink1 : Color.ink2).lineLimit(1)
                .frame(maxWidth: 170, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            if confirming {
                Button { shell.confirmingEnd = nil; shell.end(session) } label: { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.bad) }
                    .buttonStyle(.plain).pointerCursor().accessibilityLabel("Confirmar: encerrar")
                Button { shell.confirmingEnd = nil } label: { Image(systemName: "arrow.uturn.backward").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.ink2) }
                    .buttonStyle(.plain).pointerCursor().accessibilityLabel("Cancelar")
            } else if on || hovering {
                // o clique no ✕ fecha na hora (2026-11-17); só o ⌘W pergunta antes
                Button { shell.end(session) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.ink3).frame(width: 14, height: 14).contentShape(Rectangle()) }
                    .buttonStyle(.plain).pointerCursor().accessibilityLabel("Fechar este terminal")
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(Color.white.opacity(on ? 0.1 : (hovering ? 0.06 : 0)), in: RoundedRectangle(cornerRadius: Radius.control))
        .contentShape(Rectangle())
        .onTapGesture { if !on { withAnimation(Anim.morph) { shell.showTerminal(session) } } }
        .hoverTracking(pointer: !on) { hovering = $0 }
        .animation(Hover.ease, value: hovering)
        .help(session.directory)
    }
}

/// A fileira de terminais abertos: uma "aba" por terminal, com a bolinha de estado (verde rodando, cinza aberto, vermelho saiu com erro).
/// Aparece dentro do terminal (com mais de um) e no topo da aba Projetos (com pelo menos um). Clicar abre aquele terminal.
/// Fechar: ✕ no chip sob o mouse; se roda um comando (ou é um Claude) o chip pede confirmação ali mesmo. "Limpar N" tira os que já saíram.
struct TerminalChips: View {
    @ObservedObject var shell: ShellState
    let current: TerminalSession?
    @State private var confirmingAll = false

    var body: some View {
        // "rodando" muda sem aviso (o comando termina sozinho): relê a cada segundo.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if confirmingAll { confirmAllChip } else {
                        ForEach(shell.terminalList) { t in
                            if shell.confirmingEnd == t.id { confirmChip(t) } else { TerminalChip(session: t, on: t === current, shell: shell, askToEnd: { ask($0) }, askToEndAll: { askAll() }) }
                        }
                        if shell.exitedTerminalCount > 0 {
                            Button { shell.clearExited() } label: {
                                Text("Limpar \(shell.exitedTerminalCount)").font(.system(size: Typo.meta, weight: .medium)).foregroundStyle(.white.opacity(Ink.secondary))
                                    .padding(.horizontal, 9).frame(height: 24)
                                    .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.22), lineWidth: 1)).contentShape(Rectangle())
                            }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Limpar os terminais que já saíram")
                        }
                    }
                }
            }
            .frame(height: 24)
        }
    }

    /// Fecha direto; só pergunta quando há algo a perder (um comando rodando ou um Claude).
    private func ask(_ t: TerminalSession) { shell.end(t) }          // clique no ✕: fecha na hora
    private func askAll() {
        if shell.terminalList.contains(where: { shell.needsConfirmationToEnd($0) }) { confirmingAll = true } else { shell.endAll() }
    }

    private func confirmChip(_ t: TerminalSession) -> some View {
        let name = shell.displayName(t)
        return HStack(spacing: 6) {
            Text("Encerrar \(name)?").lineLimit(1)
            Button { shell.confirmingEnd = nil; shell.end(t) } label: { glyph("checkmark", fill: Color.bad.opacity(0.55)) }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Confirmar: encerrar \(name)")
            Button { shell.confirmingEnd = nil } label: { glyph("arrow.uturn.backward", fill: .white.opacity(0.14)) }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Cancelar")
        }
        .font(.system(size: Typo.meta)).foregroundStyle(.white).padding(.leading, 9).padding(.trailing, 5).frame(height: 24)
        .background(Color.bad.opacity(0.22), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private var confirmAllChip: some View {
        HStack(spacing: 6) {
            Text("Encerrar todos? Há \(shell.liveTerminalCount) vivos").lineLimit(1)
            Button { confirmingAll = false; shell.endAll() } label: { glyph("checkmark", fill: Color.bad.opacity(0.55)) }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Confirmar: encerrar todos")
            Button { confirmingAll = false } label: { glyph("arrow.uturn.backward", fill: .white.opacity(0.14)) }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Cancelar")
        }
        .font(.system(size: Typo.meta)).foregroundStyle(.white).padding(.leading, 9).padding(.trailing, 5).frame(height: 24)
        .background(Color.bad.opacity(0.22), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private func glyph(_ symbol: String, fill: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(.white).frame(width: 16, height: 16)
            .background(fill, in: RoundedRectangle(cornerRadius: Radius.control)).contentShape(Rectangle())
    }
}

/// Uma aba de terminal. O ✕ só aparece com o mouse em cima (ou na aba que está aberta).
private struct TerminalChip: View {
    let session: TerminalSession
    let on: Bool
    @ObservedObject var shell: ShellState
    let askToEnd: (TerminalSession) -> Void
    let askToEndAll: () -> Void
    @State private var hovering = false

    var body: some View {
        let t = session
        let dot: Color = t.exitCode != nil ? ((t.exitCode ?? 0) == 0 ? .white.opacity(0.4) : .bad) : (t.isBusy ? .ok : .white.opacity(0.5))
        let claude = shell.claudeState(of: t)             // com Claude: a estrela dele; sem Claude: a bolinha
        let name = shell.displayName(t)
        return HStack(spacing: 6) {
            Button { shell.showTerminal(t) } label: {
                HStack(spacing: 6) {
                    if let claude { ClaudeStateStar(state: claude, size: 13) } else { Circle().fill(dot).frame(width: 6, height: 6) }
                    Text(name).lineLimit(1).truncationMode(.tail).frame(maxWidth: 230, alignment: .leading).fixedSize(horizontal: true, vertical: false)          // o nome da conversa pode ser longo: corta no fim
                    if let code = t.exitCode, code != 0 { Text("saiu \(code)").font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(Color.bad) }
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Terminal de \(name)")
            if hovering || on {
                Button { askToEnd(t) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.7)).frame(width: 16, height: 16)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.control)).contentShape(Rectangle())
                }.buttonStyle(.plain).pointerCursor().accessibilityLabel("Encerrar \(name)")
            }
        }
        .font(.system(size: Typo.meta)).foregroundStyle(on ? .white : .white.opacity(Ink.secondary))
        .padding(.leading, 9).padding(.trailing, hovering || on ? 5 : 9).frame(height: 24)
        .background(Color.white.opacity(on ? 0.16 : 0.08), in: RoundedRectangle(cornerRadius: Radius.card))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Abrir") { shell.showTerminal(t) }
            Button("Encerrar este terminal") { askToEnd(t) }
            Button("Encerrar todos os terminais") { askToEndAll() }
            if shell.exitedTerminalCount > 0 { Button("Limpar os que saíram") { shell.clearExited() } }
        }
    }
}

/// O aviso do tamanho da fonte, no pé do terminal.
struct FontToast: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: Typo.body, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 11).padding(.vertical, 5).background(Color(white: 0.12).opacity(0.96), in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.14))).padding(.bottom, 12).allowsHitTesting(false)
    }
}

/// O menu do "＋" das abas: nova conversa na pasta do terminal à vista, nos repos fixados e (sem fixados) nos recentes, ou em outra pasta.
/// Clicar no nome abre o Claude; o botão "Terminal" da linha abre um terminal comum. Sempre abre um novo (como o ＋ da lista de projetos).
struct NewConversationMenu: View {
    @ObservedObject var shell: ShellState
    let current: TerminalSession
    let close: () -> Void

    private var all: [Project] { LaunchTargets.flatten(shell.projects?.projects ?? []) }
    private var pinned: [Project] { LaunchTargets.pinned(all, paths: shell.launcherPins.paths) }
    /// Sem fixados, os recentes (3); com fixados, a seção some para o menu não crescer.
    private var recents: [Project] {
        pinned.isEmpty ? LaunchTargets.recents(all, lastUsed: shell.projectUsage.lastUsed, limit: 3) : []
    }
    private var here: String { (current.directory as NSString).lastPathComponent }

    func open(_ kind: TerminalSession.Kind, _ path: String) {
        close()
        withAnimation(Anim.morph) { shell.openTerminal(kind, in: path, forceNew: true) }
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)          // clicar fora fecha
            VStack(alignment: .leading, spacing: 2) {
                header("Nova conversa")
                NewConversationRow(icon: "asterisk", title: "Nesta pasta", detail: here, shortcut: "⌘T", open: { open(.claude, current.directory) }, openShell: { open(.shell, current.directory) })
                NewConversationRow(icon: "magnifyingglass", title: "Em outra pasta…", detail: nil, shortcut: nil, open: {
                    close(); shell.launcherFocusRequest = true
                    withAnimation(Anim.morph) { shell.hideTerminal(byUser: true) }
                }, openShell: nil)
                if !pinned.isEmpty {
                    divider; header("Fixados")
                    ScrollView { VStack(spacing: 2) { ForEach(pinned) { p in repo(p) } } }.scrollIndicators(.hidden).frame(maxHeight: 5 * 32)
                }
                if !recents.isEmpty { divider; header("Recentes"); ForEach(recents) { p in repo(p) } }
            }
            .padding(6).frame(width: 300)
            .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: Radius.panel).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.5), radius: 14, y: 6)
        }
    }

    private func repo(_ p: Project) -> some View {
        NewConversationRow(icon: "asterisk", title: p.name, detail: nil, shortcut: nil, open: { open(.claude, p.path) }, openShell: { open(.shell, p.path) })
    }
    private func header(_ t: String) -> some View {
        Text(t).font(.system(size: Typo.caption, weight: .medium)).textCase(.uppercase).foregroundStyle(Color.ink3).padding(.horizontal, 9).padding(.top, 4)
    }
    private var divider: some View { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 3) }
}

struct NewConversationRow: View {
    let icon: String
    let title: String
    let detail: String?
    let shortcut: String?
    let open: () -> Void
    let openShell: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(hovering ? Color.info : Color.ink3).frame(width: 14)
            Text(title).font(.system(size: Typo.body)).foregroundStyle(Color.ink1).lineLimit(1)
            if let detail { Text("· \(detail)").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1) }
            Spacer(minLength: 6)
            if hovering, let openShell {
                Button(action: openShell) {
                    Label("Terminal", systemImage: "apple.terminal").font(.system(size: Typo.caption)).foregroundStyle(Color.ink2)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain).pointerCursor().accessibilityLabel("Abrir terminal comum")
            } else if let shortcut {
                Text(shortcut).font(.system(size: Typo.caption, design: .monospaced)).foregroundStyle(Color.ink3)
            }
        }
        .padding(.horizontal, 9).frame(height: 30)
        .background(Color.white.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: Radius.card))
        .contentShape(Rectangle()).onTapGesture(perform: open).onHover { hovering = $0 }.pointerCursor()
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
    }
}
