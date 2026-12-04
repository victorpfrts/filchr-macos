import AppKit
import Combine

// Subcomandos de linha de comando rodam sem UI: hook, statusline, install, uninstall.
switch CommandLine.arguments.dropFirst().first {
case "hook": HookCommand.run()
case "statusline": StatuslineCommand.run(args: Array(CommandLine.arguments.dropFirst(2)))
case "install": Installer.run(install: true, args: Array(CommandLine.arguments.dropFirst(2)))
case "uninstall": Installer.run(install: false, args: Array(CommandLine.arguments.dropFirst(2)))
case "ptyd": PtyDaemon.runForever()                           // dono dos terminais persistentes (sobe solto do app)
case "channel": ChannelServer.run()                         // servidor MCP que o Claude Code inicia por sessão
case "claude": Launcher.run(args: Array(CommandLine.arguments.dropFirst(2)))    // claude com o canal ligado
case "attach": PtyAttachCommand.runAttach(args: Array(CommandLine.arguments.dropFirst(2)))          // entra numa conversa que vive no ptyd
case "channel-send":                                        // desenvolvimento: `channel-send <pid> <texto>`
    let a = CommandLine.arguments
    if a.count >= 4, let pid = Int32(a[2]) { ChannelSender.append(a[3...].joined(separator: " "), id: UUID().uuidString, pid: pid) }
    exit(0)
case "spike-calendar": CalendarSpike.run()                  // spike da Fase 0: permissão de calendário em um .app local
case "selftest": MainActor.assumeIsolated { SelfTest.run() }       // teste de fumaça do app empacotado (ver scripts/smoke-app.sh)
case "cicheck": MainActor.assumeIsolated { CICheck.run() }        // desenvolvimento: consulta o Azure DevOps de verdade e imprime só contagens
case "music": MusicCommand.run(args: Array(CommandLine.arguments.dropFirst(2)))   // desenvolvimento: `music [status|playpause|next|prev|volume N]`
default: break
}

/// Uma cópia só: duas pílulas sobrepostas atrapalham o mouse e duplicam os avisos.
func ensureSingleInstance() {
    let lock = HookCommand.dir.appendingPathComponent("instance.pid")
    try? FileManager.default.createDirectory(at: HookCommand.dir, withIntermediateDirectories: true)
    if let s = try? String(contentsOf: lock, encoding: .utf8), let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)),
       pid != getpid(), InstanceLock.isFilchrAlive(pid) {
        FileHandle.standardError.write(Data("Filchr já está rodando (pid \(pid)). Encerre com: kill \(pid)\n".utf8))
        exit(1)
    }
    try? "\(getpid())".write(to: lock, atomically: true, encoding: .utf8)
}
ensureSingleInstance()

final class AppDelegate: NSObject, NSApplicationDelegate {
    var shellState: ShellState?
    @MainActor @objc func openSettings() {
        if let store { SettingsWindowController.shared.show(prefs: .shared, store: store) }
    }

    var controller: NotchPanelController?
    var store: SessionStore?
    var statusItem: NSStatusItem?
    var toolInbox: ToolRequestInbox?
    var notes: NoteStore?
    private var sweepTimer: Timer?
    var modules: ModuleRegistry?
    private var bag = Set<AnyCancellable>()
    private var approvalHotkeys: ApprovalHotkeys?
    var health: HealthMonitor?
    private var signalSources: [DispatchSourceSignal] = []

    @MainActor func applicationDidFinishLaunching(_ n: Notification) {
        let log = AppLog.shared
        let marker = RunMarker(url: AppLog.defaultDirectory.appendingPathComponent("running"))
        if let prev = marker.begin() { log.error("a execução anterior (pid \(prev.pid), aberta em \(ISO8601DateFormatter().string(from: prev.startedAt))) terminou de forma inesperada") }
        log.info("Filchr abriu (versão \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"))")
        for sig in [SIGTERM, SIGHUP, SIGINT] { signal(sig, SIG_IGN); let src = DispatchSource.makeSignalSource(signal: sig, queue: .main); src.setEventHandler { marker.end(); InstanceLock.release(); log.info("encerrado pelo sistema (sinal \(sig))"); exit(0) }; src.resume(); signalSources.append(src) }
        let health = HealthMonitor(log: log); health.start(); self.health = health
        LoginItemSetup(service: SystemLoginItem(), defaults: .standard, log: log).enableOnFirstRun()
        Legacy.migrateLooseBinaryDefaults()               // .app: completa com o que o binário solto gravou
        Legacy.migrateDefaults()                         // preferências do nome antigo (AgentNotch), uma vez
        // --mock mostra dados simulados (para ver a UI); o padrão lê ~/.filchr/events.jsonl.
        let provider: SessionProvider = CommandLine.arguments.contains("--mock") ? MockProvider() : FileEventProvider()
        BackgroundCursor.enable()                        // o cursor da pílula (mãozinha) vale mesmo com o terminal em primeiro plano
        ClipboardImage.cleanOld()                        // prints colados há mais de 7 dias
        let store = SessionStore(provider: provider, defaults: .standard)
        // FILCHR_IDLE_SECONDS: só para teste, troca o prazo dos Ajustes (ex.: 30).
        let idleOverride = Legacy.env("IDLE_SECONDS").flatMap(Double.init)
        store.idleHideAfter = { idleOverride ?? { let m = Preferences.shared.settings.idleHideMinutes; return m > 0 ? Double(m) * 60 : nil }() }
        self.store = store
        // Música (Spotify): liga e desliga pelos Ajustes. FILCHR_MUSIC=1 força ligada (desenvolvimento).
        let music = MusicStore(provider: SpotifyProvider(), io: DispatchQueue(label: "filchr.music.io", qos: .userInitiated))   // AppleScript fora da thread principal
        let forced = Legacy.env("MUSIC") == "1"
        // .receive(on:) é importante: @Published avisa ANTES de gravar o valor. Rodar o AppleScript ali travava a thread
        // enquanto o valor ainda era o antigo, e a janela de Ajustes se redesenhava com o interruptor "desligado".
        Preferences.shared.$settings.map(\.musicEnabled).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { on in if on || forced { music.start() } else { music.stop() } }
            .store(in: &bag)
        Preferences.shared.$settings.map(\.musicLyricsEnabled).removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { music.lyricsEnabled = $0 }
            .store(in: &bag)
        // O modo "só Spotify" mantém a pílula de pé mesmo sem sessões do Claude.
        Publishers.CombineLatest(music.$nowPlaying, music.$viewMode)
            .map { MusicStore.wantsPill(hasMusic: $0 != nil, mode: $1) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { store.musicPill = $0 }
            .store(in: &bag)
        // Notas: o app é o único que escreve. O Claude pede pelas ferramentas do MCP (fila em arquivo); o prazo é aplicado ao abrir e a cada 10 min.
        let notes = NoteStore(policy: NotesPolicy(Preferences.shared.settings))
        self.notes = notes
        notes.sweep()
        sweepTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in
            MainActor.assumeIsolated { notes.policy = NotesPolicy(Preferences.shared.settings); notes.sweep() }
        }
        Preferences.shared.$settings.map { NotesPolicy($0) }.removeDuplicates()       // mudar o prazo nos Ajustes vale para as notas novas
            .sink { notes.policy = $0 }.store(in: &bag)
        toolInbox = ToolRequestInbox(handlers: NoteTools.handlers(store: notes))
        toolInbox?.start()
        store.ruleStore = ApprovalRuleStore(); store.audit = ApprovalAudit()
        let hotkeys = ApprovalHotkeys(store: store)
        hotkeys.start(enabled: Preferences.shared.$settings.map(\.approvalHotkeys).eraseToAnyPublisher())
        approvalHotkeys = hotkeys
        // Registro de módulos: a casca (abas, ligar e desligar, alerta da asa) consulta daqui, e não cada módulo.
        let ciAlerts = CIAlertSource()
        let calendar = CalendarStore()
        let modules = ModuleRegistry.standard(store: store, music: music, notes: true, projects: true, ci: true, ciSource: ciAlerts, calendarSource: CalendarAlertSource(calendar: calendar))
        self.modules = modules
        SettingsWindowController.shared.modules = modules
        Preferences.shared.$settings.map { $0.notesEnabled || $0.projectsEnabled || $0.ciEnabled }.removeDuplicates()    // há módulo com tela própria: a pílula abre com o mouse no notch
            .receive(on: DispatchQueue.main)
            .sink { store.hasTabModules = $0 }
            .store(in: &bag)
        // Projetos: só as pastas que o usuário adicionou (nada é descoberto sozinho) e o terminal onde abrir. Sem AppleScript: o terminal recebe um arquivo .command.
        let catalog = ProjectCatalog(list: { Preferences.shared.settings.projectsList }, setList: { Preferences.shared.settings.projectsList = $0 },
                                     groups: { Preferences.shared.settings.projectsGroups }, setGroups: { Preferences.shared.settings.projectsGroups = $0 })
        if !UserDefaults.standard.bool(forKey: "filchr.projects.groupsInferred") {      // uma vez: pastas antigas com repos dentro viram grupos
            catalog.inferGroups { UserDefaults.standard.set(true, forKey: "filchr.projects.groupsInferred") }
        }
        let launcher = CommandFileLauncher(terminal: { Preferences.shared.settings.projectsTerminal })
        if music.viewMode == .mesclado { music.viewMode = .claude }      // "Agora" deixou de ser um modo da música: é a aba própria
        let shell = ShellState(notes: notes)
        shellState = shell
        shell.sessionsProvider = { [weak store] in store?.sessions ?? [] }
        store.$sessions.dropFirst().sink { [weak shell] _ in shell?.saveRestorable() }.store(in: &bag)      // o terminal guarda qual conversa roda nele, para voltar com ela
        MessageRouter.embeddedLookup = { s in shell.terminal(forProcess: s.pid) }      // sessões que rodam num terminal do Filchr recebem texto direto
        shell.projects = catalog
        let history = HistoryStore(); shell.history = history
        history.refresh(force: true)
        history.objectWillChange.sink { [weak shell] _ in shell?.objectWillChange.send() }.store(in: &bag)      // o bloco "Recentes" muda a altura da lista
        store.$isExpanded.removeDuplicates().filter { !$0 }.sink { [weak shell] _ in shell?.historyExpanded = false }.store(in: &bag)      // sempre volta recolhido
        store.$isExpanded.removeDuplicates().filter { $0 }.sink { _ in history.refresh() }.store(in: &bag)
        // O retrato do projeto no início de cada sessão (para "o que o Claude mudou nesta sessão"): uma sessão nova é fotografada na hora em que aparece.
        shell.sessionChanges.pruneDisk()          // apaga as pastas de retratos de sessões esquecidas e respeita o limite de disco
        store.$sessions.sink { [weak shell] in shell?.sessionTitles.refresh($0) }.store(in: &bag)      // o nome de cada conversa (título do Claude, primeira mensagem) na pílula e no app
        store.$sessions.sink { [weak shell] in shell?.sessionChanges.observe($0) }.store(in: &bag)      // abriu a pílula: relê o que mudou (no máximo a cada 20 s)
        PtyBackgroundStore.shared.onShow = { [weak shell] in _ = shell?.showBackground($0) }          // "Mostrar" na lista de terminais em segundo plano
        HandoffFlow.configure(shell: shell, store: store)          // "Continuar no Filchr" para conversas que rodam fora
        // Com a persistência ligada, olha o ptyd de tempos em tempos: é daí que o card de uma conversa aberta em outro terminal ganha "Continuar no Filchr".
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Task { @MainActor in if Preferences.shared.settings.persistentTerminals { await PtyBackgroundStore.shared.refresh() } } }
        TerminalSession.adoptOrphans = true; let restored = shell.restoreTerminals(); TerminalSession.adoptOrphans = false; if restored > 0 { log.info("reabri \(restored) terminal(is) da execução anterior") }
        let azTokens = AzCliTokenProvider()
        let boardLoader = BoardLoader()
        let ci = CIStore(fetch: { full in
            guard let org = await CIConfig.azureOrganization() else { throw CIError.notConfigured }
            let boardSettings = BoardSettings(Preferences.shared.settings)
            do { return try await AzureDevOpsClient(org: org, tokens: azTokens).snapshot(board: boardLoader, boardSettings: boardSettings, forceBoard: full) }
            catch let e as CIError { if case .signedOut = e { await azTokens.forget() }; throw e }       // token recusado: pede outro na próxima
        })
        ci.isEnabled = { Preferences.shared.settings.ciEnabled }
        ci.onSnapshot = { snap in ciAlerts.ingest(snap) }      // os avisos nascem de cada leitura nova
        let ticker = CITicker()
        ticker.isEnabled = { Preferences.shared.settings.ciTickerEnabled }
        shell.ticker = ticker
        ticker.objectWillChange.sink { [weak shell] _ in shell?.objectWillChange.send() }.store(in: &bag)        // a faixa muda o tamanho da pílula: ela precisa redesenhar
        ciAlerts.onRaise = { [weak store, weak ciAlerts] alert in
            switch alert.kind.notchSurface {          // pendência: cartão com ações; notícia: a faixa, uma frase por vez; PR pronto e comentário: só no app (ADR 2026-11-16)
            case .card: if let card = ciAlerts?.alerts.first(where: { $0.id == alert.id }) { store?.showCICard(card) }
            case .ticker: ticker.enqueue(TickerItem.from(alert))
            case .appOnly: break
            }
            if Preferences.shared.settings.ciAlertSound, let kind = alert.soundKind { store?.onAlert?(kind) }
        }
        shell.ci = ci; shell.ciAlerts = ciAlerts
        ciAlerts.objectWillChange.receive(on: DispatchQueue.main).sink { [weak shell] _ in shell?.objectWillChange.send() }.store(in: &bag)          // "visto" e aviso novo redesenham a marca nas linhas do painel Azure
        // Calendário (fatia 1): liga e desliga pelos Ajustes (a permissão só é pedida ao ligar); cada mudança redesenha a pílula (faixa, rodapé, asa).
        shell.calendar = calendar
        calendar.objectWillChange.receive(on: DispatchQueue.main).sink { [weak shell, weak store] _ in shell?.objectWillChange.send(); store?.objectWillChange.send() }.store(in: &bag)
        Preferences.shared.$settings.map(\.calendarEnabled).removeDuplicates().receive(on: DispatchQueue.main).sink { calendar.setEnabled($0) }.store(in: &bag)
        ci.startPolling()                                              // a cada 3 min com a aba fechada (para os avisos), a cada minuto com ela à vista
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in      // acordou do sleep: lê o CI já, sem esperar o próximo ciclo
            log.info("acordou do repouso")
            Task { @MainActor in await ci.refresh(force: false) }
        }
        Preferences.shared.$settings.map { CIAlertSettings($0) }.removeDuplicates().dropFirst()
            .receive(on: DispatchQueue.main).sink { _ in ciAlerts.reapply() }.store(in: &bag)      // ligar/desligar um tipo vale na hora
        ciAlerts.$visibleAlerts.receive(on: DispatchQueue.main)
            .sink { [weak store] list in if let c = store?.ciCard, !list.contains(where: { $0.id == c.id }) { store?.hideCICard() } }     // o aviso foi dispensado ou resolvido: o cartão some
            .store(in: &bag)
        ciAlerts.$visibleAlerts.map { Set($0.map(\.id)) }.scan((Set<String>(), Set<String>())) { ($0.1, $1) }.receive(on: DispatchQueue.main)
            .sink { prev, now in prev.subtracting(now).forEach { ticker.forget($0) } }.store(in: &bag)          // a causa sumiu: se voltar, a notícia passa de novo
        Publishers.CombineLatest(ciAlerts.$visibleAlerts, Preferences.shared.$settings.map(\.ciEnabled).removeDuplicates())
            .map { !$0.isEmpty && $1 }.removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak store] in store?.externalAlertPill = $0 }.store(in: &bag)                // há aviso de CI: a pílula existe mesmo sem sessões
        shell.opener = ProjectOpener(launcher: launcher, channelBinary: {
            Preferences.shared.settings.projectsClaudeChannel ? (Bundle.main.executablePath ?? CommandLine.arguments[0]) : nil
        })
        store.$isExpanded.removeDuplicates().filter { !$0 }.sink { _ in
            if !Preferences.shared.settings.rememberLastView { shell.hideTerminal() }      // recolheu: com a memória ligada o terminal à vista continua à vista na próxima abertura
            shell.projectsUI.reset(); shell.notesUI.mode = .list
        }.store(in: &bag)
        store.$isExpanded.removeDuplicates().filter { $0 }.sink { [weak store] _ in      // abriu: reabre a conversa em que você estava (o terminal já continua à vista)
            guard let store else { return }
            let action = LastViewRestore.decide(remember: Preferences.shared.settings.rememberLastView, terminalOnScreen: shell.terminal != nil, conversationOpen: store.openedID != nil,
                                                lastOpenedID: store.lastOpenedID, sessionIDs: store.sessions.map(\.id), hasPendingApproval: !store.pending.isEmpty)
            if case .openConversation(let id) = action { DispatchQueue.main.async { store.open(id) } }
        }.store(in: &bag)
        store.$isExpanded.removeDuplicates().filter { $0 }.sink { [weak modules] _ in      // abriu: a aba lembrada ainda existe? (pode ter sido desligada nos Ajustes)
            shell.validateChoice(available: NotchTabs.items(modules: modules, music: music).map(\.target))
        }.store(in: &bag)
        controller = NotchPanelController(store: store, music: music, modules: modules, shell: shell)

        if let dir = ProcessInfo.processInfo.environment["FILCHR_SPIKE_TERMINAL"] {     // teste do terminal embutido (descartável)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { TerminalSpikeWindow.shared.show(directory: dir, claude: ProcessInfo.processInfo.environment["FILCHR_SPIKE_CLAUDE"] == "1") }
            }
        }
        if Legacy.env("OPEN_SETTINGS") != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated { SettingsWindowController.shared.show(prefs: .shared, store: store) }
            }
        }
        // Ajudas de desenvolvimento: abrir os ajustes (com prévia) ao iniciar.
        if let t = Legacy.env("PREVIEW") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                MainActor.assumeIsolated {
                    SettingsWindowController.shared.show(prefs: .shared, store: store)
                    store.startPreview(PreviewTarget(rawValue: t) ?? .list)
                }
            }
        }
        // Ajuda de desenvolvimento: FILCHR_OPEN_FIRST=1 abre a conversa da 1ª sessão que aparecer.
        if Legacy.env("OPEN_FIRST") != nil {
            Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { t in
                MainActor.assumeIsolated {
                    let want = Legacy.env("OPEN_FIRST").flatMap { Int32($0) }   // "1" = a primeira; outro número = o pid
                    let pick = want.map { w in store.sessions.first { $0.pid == w } } ?? store.sessions.first
                    if let s = pick {
                        store.open(s.id); t.invalidate()
                        if let n = Legacy.env("DEMO_IMAGES").flatMap({ Int($0) }) {
                            DemoData.samplePastedImages(n).forEach { store.attachImage($0) }
                        }
                    }
                }
            }
        }

        // App accessory não tem Dock/menu; um item na menu bar permite sair (ele pode ser escondido nos Ajustes).
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let icon = BrandIcons.menuBar { statusItem?.button?.image = icon } else { statusItem?.button?.title = "◖◗" }
        if let icon = BrandIcons.app { NSApp.applicationIconImage = icon }
        let menu = NSMenu()
        let settings = NSMenuItem(title: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Sair do Filchr", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem?.menu = menu
        Preferences.shared.$settings.map(\.showMenuBarIcon).removeDuplicates().receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.statusItem?.isVisible = $0 }.store(in: &bag)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

extension AppDelegate {
    /// Com terminais abertos, pergunta antes de sair: eles morrem junto com o app.
    @MainActor func applicationWillTerminate(_ n: Notification) { shellState?.freezeRestorable(); RunMarker(url: AppLog.defaultDirectory.appendingPathComponent("running")).end(); InstanceLock.release(); AppLog.shared.info("Filchr fechou") }

    @MainActor func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        QuitFlow.reply(shell: shellState, sessions: store?.sessions ?? [], preference: Preferences.shared.settings.quitWithTerminals)          // sai direto, avisa do terminal local ou pergunta "manter ou encerrar"
    }
}
