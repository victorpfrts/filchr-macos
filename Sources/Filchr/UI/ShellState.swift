import SwiftUI
import Combine

/// Estado da casca que não é de nenhum módulo: qual aba da pílula aberta está escolhida quando ela não é uma visão de música,
/// e os dados dos módulos que têm tela própria (hoje, as Notas).
@MainActor
final class ShellState: ObservableObject {
    enum Choice { case auto, notes, projects, views, ci, terminals }

    let notes: NoteStore
    var projects: ProjectCatalog?
    var opener: ProjectOpener?
    /// Qual aba o usuário escolheu nesta abertura. `auto` = ainda não escolheu: o app decide (ver `showsNotes`). Volta a `auto` ao recolher.
    @Published var choice: Choice = .auto
    let projectsUI = ProjectsUIState()
    let changes = ChangesStore()          // +/− das mudanças e o diff aberto (pílula e tela cheia)
    let files = ProjectFilesStore()       // a lista de arquivos de cada projeto (árvore)
    let sessionTitles = SessionTitleStore()          // o nome de cada conversa viva (título do Claude, primeira mensagem)
    let sessionChanges: SessionChangesStore          // o que o Claude mudou em cada sessão (retrato do início contra agora)
    let tabs = ViewerTabs()          // as abas de arquivo abertas ao lado do terminal na tela cheia (editáveis)
    /// A aba à vista (ou um visualizador vazio, sem abas): quem só lê o estado do arquivo olha aqui.
    var viewer: FileViewerStore { tabs.viewer }
    @Published var editorHidden = false          // ⌘\: esconde o painel de arquivo (as abas continuam abertas)
    let notesUI = NotesUIState()
    private var forwarding = Set<AnyCancellable>()
    /// Tema, opacidade e desfoque do terminal. Muda quando o usuário mexe nos Ajustes, e todos os terminais abertos acompanham na hora.
    @Published private(set) var appearance = TerminalAppearance()

    // MARK: Tela cheia
    /// A pílula em escala de tela: o mesmo topo (abas, terminais), com o terminal e as listas grandes.
    @Published private(set) var isFullscreen = false
    /// A tela cheia é a janela de aplicativo (ADR 2026-10-08): Dock, ⌘Tab e redimensionar; a pílula continua no notch.
    /// O controlador da janela se liga aqui: ele abre a janela (ou a traz para a frente) e a fecha ao sair.
    var onFullscreenChange: ((Bool) -> Void)?
    func setFullscreen(_ on: Bool) {
        if on == isFullscreen {
            if on { onFullscreenChange?(true) }          // já aberta: o botão da pílula a traz para a frente
            return
        }
        if !on, tabs.anyDirty { askAboutUnsavedTab(); return }          // com alterações não salvas, pergunta antes de fechar a janela
        if on { sidebarOpen = loadSidebar() }          // a janela abre como o usuário a deixou da última vez
        isFullscreen = on
        if !on { historyDrawerOpen = false }
        onFullscreenChange?(on)
    }
    func toggleFullscreen() { setFullscreen(!isFullscreen) }

    /// A barra lateral (projetos, mudanças e arquivos) do app. A escolha do usuário (⌘B ou o botão) fica guardada; o que chega do notch (↗, ±N)
    /// só a mostra naquela vez, sem trocar a escolha guardada.
    /// O filtro dos contadores do topo da faixa de sessões (nada = todas). Passageiro: não fica guardado.
    @Published var stripFilter: FullscreenAgents.StateFilter?

    /// A barra compacta está à mostra (flutuando, porque o mouse encostou na borda esquerda). Passageira: não fica guardada.
    @Published var sidebarRevealed = false

    @Published private(set) var sidebarOpen = false
    var loadSidebar: () -> Bool = { Preferences.shared.settings.appSidebarOpen }
    var saveSidebar: (Bool) -> Void = { Preferences.shared.settings.appSidebarOpen = $0 }
    /// Fixa a barra (ancorada) ou volta ao modo compacto (escondida de verdade). A escolha fica guardada.
    func toggleSidebar() { sidebarOpen.toggle(); sidebarRevealed = false; saveSidebar(sidebarOpen) }
    func revealSidebar() { sidebarOpen = true }

    /// O card escolhido na aba Agentes da tela cheia (uma sessão de agente ou um terminal sem agente).
    @Published var fullscreenSelection: FullscreenAgents.Selection?

    /// O Repos (Board, PRs e Pipelines) tem janela própria (ADR 2026-11-19): o app fica só com os arquivos. `reposFocus`: o aviso que trouxe você até lá.
    @Published var reposFocus: String?
    /// Quem abre a janela de Repos (a pílula a define ao subir); nos testes fica vazio.
    var openReposWindow: () -> Void = {}
    /// O ponto único de entrada do Repos: do aviso no notch, do cartão da pílula fechada ou do link da aba Repos.
    func openRepos(alertID: String? = nil, area: CIArea? = nil) {
        if let area { ci?.area = area }
        if let id = alertID, let a = ciAlerts?.visibleAlerts.first(where: { $0.id == id }) { ci?.area = a.kind.area }
        reposFocus = alertID
        openReposWindow()
    }

    /// Notch em tela única: o texto da barra "Abrir" (fica aqui para a altura da pílula acompanhar os resultados).
    @Published var launcherQuery = ""
    /// O campo do "Abrir" tem o foco: vazio, mostra a lista dos recentes.
    @Published var launcherFocused = false
    /// O "＋" das abas do terminal pede o foco no campo "Abrir em…" quando a tela única aparecer.
    @Published var launcherFocusRequest = false
    /// Os fixos do "Abrir". Injetável nos testes.
    var launcherPins: LauncherPins = .shared
    /// Quando cada pasta abriu um terminal ou um Claude. Injetável nos testes.
    var projectUsage: ProjectUsage = .shared

    /// Os avisos de CI do tipo que a asa mostrava quando a pílula abriu: as linhas deles acendem no painel Azure (desenho B de 2026-11-25). Vazio se a asa não mostrava CI.
    var wingFocus: Set<String> = []
    func captureWingFocus(_ alert: Alert?) {
        guard let alert, alert.module == .ci, let alerts = ciAlerts?.notchAlerts, let kind = alerts.first(where: { $0.id == alert.id })?.kind else { wingFocus = []; return }
        wingFocus = Set(alerts.filter { $0.kind == kind }.map(\.id))          // o número da asa conta todos do mesmo tipo: acendem todos
    }

    /// Pendências de CI que já puxaram a aba Repos ao abrir: não puxam de novo.
    var pulledAlerts: Set<String> = []
    /// A pílula acabou de abrir: no notch novo, escolhe a aba pela urgência (`OpeningTab`); sem urgência, fica a última usada.
    func applyOpeningTab(pending: Int, music: MusicStore, hasRepos: Bool) {
        guard newNotch() else { return }
        let problems = (ciAlerts?.notchAlerts ?? []).filter { $0.kind.notchSurface == .card }.map(\.id)
        pulledAlerts.formIntersection(Set(problems))          // a causa sumiu: se voltar, puxa de novo
        switch OpeningTab.decide(terminalOnScreen: terminal != nil, pending: pending, ciProblems: problems, alreadyPulled: pulledAlerts, hasRepos: hasRepos) {
        case .none: break
        case .agents: selectTab(.view(music.hasMusic ? .mesclado : .claude), music: music)
        case .repos(let ids): selectTab(.ci, music: music); pulledAlerts.formUnion(ids)
        }
    }
    /// O trocador (⌘K) está aberto? Enquanto está, o teclado é dele: os atalhos da tela cheia (inclusive o Esc) não agem.
    @Published var switcherOpen = false
    /// A lista de projetos da tela cheia se registra aqui para receber as setas, ⏎ e Esc pelo monitor de teclas (que vale com o foco fora de campos).
    var projectsKeyHandler: ((ProjectsListKey) -> Bool)?
    /// Abrir arquivo por nome (⌘P) está aberto? Modal como o trocador.
    @Published var quickOpenOpen = false
    var quickOpenRoot: String?
    /// A busca (⌘F) está aberta no terminal à vista? Modal como o trocador: o teclado é do campo de busca.
    @Published private(set) var findOpen = false
    /// Aumenta a cada ⌘F: a barra aberta reage e põe o foco de volta no campo.
    @Published private(set) var findFocusTick = 0
    func openFind() {
        guard terminal != nil, !switcherOpen else { return }
        findOpen = true; findFocusTick += 1
    }
    func closeFind() {
        guard findOpen else { return }
        findOpen = false
        terminal?.clearFind()
        DispatchQueue.main.async { [weak self] in if let v = self?.terminal?.view { v.window?.makeFirstResponder(v) } }
    }

    /// O aviso do tamanho da fonte ("15 pt"): aparece por 1 s depois de ⌘+ ⌘− ⌘0.
    @Published private(set) var fontToast: String?
    private var fontToastTask: DispatchWorkItem?
    @MainActor func changeFontSize(by step: Double, prefs: Preferences? = nil) { let p = prefs ?? Preferences.shared; setFontSize(p.settings.terminalFontSize + step, prefs: p) }
    @MainActor func resetFontSize(prefs: Preferences? = nil) { setFontSize(TerminalAppearance.defaultFontSize, prefs: prefs ?? Preferences.shared) }
    @MainActor private func setFontSize(_ v: Double, prefs: Preferences) {
        let size = TerminalAppearance.clampFontSize(v)
        prefs.settings.terminalFontSize = size
        fontToast = "\(Int(size)) pt"
        fontToastTask?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.fontToast = nil }
        fontToastTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
    }

    func closeSwitcher() {
        switcherOpen = false
        DispatchQueue.main.async { [weak self] in if let v = self?.terminal?.view { v.window?.makeFirstResponder(v) } }      // o teclado volta ao terminal à vista
    }

    init(notes: NoteStore, settings: AnyPublisher<LayoutSettings, Never>? = nil, sessionChanges: SessionChangesStore? = nil) {
        self.notes = notes
        self.sessionChanges = sessionChanges ?? SessionChangesStore()          // os testes passam uma sem arquivo, para não escrever nos dados do usuário
        let settings = settings ?? Preferences.shared.$settings.eraseToAnyPublisher()
        // O tamanho da pílula depende da busca, dos grupos abertos e do modo das Notas, que moram nestes objetos. Quem observa a casca
        // (a pílula) precisa ser avisado quando eles mudam: sem isto, ela só recalculava o tamanho quando outra coisa a redesenhava.
        settings.map(TerminalAppearance.init).removeDuplicates()
            .sink { [weak self] a in
                guard let self else { return }
                self.appearance = a
                self.terminalList.forEach { $0.apply(a) }
            }.store(in: &forwarding)
        settings.map(\.showConversationForTerminalSessions).removeDuplicates().sink { [weak self] in self?.preferConversation = $0 }.store(in: &forwarding)
        projectsUI.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
        tabs.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)          // abrir, trocar e fechar abas redesenha a lista (o arquivo escolhido)
        notesUI.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
        changes.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)          // +/− chegando redesenha a lista
        files.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
        self.sessionChanges.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
        self.sessionTitles.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &forwarding)
    }

    // MARK: Terminais dentro da pílula
    /// Os terminais abertos (um por pasta e tipo) continuam vivos enquanto o app estiver aberto; `terminal` é o que aparece agora.
    @Published private(set) var terminals: [String: TerminalSession] = [:]
    private var terminalOrder: [String] = []         // ordem em que foram abertos (as abas de terminal seguem esta ordem)
    @Published private(set) var terminal: TerminalSession?
    var terminalFactory: (TerminalSession.Kind, String) -> TerminalSession = { kind, dir in
        TerminalSession(kind: kind, directory: dir, command: kind == .claude ? "exec claude" : nil)
    }

    static func terminalKey(_ kind: TerminalSession.Kind, _ path: String) -> String { "\(kind == .claude ? "claude" : "shell")|\(path)" }

    /// Mostra o terminal da pasta; se já havia um aberto (e ainda vivo), volta a ele em vez de abrir outro.
    /// Mostra o terminal da pasta. Sem `forceNew`, volta ao que já está aberto (e vivo) do mesmo tipo na pasta, se houver.
    /// Com `forceNew` (o clique nos botões da lista de projetos) abre SEMPRE um terminal novo: dá para ter dois Claude na mesma pasta.
    func openTerminal(_ kind: TerminalSession.Kind, in path: String, forceNew: Bool = false) {
        projectUsage.record(path)          // o ranking dos recentes do "Abrir"
        if !forceNew, let existing = terminalList.last(where: { $0.kind == kind && $0.directory == path && $0.exitCode == nil }) {
            dismissViewerForTerminal(); terminal = existing; return
        }
        register(terminalFactory(kind, path))
    }

    /// Fábrica do Claude aberto já com uma primeira mensagem (o texto de uma nota). Separada para os testes não rodarem o `claude` de verdade.
    var claudePromptFactory: (String, String) -> TerminalSession = { dir, prompt in
        TerminalSession(kind: .claude, directory: dir, command: "exec claude " + LaunchScript.quote(prompt))
    }

    /// Fábrica do Claude que retoma uma conversa antiga (`claude --resume <id>`). Separada para os testes não rodarem o `claude` de verdade.
    var claudeResumeFactory: (ConversationSummary) -> TerminalSession = { c in
        TerminalSession(kind: .claude, directory: c.cwd, command: "exec claude --resume " + LaunchScript.quote(c.id))
    }

    /// Retoma uma conversa antiga num terminal do Filchr, na pasta onde ela foi aberta. false: a pasta não existe mais.
    @discardableResult
    func resume(_ c: ConversationSummary) -> Bool {
        guard FileManager.default.fileExists(atPath: c.cwd) else { return false }
        register(claudeResumeFactory(c))
        return true
    }

    /// Abre, num terminal novo do Filchr, o Claude na pasta com `prompt` como primeira mensagem.
    func openClaude(in path: String, prompt: String) {
        register(claudePromptFactory(path, prompt))
    }

    func register(_ s: TerminalSession, show: Bool = true) {
        let key = UUID().uuidString                      // uma chave por terminal: pode haver vários do mesmo tipo e pasta
        s.onExit = { [weak self] _ in self?.objectWillChange.send(); self?.saveRestorable() }      // o selo e as abas mudam de cor quando ele sai
        terminals[key] = s
        terminalOrder.append(key)
        if show { dismissViewerForTerminal(); terminal = s; fullscreenSelection = nil }
        saveRestorable()
    }

    // MARK: Restauração dos terminais (sobrevivem a reiniciar o app)
    var restoreStore: UserDefaults = .standard
    var restoreEnabled: () -> Bool = { Preferences.shared.settings.restoreTerminals }
    /// Fábrica dos terminais restaurados (o Claude retoma a última conversa da pasta). Separada para os testes não abrirem processos.
    var restoreFactory: (TerminalRestore.Entry) -> TerminalSession = { e in
        TerminalSession(kind: e.kind, directory: e.directory, command: e.kind == .claude ? ShellState.restoreCommand(sessionID: e.sessionID) : nil)
    }

    /// Com o id da conversa, retoma exatamente ela (vários Claude na mesma pasta voltam cada um com a sua); sem ele ou se falhar, a última da pasta.
    static func restoreCommand(sessionID: String?) -> String {
        guard let id = sessionID, !id.isEmpty else { return "claude --continue || exec claude" }
        return "claude --resume \(LaunchScript.quote(id)) || claude --continue || exec claude"
    }

    /// A última conversa conhecida de cada terminal: a sessão some da lista ao encerrar, mas o terminal ainda deve voltar com ela.
    private var lastSessionIDs: [ObjectIdentifier: String] = [:]
    private var restoreFrozen = false
    /// Ao sair, os terminais morrem com o app e cada saída regravaria a lista sem eles: congela o que já está salvo.
    func freezeRestorable() { saveRestorable(); restoreFrozen = true }

    /// Guarda a lista dos terminais vivos. O processo em si não sobrevive (um PTY morre com o app); o que volta é a pasta e o tipo.
    func saveRestorable(isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) {
        guard !restoreFrozen else { return }
        let sessions = sessionsProvider()
        let entries = terminalList.filter { $0.exitCode == nil }.map { t -> TerminalRestore.Entry in
            var id: String?
            if t.kind == .claude {
                id = sessions.first { $0.pid > 1 && isInside($0.pid, t.shellPid) }?.id
                if let id { lastSessionIDs[ObjectIdentifier(t)] = id } else { id = lastSessionIDs[ObjectIdentifier(t)] }
            }
            return TerminalRestore.Entry(kind: t.kind, directory: t.directory, sessionID: id)
        }
        TerminalRestore.save(entries, to: restoreStore)
    }

    /// Reabre, sem mostrar, os terminais da última execução. Pasta que não existe mais é ignorada.
    @discardableResult
    func restoreTerminals() -> Int {
        guard restoreEnabled(), terminals.isEmpty else { return 0 }
        let entries = TerminalRestore.load(from: restoreStore).filter { FileManager.default.fileExists(atPath: $0.directory) }
        entries.forEach { e in
            let t = restoreFactory(e)
            if let id = e.sessionID, !id.isEmpty { lastSessionIDs[ObjectIdentifier(t)] = id }          // dá nome à aba antes de o Claude reportar a sessão
            register(t, show: false)
        }
        return entries.count
    }

    /// O nome de um terminal para as abas e os cards: "Acme", "Acme · Claude" e, se há mais de um igual, "Acme · Claude (2)".
    /// O nome da conversa que roda neste terminal (título do Claude ou primeira mensagem), se houver.
    func conversationTitle(of t: TerminalSession, isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> String? {
        guard t.exitCode == nil else { return nil }
        if let s = sessionsProvider().first(where: { $0.pid > 1 && isInside($0.pid, t.shellPid) }) { return sessionTitles.titles[s.id] }
        // Claude restaurado que ainda não mandou evento (não é uma sessão viva): o nome vem da conversa que ele retomou (id guardado → 1ª mensagem).
        guard let id = lastSessionIDs[ObjectIdentifier(t)] else { return nil }
        return history?.items.first { $0.id == id }?.title
    }

    func displayName(_ t: TerminalSession) -> String {
        let folder = (t.directory as NSString).lastPathComponent
        if let title = conversationTitle(of: t) { return "\(folder) · \(title)" }          // o nome da conversa distingue dois Claude na mesma pasta
        let base = folder + (t.kind == .claude ? " · Claude" : "")
        let same = terminalList.filter { $0.kind == t.kind && $0.directory == t.directory }
        guard same.count > 1, let i = same.firstIndex(where: { $0 === t }), i > 0 else { return base }
        return "\(base) (\(i + 1))"
    }

    /// Os terminais que as abas da pílula mostram: os mesmos do "Agora" (terminal comum vivo e Claude com sessão viva), mais o que está à vista
    /// e o Claude aberto há pouco (a sessão só aparece com o primeiro evento). O Claude restaurado que ainda não reportou sessão fica fora.
    func tabTerminals(current: TerminalSession?, now: Date = Date(), grace: TimeInterval = 120, isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> [TerminalSession] {
        let live = sessionsProvider()
        func recency(_ t: TerminalSession) -> Date { live.first { $0.pid > 1 && isInside($0.pid, t.shellPid) }?.lastInteraction ?? t.startedAt }
        return terminalList.filter { t in
            if t === current { return true }
            guard t.exitCode == nil else { return false }
            if t.kind != .claude { return true }
            if now.timeIntervalSince(t.startedAt) < grace { return true }
            return live.contains { $0.pid > 1 && isInside($0.pid, t.shellPid) }
        }.enumerated().sorted { a, b in          // a conversa mexida por último primeiro; empate mantém a ordem de abertura
            let (ra, rb) = (recency(a.element), recency(b.element))
            return ra != rb ? ra > rb : a.offset < b.offset
        }.map(\.element)
    }

    /// Todos os terminais, na ordem em que foram abertos (vivos e os que já saíram, até serem encerrados ou reabertos).
    var terminalList: [TerminalSession] { terminalOrder.compactMap { terminals[$0] } }

    /// Troca o terminal que está na tela por outro já aberto (a fileira de abas de terminal).
    /// Mostra outro terminal. Limpa o card escolhido na tela cheia: a seleção passa a seguir o terminal que está à vista (quem escolhe um card
    /// define a seleção DEPOIS desta chamada).
    func showTerminal(_ session: TerminalSession) {
        guard terminals.values.contains(where: { $0 === session }) else { return }
        if findOpen, terminal !== session { closeFind() }          // a busca é do terminal que estava à vista
        dismissViewerForTerminal()
        terminal = session
        fullscreenSelection = nil
    }

    /// Quem pede um terminal quer vê-lo. Na tela cheia o terminal já fica ao lado do arquivo ou do diff, que continuam abertos;
    /// na pílula o diff sai da frente (a pílula nunca mostra arquivo).
    private func dismissViewerForTerminal() {
        guard !isFullscreen else { return }
        if projectsUI.diff != nil { projectsUI.diff = nil; changes.closeDiff() }
    }

    /// ⌃Tab: o próximo (ou o anterior, com -1) terminal vivo, na ordem das abas, dando a volta.
    func cycleTerminal(_ step: Int) {
        let live = terminalList.filter { $0.exitCode == nil }
        guard live.count > 1, let cur = terminal, let i = live.firstIndex(where: { $0 === cur }) else { return }
        showTerminal(live[((i + step) % live.count + live.count) % live.count])
    }

    /// ⌘T: outro terminal do mesmo tipo e da mesma pasta do que está à vista.
    func openSibling() {
        guard let t = terminal else { return }
        openTerminal(t.kind, in: t.directory, forceNew: true)
    }

    /// ⌘J: vai ao próximo terminal que pede você (aprovação ou erro), começando depois do atual para revezar entre vários.
    @discardableResult
    func showNextNeedingYou(isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> Bool {
        let list = terminalList
        guard !list.isEmpty else { return false }
        let start = terminal.flatMap { t in list.firstIndex(where: { $0 === t }) } ?? -1
        for offset in 1...list.count {
            let t = list[(start + offset) % list.count]
            if let st = claudeState(of: t, isInside: isInside), st == .waiting || st == .error {
                showTerminal(t); return true
            }
        }
        return false
    }

    /// O que dizer de uma pasta na lista de projetos: nada, quantos terminais vivos há, ou como o último saiu.
    enum TerminalBadge: Equatable { case none, open(Int), running(Int), exited(Int32?), claude(ClaudeTerminalState) }
    func badge(in path: String) -> TerminalBadge {
        let here = terminalList.filter { $0.directory == path }
        let live = here.filter { $0.exitCode == nil }.count
        // Com um Claude rodando em algum terminal desta pasta, o selo mostra o estado dele (a estrela), o mais urgente se houver vários.
        if let st = ClaudeTerminalState.mostUrgent(here.compactMap { claudeState(of: $0) }) { return .claude(st) }
        let busy = here.filter { $0.isBusy }.count
        if busy > 0 { return .running(busy) }
        if live > 0 { return .open(live) }
        if let last = here.last { return .exited(last.exitCode) }
        return .none
    }
    var liveTerminalCount: Int { terminals.values.filter { $0.exitCode == nil && !$0.isPersistent }.count }          // os persistentes continuam rodando no ptyd: sair não os encerra

    /// Escolhe uma aba do notch (o mesmo que clicar nela).
    func selectTab(_ target: TabTarget, music: MusicStore) {
        switch target {
        case .notes: choice = .notes
        case .projects: choice = .projects
        case .ci: choice = .ci
        case .terminals: choice = .terminals
        case .view(let mode): choice = .views; if !music.usesStripOnly() { music.viewMode = mode }          // no notch novo a música não tem aba: o modo guardado fica como está
        }
    }

    /// ⌥Tab: a próxima (ou anterior) aba do notch entre `targets`, dando a volta. O app não tem abas: o notch e ele não mexem um no outro.
    func cycleTab(_ step: Int, among targets: [TabTarget], music: MusicStore, sessionsEmpty: Bool) {
        let current: Int? = isFullscreen
            ? targets.firstIndex(of: showsProjects() ? .projects : (showsCI() ? .ci : .view(.claude)))
            : targets.firstIndex { isTabSelected($0, sessionsEmpty: sessionsEmpty, hasMusic: music.hasMusic, effectiveMode: music.effectiveMode) }
        guard let i = TabCycle.next(count: targets.count, current: current, step: step) else { return }
        selectTab(targets[i], music: music)
    }

    func hasTerminal(_ kind: TerminalSession.Kind, in path: String) -> Bool {
        terminalList.contains { $0.kind == kind && $0.directory == path && $0.exitCode == nil }
    }
    func hasTerminal(in path: String) -> Bool { hasTerminal(.shell, in: path) || hasTerminal(.claude, in: path) }

    /// Até quando a pílula espera o mouse voltar depois de o terminal sumir (ela encolhe e o mouse fica fora dela).
    var holdOpenUntil: Date?
    static let holdSeconds: TimeInterval = 5

    /// Volta à lista sem encerrar nada: o terminal continua rodando. `byUser`: foi um clique, então a pílula não recolhe logo em seguida.
    func hideTerminal(byUser: Bool = false) {
        if byUser { holdOpenUntil = Date().addingTimeInterval(Self.holdSeconds) }
        terminal = nil
    }

    /// Encerra de vez o terminal que está na tela.
    func endTerminal() { if let s = terminal { end(s) } }

    /// Encerra um terminal qualquer (da fileira de abas ou do botão direito). Se era o que estava na tela, a pílula volta à lista
    /// e espera o mouse (o ✕ pode estar no canto de uma pílula que acabou de encolher).
    func end(_ session: TerminalSession) {
        session.terminate()
        terminals = terminals.filter { $0.value !== session }
        terminalOrder = terminalOrder.filter { terminals[$0] != nil }
        if terminal === session { terminal = nil }
        saveRestorable()
        holdOpenUntil = Date().addingTimeInterval(Self.holdSeconds)
    }

    /// Tira da fileira os terminais que já saíram (os vivos não são tocados).
    func clearExited() {
        let gone = terminalList.filter { $0.exitCode != nil }
        guard !gone.isEmpty else { return }
        terminals = terminals.filter { $0.value.exitCode == nil }
        terminalOrder = terminalOrder.filter { terminals[$0] != nil }
        if let t = terminal, gone.contains(where: { $0 === t }) { terminal = nil }
        saveRestorable()
    }

    /// Encerra todos (vivos e que saíram).
    func endAll() {
        terminalList.forEach { $0.terminate() }
        terminals = [:]; terminalOrder = []; terminal = nil
        saveRestorable()
        holdOpenUntil = Date().addingTimeInterval(Self.holdSeconds)
    }

    /// As sessões de agentes (os eventos dos hooks). O app liga isto ao iniciar; é daqui que sai o estado do Claude de cada terminal.
    var sessionsProvider: () -> [AgentSession] = { [] }

    /// O estado do Claude neste terminal, ou nil se não há Claude nele (terminal normal) ou ele já saiu. Um terminal aberto como
    /// "Claude" sem sessão ainda é "iniciando"; num terminal normal, o Claude só conta se uma sessão roda dentro dele.
    func claudeState(of t: TerminalSession, now: Date = .now, isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> ClaudeTerminalState? {
        guard t.exitCode == nil else { return nil }
        let session = sessionsProvider().first { $0.pid > 1 && isInside($0.pid, t.shellPid) }
        if session == nil && t.kind != .claude { return nil }
        return ClaudeTerminalState.derive(session: session, terminalAge: now.timeIntervalSince(t.startedAt), now: now)
    }

    /// O terminal do Filchr onde roda o processo `pid` (o Claude de uma sessão), se for um dos nossos e ainda estiver vivo.
    func terminal(forProcess pid: Int32, isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> TerminalSession? {
        guard pid > 1 else { return nil }
        return terminalList.first { $0.exitCode == nil && isInside(pid, $0.shellPid) }
    }

    /// O que fazer ao clicar numa sessão de agente. Se ela roda num terminal do Filchr, o terminal já faz tudo (menus, aprovações, imagens)
    /// e a conversa seria a mesma coisa reescrita: abre o terminal. Se roda fora, a conversa é o único jeito de ler e responder pelo notch.
    enum OpenRoute: Equatable {
        case terminal(ObjectIdentifier)
        case conversation
        case leaveFullscreenThenConversation
    }

    /// Opção dos Ajustes: abrir a conversa mesmo quando a sessão roda num terminal do Filchr (por padrão abre o terminal).
    var preferConversation = false

    func routeForOpening(_ s: AgentSession?, isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> (route: OpenRoute, terminal: TerminalSession?) {
        if !preferConversation, let s, let t = terminal(forProcess: s.pid, isInside: isInside) { return (.terminal(t.id), t) }
        return (isFullscreen ? .leaveFullscreenThenConversation : .conversation, nil)
    }

    var exitedTerminalCount: Int { terminalList.filter { $0.exitCode != nil }.count }
    /// A aba Terminais do notch novo: só os terminais comuns. Os do Claude ficam em Agentes (clicar na sessão abre o terminal dela), sem aparecer duas vezes.
    var plainTerminals: [TerminalSession] { terminalList.filter { $0.kind != .claude } }
    var exitedPlainTerminalCount: Int { plainTerminals.filter { $0.exitCode != nil }.count }

    /// O terminal que está pedindo "Encerrar?" (o chip mostra ✓ e ↩). Mora aqui para o ⌘W e o ✕ do chip usarem a mesma confirmação.
    @Published var confirmingEnd: ObjectIdentifier?

    /// Fecha direto, ou pede confirmação se há algo a perder.
    func requestEnd(_ s: TerminalSession) {
        if needsConfirmationToEnd(s) { confirmingEnd = s.id } else { end(s) }
    }

    /// Precisa de confirmação para encerrar? Roda um comando agora, ou é um Claude (encerrar mata a sessão dele).
    func needsConfirmationToEnd(_ s: TerminalSession) -> Bool { s.exitCode == nil && (s.kind == .claude || s.isBusy) }

    /// A aba Notas é a que aparece? Sem escolha, só quando não há sessões nem música (uma lista de agentes vazia não serve a ninguém).
    /// É uma regra derivada, não uma mudança de estado feita depois de a tela aparecer: assim a pílula já abre no tamanho certo.
    func showsNotes(sessionsEmpty: Bool, hasMusic: Bool) -> Bool {
        switch choice {
        case .notes: return true
        case .projects, .views, .ci, .terminals: return false
        case .auto: return sessionsEmpty && !hasMusic && !newNotch()          // no notch novo não há aba Notas
        }
    }

    /// A aba lembrada deixou de existir (desligada nos Ajustes)? Volta a deixar o app escolher.
    func validateChoice(available: [TabTarget]) {
        switch choice {
        case .notes where !available.contains(.notes), .ci where !available.contains(.ci), .terminals where !available.contains(.terminals): choice = .auto
        case .projects where !available.contains(.projects) && !available.contains(.terminals): choice = .auto          // no notch novo, Projetos é o "＋ Novo" (não é aba, mas vale)
        default: break
        }
    }

    func showsProjects() -> Bool { choice == .projects }
    func showsTerminals() -> Bool { choice == .terminals }
    /// O notch novo está ligado (abas Agentes, Terminais e Repos). Injetável nos testes.
    var newNotch: () -> Bool = { Preferences.shared.settings.notchTabs }

    /// Qual aba da barra está ativa. Exatamente uma: as abas com tela própria (Notas, Projetos, Repos) tiram a vez das visões de agentes e música.
    /// (Esquecer uma delas aqui deixava a aba Música marcada junto com a nova.)
    func isTabSelected(_ target: TabTarget, sessionsEmpty: Bool, hasMusic: Bool, effectiveMode: ViewMode) -> Bool {
        let notes = showsNotes(sessionsEmpty: sessionsEmpty, hasMusic: hasMusic)
        switch target {
        case .notes: return notes
        case .projects: return showsProjects()
        case .ci: return showsCI()
        case .terminals: return showsTerminals()
        case .view(let mode): return !notes && !showsProjects() && !showsCI() && !showsTerminals() && effectiveMode == mode
        }
    }
    func showsCI() -> Bool { choice == .ci }
    /// O módulo de PRs e CI (a aba lê dele). Nil nos testes e nas capturas.
    var ci: CIStore?
    var calendar: CalendarStore?
    /// O calendário aberto no notch (o ícone do cabeçalho, a faixa da reunião ou o rodapé): ocupa o notch sozinho até você fechar.
    @Published var calendarOpen = false { didSet { if !calendarOpen { calendarMonth = false; calendar?.closeMonth() } } }
    /// O mês aberto no lugar da semana (desenho A de 2026-11-18), o mês mostrado (dia 1) e o dia escolhido nele.
    @Published var calendarMonth = false
    @Published var calendarMonthAnchor = Date()
    @Published var calendarPicked = Date()

    /// Troca a semana pelo mês do dia escolhido (e lê o mês).
    func showCalendarMonth(now: Date = Date()) {
        let day = Calendar.current.date(byAdding: .day, value: calendarDay, to: Calendar.current.startOfDay(for: now)) ?? now
        calendarPicked = day
        calendarMonthAnchor = CalendarDay.monthStart(day)
        calendar?.loadMonth(containing: calendarMonthAnchor)
        calendarMonth = true
    }

    /// Volta para a semana; se o dia escolhido está nos 7 dias, ele continua escolhido.
    func showCalendarWeek(now: Date = Date()) {
        let cal = Calendar.current
        let n = cal.dateComponents([.day], from: cal.startOfDay(for: now), to: cal.startOfDay(for: calendarPicked)).day ?? 0
        calendarDay = (0..<7).contains(n) ? n : 0
        calendarMonth = false
        calendar?.closeMonth()
    }

    /// Anda `n` meses (‹ ›). Chegando no mês de hoje, o dia escolhido é hoje; nos outros, o dia 1.
    func moveCalendarMonth(by n: Int, now: Date = Date()) {
        calendarMonthAnchor = CalendarDay.addMonths(calendarMonthAnchor, n)
        let cal = Calendar.current
        calendarPicked = cal.isDate(calendarMonthAnchor, equalTo: now, toGranularity: .month) ? cal.startOfDay(for: now) : calendarMonthAnchor
        calendar?.loadMonth(containing: calendarMonthAnchor)
    }
    /// O dia escolhido na semana (0 = hoje).
    @Published var calendarDay = 0

    /// Abre (num dia) ou fecha o calendário do notch.
    func toggleCalendar(day: Int = 0) {
        if calendarOpen { calendarOpen = false } else { calendarDay = day; calendarOpen = true }
    }
    var ciAlerts: CIAlertSource?
    /// O histórico de conversas antigas (lido de ~/.claude/projects) e se o bloco "Recentes" da lista de Agentes está aberto (rolável).
    var history: HistoryStore? { didSet { historySink = history?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() } } }          // a pílula relê o total quando o índice muda
    private var historySink: AnyCancellable?
    @Published var historyExpanded = false
    /// A gaveta do histórico na tela cheia (🕘 no topo ou ⌘H): fechada por padrão, e fecha ao escolher uma conversa ou sair da tela cheia.
    @Published var historyDrawerOpen = false
    func toggleHistoryDrawer() { historyDrawerOpen.toggle(); if historyDrawerOpen { history?.refresh() } }
    func closeHistoryDrawer() { historyDrawerOpen = false }
    /// Abre uma conversa antiga no detalhe da tela cheia (aba Agentes) e fecha a gaveta.
    /// Escolher uma conversa antiga retoma direto num terminal; só cai na leitura se a pasta dela não existe mais.
    func openHistoryInFullscreen(_ id: String) {
        historyDrawerOpen = false
        if let c = history?.recent(excluding: []).first(where: { $0.id == id }), resume(c) { return }
        choice = .views; fullscreenSelection = .history(id)
    }

    /// As conversas antigas sem as que ainda estão vivas (essas já aparecem na lista de sessões).
    func recentConversations(live: [AgentSession]) -> [ConversationSummary] { history?.recent(excluding: Set(live.map(\.id))) ?? [] }
    /// A faixa de notícias da pílula fechada. Nil nos testes e nas capturas.
    var ticker: CITicker?


    /// Atalho para os testes: escolher Notas (ou uma visão) explicitamente.
    var notesSelected: Bool {
        get { choice == .notes }
        set { choice = newValue ? .notes : .views }
    }

    /// Para previews e testes de captura, que não montam a casca inteira: notas vazias, numa pasta temporária.
    static let placeholder = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("filchr-placeholder-notes")))
}
