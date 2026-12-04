import SwiftUI
import AppKit
import Combine

/// O "Continuar no Filchr" de uma sessão que roda fora: o menu do card, as confirmações e a execução (ver `SessionHandoff`).
@MainActor
enum HandoffFlow {
    private(set) static var shell: ShellState?
    private static var store: SessionStore?
    private static var bag = Set<AnyCancellable>()

    /// Liga a fila "quando terminar" às sessões do app.
    static func configure(shell: ShellState, store: SessionStore, queue: HandoffQueue = .shared) {
        self.shell = shell; self.store = store
        queue.plan = { plan(for: $0) }
        queue.perform = { s in Task { await move(s) } }
        store.$sessions.receive(on: DispatchQueue.main).sink { queue.evaluate($0) }.store(in: &bag)
    }

    static func plan(for s: AgentSession) -> HandoffPlan {
        SessionHandoff.plan(for: s, inFilchrTerminal: shell?.terminal(forProcess: s.pid) != nil,
                            inPtyd: PtyBackgroundStore.shared.session(forProcess: s.pid) != nil, isOwnClaude: ProcessProbe.isOwnClaude)
    }

    /// Troca as ações com efeito nos testes.
    nonisolated(unsafe) static var depsOverride: SessionHandoff.Deps?

    private static func deps() -> SessionHandoff.Deps {
        if let d = depsOverride { return d }
        return .live(open: { id, cwd in shell?.continueConversation(id: id, cwd: cwd) ?? false }, dismiss: { store?.dismiss($0) })
    }

    // MARK: confirmações

    /// O que o menu e a faixa precisam saber sobre uma sessão.
    struct Context { var plan: HandoffPlan; var inFilchr: Bool; var inPtyd: Bool; var waiting: Bool }
    static func context(for s: AgentSession) -> Context {
        let inFilchr = s.pid > 1 && shell?.terminal(forProcess: s.pid) != nil
        let inPtyd = !inFilchr && PtyBackgroundStore.shared.session(forProcess: s.pid) != nil
        return Context(plan: plan(for: s), inFilchr: inFilchr, inPtyd: inPtyd, waiting: HandoffQueue.shared.isWaiting(s.id))
    }

    static func menuItems(for s: AgentSession) -> [TerminalMenuItem]? {
        let c = context(for: s)
        return TerminalMenuModel.items(plan: c.plan, inFilchrTerminal: c.inFilchr, inPtyd: c.inPtyd, waiting: c.waiting, termApp: s.termApp)
    }

    /// Executa uma ação do menu ou da faixa.
    static func perform(_ a: TerminalMenuAction, on s: AgentSession) {
        switch a {
        case .openTerminal: TerminalOpener.focus(s)
        case .continueNow: confirmMove(s)
        case .continueWhenDone: HandoffQueue.shared.wait(s.id)
        case .cancelWait: HandoffQueue.shared.cancel(s.id)
        case .interrupt: confirmInterrupt(s)
        case .take: if let info = PtyBackgroundStore.shared.session(forProcess: s.pid) { PtyBackgroundStore.shared.show(info) }
        }
    }

    // MARK: perguntar e executar (tudo dentro do card, sem janela modal)

    /// Sessão parada: nada em andamento se perde e a conversa volta inteira, então move direto, mostrando o andamento no card. Quem preferir ser perguntado liga em Ajustes.
    static func confirmMove(_ s: AgentSession) {
        guard Preferences.shared.settings.askBeforeHandoff else { start(s, force: false); return }
        HandoffPromptState.shared.set(.confirmMove, for: s.id)
    }

    static func confirmInterrupt(_ s: AgentSession) { HandoffPromptState.shared.set(.confirmInterrupt, for: s.id) }

    /// ✓ no card: segue com o que foi perguntado (ou dispensa o aviso).
    static func accept(_ s: AgentSession) {
        switch HandoffPromptState.shared.prompt(for: s.id) {
        case .confirmMove?, .confirmInterrupt?: start(s, force: false)
        case .confirmForce?: start(s, force: true)
        case .working?: break          // já está andando: um segundo clique não repete
        default: HandoffPromptState.shared.set(nil, for: s.id)
        }
    }

    static func cancel(_ s: AgentSession) { HandoffPromptState.shared.set(nil, for: s.id) }

    /// Marca "andando" na hora (um duplo clique não executa duas vezes) e começa.
    private static func start(_ s: AgentSession, force: Bool) {
        if HandoffPromptState.shared.prompt(for: s.id) == .working { return }          // já está andando: um segundo clique (no item ou no ✓) não repete
        HandoffPromptState.shared.set(.working, for: s.id)
        Task { await run(s, force: force) }
    }

    /// Encerra o Claude de fora e abre a conversa aqui, mostrando o andamento no card. Se der errado, o motivo aparece no próprio card.
    static func run(_ s: AgentSession, force: Bool) async {
        let state = HandoffPromptState.shared
        state.set(.working, for: s.id)
        switch await SessionHandoff.run(s, force: force, deps: deps()) {
        case .moved: announceMoved(s)
        case .stillRunning:
            state.set(force ? .notice("Nem forçando o Claude saiu. Feche-o no terminal de origem e retome a conversa pelo histórico.") : .confirmForce, for: s.id)
        case .notClaude: state.set(.notice("O processo não é mais um Claude seu. Nada foi encerrado."), for: s.id)
        case .openFailed: state.set(.notice("O Claude de fora foi encerrado, mas não consegui abrir a conversa aqui (a pasta pode não existir mais). Retome pelo histórico."), for: s.id)
        }
    }

    /// A conversa passou para o Filchr: o card novo (mesmo id) mostra "Conversa movida do Terminal" por 4 s.
    private static func announceMoved(_ s: AgentSession) {
        let state = HandoffPromptState.shared
        let text = HandoffPromptText.text(.moved(""), termApp: s.termApp, cwd: s.cwd)
        state.set(.moved(text), for: s.id)
        Task { try? await Task.sleep(for: .seconds(HandoffPromptState.movedSeconds)); if case .moved? = state.prompt(for: s.id) { state.set(nil, for: s.id) } }
    }

    /// Para a fila "quando terminar": move sem perguntar (a pessoa já pediu).
    static func move(_ s: AgentSession) async { await run(s, force: false) }
}

/// Os itens do modelo como botões de menu. No clique direito do card o "Abrir no terminal" já existe à parte (`includeOpen: false`).
struct TerminalMenuItems: View {
    let session: AgentSession
    var includeOpen = true
    @ObservedObject private var queue = HandoffQueue.shared
    @ObservedObject private var pty = PtyBackgroundStore.shared

    var body: some View {
        if let items = HandoffFlow.menuItems(for: session) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                if it.action != .openTerminal || includeOpen {
                    if it.separatorBefore { Divider() }
                    Button(it.title) { HandoffFlow.perform(it.action, on: session) }.disabled(!it.enabled)
                }
            }
        }
    }
}

/// Itens do menu do card (clique direito). Só aparecem quando há o que fazer; o motivo de não dar vai para o aviso, não para o menu.
struct HandoffMenu: View {
    let session: AgentSession
    var body: some View { TerminalMenuItems(session: session, includeOpen: false) }
}

/// O ícone do terminal. Numa sessão que roda fora do Filchr ele vira um menu (abrir o terminal de origem ou continuar no Filchr); nas demais continua abrindo o terminal.
struct TerminalIconButton: View {
    let session: AgentSession
    var tint: Color = .claude
    var pointer = true
    var onOpen: () -> Void = {}
    @ObservedObject private var queue = HandoffQueue.shared
    @ObservedObject private var pty = PtyBackgroundStore.shared
    @ObservedObject private var prompts = HandoffPromptState.shared

    var body: some View {
        if let p = prompts.activePrompt(for: session.id) {
            HandoffPromptButtons(session: session, prompt: p)
        } else if HandoffFlow.menuItems(for: session) != nil {
            Menu { TerminalMenuItems(session: session) } label: {
                Image(systemName: "terminal").font(.system(size: 10, weight: .heavy)).foregroundStyle(tint)
                    .frame(width: 22, height: 22).background(tint.opacity(0.2), in: Circle())
                    .overlay(alignment: .bottomTrailing) { Image(systemName: "chevron.down").font(.system(size: 6, weight: .black)).foregroundStyle(tint).offset(x: 1, y: 1) }
                    .padding(3).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .hoverTracking(pointer: pointer)
            .accessibilityLabel("Abrir no terminal ou continuar no Filchr")
        } else {
            IconButton(symbol: "terminal", tint: tint, label: "Abrir no terminal", pointer: pointer) { onOpen(); TerminalOpener.focus(session) }
        }
    }
}

/// A etiqueta "de fora" de um card: com o menu quando dá para continuar no Filchr, senão só a etiqueta.
struct OutsideChipMenu: View {
    let session: AgentSession
    @ObservedObject private var queue = HandoffQueue.shared
    @ObservedObject private var pty = PtyBackgroundStore.shared
    var body: some View {
        if HandoffFlow.menuItems(for: session) != nil {
            Menu { TerminalMenuItems(session: session) } label: { OutsideKindChip(tool: session.tool) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().hoverTracking(pointer: true)
        } else { OutsideKindChip(tool: session.tool) }
    }
}

/// A faixa curta da tela da conversa: onde a pessoa decide "quero continuar isto". Com uma pergunta aberta, ela mesma pergunta (sem janela modal).
struct HandoffBanner: View {
    let session: AgentSession
    @ObservedObject private var queue = HandoffQueue.shared
    @ObservedObject private var pty = PtyBackgroundStore.shared
    @ObservedObject private var state = HandoffBannerState.shared
    @ObservedObject private var prompts = HandoffPromptState.shared

    /// Altura que a faixa ocupa (a conversa da pílula tem altura fixa: o log encolhe por ela).
    static let height: CGFloat = 34

    static func model(for s: AgentSession) -> TerminalMenuModel.Banner? {
        guard !HandoffBannerState.shared.isDismissed(s.id) else { return nil }
        let c = HandoffFlow.context(for: s)
        return TerminalMenuModel.banner(plan: c.plan, inFilchrTerminal: c.inFilchr, inPtyd: c.inPtyd, waiting: c.waiting, termApp: s.termApp)
    }

    /// A faixa aparece quando há o que oferecer, ou enquanto há uma pergunta aberta (mesmo que tenha sido dispensada).
    static func isVisible(for s: AgentSession) -> Bool { HandoffPromptState.shared.activePrompt(for: s.id) != nil || model(for: s) != nil }

    var body: some View {
        if let p = prompts.activePrompt(for: session.id) { promptBar(p) }
        else if let m = Self.model(for: session) {
            bar {
                Text(m.text).font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                TextActionButton(title: m.button, prominent: m.action != .cancelWait) { HandoffFlow.perform(m.action, on: session) }.disabled(!m.enabled)
                IconButton(symbol: "xmark", tint: .white.opacity(0.6), label: "Dispensar a faixa") { state.dismiss(session.id) }.scaleEffect(0.8).frame(width: 22, height: 22)
            }
        }
    }

    @ViewBuilder private func promptBar(_ p: HandoffPrompt) -> some View {
        bar {
            Text(HandoffPromptText.text(p, termApp: session.termApp, cwd: session.cwd)).font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            switch p {
            case .working: ProgressView().controlSize(.small)
            case .notice: TextActionButton(title: "OK", prominent: true) { HandoffFlow.cancel(session) }
            default:
                TextActionButton(title: p == .confirmForce ? "Forçar" : "Continuar", prominent: true) { HandoffFlow.accept(session) }
                TextActionButton(title: "Cancelar") { HandoffFlow.cancel(session) }
            }
        }
    }

    private func bar<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 10).frame(height: Self.height - 4)
            .background(Color.claude.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.card))
            .padding(.bottom, 4)
    }
}

/// "→ Filchr": esta conversa vai ser movida quando o turno terminar.
struct HandoffWaitChip: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "arrow.right.circle").font(.system(size: 8, weight: .bold))
            Text("→ Filchr").font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit()
        }
        .foregroundStyle(Color.claude)
        .padding(.horizontal, 5).padding(.vertical, 1.5).background(Color.claude.opacity(0.14), in: Capsule()).fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel("Vai continuar no Filchr quando o turno terminar")
    }
}
