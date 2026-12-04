import Foundation

/// Ajustes do usuário. Só o que muda de gosto para gosto (ou de Mac para Mac): tamanhos e dois comportamentos.
/// Cores, limiares e espaçamento interno ficam fixos de propósito: menos opções, padrão melhor.
struct LayoutSettings: Codable, Equatable {
    var listWidth: Double = 460            // largura da lista de sessões
    var conversationWidth: Double = 560    // largura da conversa
    var conversationSameAsList = false     // a conversa usa a mesma largura da lista (ignora `conversationWidth`)
    var conversationHeight: Double = 238   // altura da área de leitura da conversa
    var maxRows: Int = 5                   // linhas visíveis na lista (o resto vira "+N mais")
    var wing: Double = 56                  // largura de cada asa ao lado do notch (estados estendido e mini)
    var closedExtraHeight: Double = 0      // quanto a pílula fechada (estendida e mini) desce abaixo do notch físico
    var soundOn = true
    var approvalHotkeys = true             // ⌥⌘Y aprova e ⌥⌘N nega o pedido da vez, de qualquer app (só enquanto há pedido aberto)
    var activityGlow = true                // luz correndo na borda de baixo da pílula fechada enquanto o Claude trabalha
    var collapseDelayMs: Double = 120      // espera antes de recolher ao tirar o mouse
    var idleHideMinutes = 2                // sessões concluídas e paradas saem da pílula após tantos minutos (0 = nunca)
    var musicEnabled = false               // mostra o que toca no Spotify (pede permissão de Automação na primeira vez)
    var musicBarsAlbumColor = true         // barras de som: cor do álbum (senão, tons de branco)
    var musicProgressAlbumColor = false    // barra de progresso da música
    var musicVolumeAlbumColor = false      // barra de volume
    var musicCoverBackdrop = true          // LEGADO: já foi o fundo da aba Spotify; o fundo agora é igual em todas as abas. Fica só para ler arquivos antigos.
    var musicCardBackdrop = true           // aba Mesclado: capa desfocada como fundo do cartão do player
    var notesEnabled = true                // módulo de Notas ligado (aparece como aba)
    var notesDefaultExpiryDays = 7         // notas novas expiram depois deste prazo; 0 = nunca. Fixadas nunca expiram
    var notesTrashDays = 7                 // notas expiradas ou apagadas ficam em "Apagadas recentemente" por tantos dias
    var ciEnabled = true                   // módulo de PRs e CI (Azure DevOps; GitHub depois): aba com meus PRs, revisões e pipelines
    var ciAlertBuild = true                // avisos de CI: build do meu PR ou branch falhou
    var ciAlertVotes = true                // pediram mudanças ou rejeitaram meu PR
    var ciAlertConflicts = true            // conflito de merge no meu PR
    var ciAlertReady = true                // meu PR aprovado e pronto (silencioso)
    var ciAlertComments = true             // conversa nova aberta no meu PR
    var ciAlertApprovals = true            // aprovação de ambiente esperando por mim (só leitura)
    var ciAlertItemInReview = true         // item entrou em Code Review e é meu ou tem PR esperando o meu voto
    var ciAlertNewItem = true              // novo item atribuído a mim (silencioso)
    var ciOnlyMine = false                 // Repos: mostra só o que é meu (atribuído a mim, ou que espera o meu voto); o resto das pessoas some
    var ciTickerEnabled = true             // faixa de notícias sob a pílula fechada (uma frase por vez)
    var ciAlertSound = true                // som nos avisos de CI que pedem você
    var ciRunsOkHours = 24                 // execuções OK mais velhas que isto saem da aba Pipelines (falhas e execuções em andamento ficam)
    var ciReviewState = "Code Review"      // estado do item de trabalho que significa "em revisão" (o nome é do seu processo)
    var ciResolvedStates = "Resolvido"     // estados que ficam recolhidos em "No meu nome" (resolvido, aguardando conferência)
    var ciClosedStates = "Done, Closed, Removed, Invalidado"   // estados que contam como concluídos (não entram em "No meu nome")
    var ciStageOrder = ""                  // ordem das etapas do Board, na frente da que o Azure descreve (vazio = só a do Azure; ex.: "In Progress, Em desenvolvimento")
    var ciTodosStages = "Em desenvolvimento, Code Review"   // etapas que o Board traz de todo o time na visão "Todos" (as suas vêm sempre)
    var ciStaleDays = 2                    // dias numa etapa a partir dos quais o item aparece como "parado"
    var ciCriticalDays = 7                 // dias numa etapa a partir dos quais o item aparece como "crítico"
    var ciAzureOrg = ""                    // organização do Azure DevOps; vazia = a que o `az devops configure` já usa
    var projectsEnabled = true             // módulo de Projetos ligado (aba para abrir o terminal num repositório)
    var projectsTerminal = "com.apple.Terminal"   // terminal que abre os projetos (bundle id)
    var switchTabsOnHover = true           // trocar de aba só de passar o mouse (depois de um instante em cima)
    var showConversationForTerminalSessions = false   // abrir a conversa (e não o terminal) para sessões que rodam num terminal do Filchr
    var showLimitLine = true               // a linha de progresso do limite na base da pílula fechada (âmbar a partir de 85%, laranja a partir de 95%)
    var showUsageFootnote = true           // o uso do Claude (5h e semana, com o tempo até reiniciar) em texto discreto no rodapé da pílula aberta e da tela cheia
    var showMenuBarIcon = true             // o ícone do Filchr na barra de menus (Ajustes e Sair); sem ele, os dois ficam na engrenagem da pílula e em Ajustes › Avançado
    var forceNotchless = false             // teste: desenha a pílula flutuante mesmo num Mac com notch (vale ao abrir o app)
    var quitWithTerminals: QuitPreference = .ask      // ao sair com terminais persistentes ocupados: perguntar, manter ou encerrar
    var askBeforeHandoff = false           // "Continuar no Filchr" numa sessão parada pergunta no card antes de encerrar o Claude de fora (desligado: só mostra o andamento)
    var persistentTerminals = false        // beta: o terminal comum vive no ptyd e sobrevive a fechar o app (precisa de "Reabrir os terminais" ligado para voltar)
    var restoreTerminals = true            // ao abrir o app, reabre os terminais que estavam abertos (o Claude retoma a última conversa da pasta)
    var rememberLastView = true            // ao voltar com o mouse, reabre o terminal ou a conversa em que você estava (e não só a aba)
    // Aparência: tema de cor do terminal e UMA opacidade (0.5 a 1) e UM desfoque (0 a 1) para tudo (terminal, pílula aberta e tela cheia).
    var terminalTheme = "preto"
    var editorSyntaxEnabled = true         // colore o código nos arquivos abertos (pílula e tela cheia)
    var editorTheme = SyntaxThemes.defaultID
    var editorColorOverrides: [String: String] = [:]      // cores soltas por cima do tema: "foreground", "background" e um por tipo (SyntaxKind), em #RRGGBB
    var terminalFontSize = 12.0            // ⌘+ ⌘− ⌘0 na tela cheia e na pílula; um tamanho para todos os terminais
    var surfaceOpacity = 1.0
    var surfaceBlurAmount = 0.0
    var calendarEnabled = false             // calendário (fatia 1, só leitura pelo EventKit): a permissão só é pedida ao ligar
    var launcherPinned: [String] = []       // notch em tela única: as pastas fixadas no "Abrir" (até 4, na ordem que você escolheu)
    var notchTabs = false                   // notch novo (ADR 2026-11-16): abas Agentes, Terminais e Repos com contadores, "＋ Novo" no cabeçalho e a música numa faixa fina. Beta, desligado até ser validado
    var appSidebarOpen = true               // a barra lateral do app (moldura da janela, sessões e projetos): ligada na primeira vez e depois a última escolha. Chave nova: antes ela só guardava os projetos
    var fullscreenColumnWidth: Double = 330   // largura da coluna das abas (Projetos, Agora) na tela cheia; arrasta-se na divisória
    var projectsClaudeChannel = false      // abrir o Claude com o canal do Filchr (escrever pelo notch; o Claude mostra um aviso a cada abertura)
    var projectsGroups: [String] = []      // quais das pastas acima são grupos (mostram as pastas de dentro ao clicar)
    var projectsList: [String] = []        // as pastas que o usuário adicionou à aba Projetos (com .git ou não), na ordem dele
    var musicLyricsEnabled = false         // mostra a letra (busca no LRCLIB, enviando título, artista e duração da faixa)
    var musicWindowBackdrop = false        // janela do app: a capa desfocada da faixa que toca como fundo (some quando pausa ou sem música)
    var musicWindowBackdropSharpness = 0.1   // nitidez da capa de fundo: 0 = bem desfocada, 1 = a capa nítida
    var musicWindowBackdropDim = 0.72      // o quanto a capa é escurecida por cima (mais escuro = texto mais legível)

    /// Largura efetiva da conversa. Igual à da lista quando o interruptor está ligado, mas nunca abaixo do mínimo
    /// da conversa: com menos que isso o cabeçalho e o texto não cabem.
    var effectiveConversationWidth: Double {
        conversationSameAsList ? max(listWidth, Self.conversationWidthRange.lowerBound) : conversationWidth
    }

    /// Limites: abaixo/acima disto o layout quebra (texto ilegível, ícones sobrepostos).
    static let listWidthRange = 380.0...640.0
    static let conversationWidthRange = 460.0...1000.0     // 1000 pt cabe em qualquer tela com notch (a menor tem 1470 pt de largura)
    static let conversationHeightRange = 140.0...700.0     // 700 + cabeçalho e rodapé (~170 pt) ainda cabe nos 956 pt de altura úteis
    static let maxRowsRange = 1...8
    static let fullscreenColumnRange = 240.0...640.0
    static let wingRange = 40.0...80.0
    static let closedExtraHeightRange = 0.0...20.0
    static let collapseDelayRange = 0.0...600.0
    static let idleHideChoices = [0, 2, 5, 10]     // minutos; 0 = nunca
    static let notesExpiryChoices = [0, 1, 7, 30]  // dias; 0 = nunca
    static let notesTrashChoices = [1, 7, 30]      // dias

    /// Maior valor permitido de cada tamanho: define o tamanho fixo da janela transparente.
    static let maximum = LayoutSettings(listWidth: listWidthRange.upperBound, conversationWidth: conversationWidthRange.upperBound,
                                        conversationHeight: conversationHeightRange.upperBound, maxRows: maxRowsRange.upperBound,
                                        wing: wingRange.upperBound, closedExtraHeight: closedExtraHeightRange.upperBound)

    func clamped() -> LayoutSettings {
        var s = self
        s.listWidth = min(max(listWidth, Self.listWidthRange.lowerBound), Self.listWidthRange.upperBound)
        s.conversationWidth = min(max(conversationWidth, Self.conversationWidthRange.lowerBound), Self.conversationWidthRange.upperBound)
        s.conversationHeight = min(max(conversationHeight, Self.conversationHeightRange.lowerBound), Self.conversationHeightRange.upperBound)
        s.maxRows = min(max(maxRows, Self.maxRowsRange.lowerBound), Self.maxRowsRange.upperBound)
        s.fullscreenColumnWidth = min(max(fullscreenColumnWidth, Self.fullscreenColumnRange.lowerBound), Self.fullscreenColumnRange.upperBound)
        s.surfaceOpacity = Appearance.clampOpacity(surfaceOpacity); s.surfaceBlurAmount = Appearance.clampBlur(surfaceBlurAmount)
        s.terminalFontSize = TerminalAppearance.clampFontSize(terminalFontSize)
        s.ciRunsOkHours = min(max(ciRunsOkHours, 1), 24 * 30)
        s.ciStaleDays = min(max(ciStaleDays, 1), 365); s.ciCriticalDays = min(max(ciCriticalDays, s.ciStaleDays), 365)
        if !TerminalTheme.all.contains(where: { $0.id == terminalTheme }) { s.terminalTheme = TerminalTheme.preto.id }
        if !SyntaxThemes.all.contains(where: { $0.id == editorTheme }) { s.editorTheme = SyntaxThemes.defaultID }
        s.editorColorOverrides = SyntaxThemes.cleaned(editorColorOverrides)
        s.wing = min(max(wing, Self.wingRange.lowerBound), Self.wingRange.upperBound)
        s.closedExtraHeight = min(max(closedExtraHeight, Self.closedExtraHeightRange.lowerBound), Self.closedExtraHeightRange.upperBound)
        s.collapseDelayMs = min(max(collapseDelayMs, Self.collapseDelayRange.lowerBound), Self.collapseDelayRange.upperBound)
        if !Self.idleHideChoices.contains(idleHideMinutes) { s.idleHideMinutes = LayoutSettings().idleHideMinutes }
        if !Self.notesExpiryChoices.contains(notesDefaultExpiryDays) { s.notesDefaultExpiryDays = LayoutSettings().notesDefaultExpiryDays }
        if !Self.notesTrashChoices.contains(notesTrashDays) { s.notesTrashDays = LayoutSettings().notesTrashDays }
        return s
    }
}

enum SettingsGroup { case closed, list, conversation, behavior, music, notes, projects }

/// Leitura tolerante: um arquivo salvo por versão anterior (sem os campos novos) mantém o que tem e usa o padrão no resto,
/// em vez de o decode inteiro falhar e o usuário perder os ajustes.
extension LayoutSettings {
    private enum Keys: String, CodingKey {
        case listWidth, conversationWidth, conversationSameAsList, conversationHeight, maxRows, wing, closedExtraHeight, soundOn, activityGlow, approvalHotkeys, collapseDelayMs, idleHideMinutes
        case notesEnabled, notesDefaultExpiryDays, notesTrashDays, ciEnabled, ciAzureOrg, ciRunsOkHours, ciReviewState, ciClosedStates, ciResolvedStates, ciStageOrder, ciTodosStages, ciStaleDays, ciCriticalDays, ciAlertBuild, ciAlertVotes, ciAlertConflicts, ciAlertReady, ciAlertComments, ciAlertApprovals, ciAlertItemInReview, ciAlertNewItem, ciTickerEnabled, ciOnlyMine, ciAlertSound, projectsEnabled, projectsList, projectsGroups, projectsClaudeChannel, projectsTerminal, fullscreenColumnWidth, appSidebarOpen, notchTabs, launcherPinned, calendarEnabled
        case editorSyntaxEnabled, editorTheme, editorColorOverrides
        case terminalTheme, terminalFontSize, restoreTerminals, persistentTerminals, quitWithTerminals, askBeforeHandoff, forceNotchless, showMenuBarIcon, showLimitLine, showUsageFootnote, surfaceOpacity, surfaceBlurAmount, rememberLastView, switchTabsOnHover, showConversationForTerminalSessions
        case projectsPinned      // nome antigo de projectsList (só leitura)
        case musicEnabled, musicBarsAlbumColor, musicProgressAlbumColor, musicVolumeAlbumColor, musicLyricsEnabled, musicCoverBackdrop, musicCardBackdrop, musicWindowBackdrop, musicWindowBackdropDim, musicWindowBackdropSharpness
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: Keys.self)
        listWidth = try c.decodeIfPresent(Double.self, forKey: .listWidth) ?? listWidth
        conversationWidth = try c.decodeIfPresent(Double.self, forKey: .conversationWidth) ?? conversationWidth
        conversationSameAsList = try c.decodeIfPresent(Bool.self, forKey: .conversationSameAsList) ?? conversationSameAsList
        conversationHeight = try c.decodeIfPresent(Double.self, forKey: .conversationHeight) ?? conversationHeight
        maxRows = try c.decodeIfPresent(Int.self, forKey: .maxRows) ?? maxRows
        wing = try c.decodeIfPresent(Double.self, forKey: .wing) ?? wing
        closedExtraHeight = try c.decodeIfPresent(Double.self, forKey: .closedExtraHeight) ?? closedExtraHeight
        soundOn = try c.decodeIfPresent(Bool.self, forKey: .soundOn) ?? soundOn
        activityGlow = try c.decodeIfPresent(Bool.self, forKey: .activityGlow) ?? activityGlow
        approvalHotkeys = try c.decodeIfPresent(Bool.self, forKey: .approvalHotkeys) ?? approvalHotkeys
        idleHideMinutes = try c.decodeIfPresent(Int.self, forKey: .idleHideMinutes) ?? idleHideMinutes
        collapseDelayMs = try c.decodeIfPresent(Double.self, forKey: .collapseDelayMs) ?? collapseDelayMs
        notesEnabled = try c.decodeIfPresent(Bool.self, forKey: .notesEnabled) ?? notesEnabled
        notesDefaultExpiryDays = try c.decodeIfPresent(Int.self, forKey: .notesDefaultExpiryDays) ?? notesDefaultExpiryDays
        notesTrashDays = try c.decodeIfPresent(Int.self, forKey: .notesTrashDays) ?? notesTrashDays
        projectsEnabled = try c.decodeIfPresent(Bool.self, forKey: .projectsEnabled) ?? projectsEnabled
        ciEnabled = try c.decodeIfPresent(Bool.self, forKey: .ciEnabled) ?? ciEnabled
        ciAzureOrg = try c.decodeIfPresent(String.self, forKey: .ciAzureOrg) ?? ciAzureOrg
        ciReviewState = try c.decodeIfPresent(String.self, forKey: .ciReviewState) ?? ciReviewState
        ciRunsOkHours = try c.decodeIfPresent(Int.self, forKey: .ciRunsOkHours) ?? ciRunsOkHours
        ciClosedStates = try c.decodeIfPresent(String.self, forKey: .ciClosedStates) ?? ciClosedStates
        ciResolvedStates = try c.decodeIfPresent(String.self, forKey: .ciResolvedStates) ?? ciResolvedStates
        ciStageOrder = try c.decodeIfPresent(String.self, forKey: .ciStageOrder) ?? ciStageOrder
        ciTodosStages = try c.decodeIfPresent(String.self, forKey: .ciTodosStages) ?? ciTodosStages
        ciStaleDays = try c.decodeIfPresent(Int.self, forKey: .ciStaleDays) ?? ciStaleDays
        ciCriticalDays = try c.decodeIfPresent(Int.self, forKey: .ciCriticalDays) ?? ciCriticalDays
        ciAlertBuild = try c.decodeIfPresent(Bool.self, forKey: .ciAlertBuild) ?? ciAlertBuild
        ciAlertVotes = try c.decodeIfPresent(Bool.self, forKey: .ciAlertVotes) ?? ciAlertVotes
        ciAlertConflicts = try c.decodeIfPresent(Bool.self, forKey: .ciAlertConflicts) ?? ciAlertConflicts
        ciAlertReady = try c.decodeIfPresent(Bool.self, forKey: .ciAlertReady) ?? ciAlertReady
        ciAlertComments = try c.decodeIfPresent(Bool.self, forKey: .ciAlertComments) ?? ciAlertComments
        ciAlertApprovals = try c.decodeIfPresent(Bool.self, forKey: .ciAlertApprovals) ?? ciAlertApprovals
        ciAlertSound = try c.decodeIfPresent(Bool.self, forKey: .ciAlertSound) ?? ciAlertSound
        ciAlertItemInReview = try c.decodeIfPresent(Bool.self, forKey: .ciAlertItemInReview) ?? ciAlertItemInReview
        ciAlertNewItem = try c.decodeIfPresent(Bool.self, forKey: .ciAlertNewItem) ?? ciAlertNewItem
        ciTickerEnabled = try c.decodeIfPresent(Bool.self, forKey: .ciTickerEnabled) ?? ciTickerEnabled
        ciOnlyMine = try c.decodeIfPresent(Bool.self, forKey: .ciOnlyMine) ?? ciOnlyMine
        projectsTerminal = try c.decodeIfPresent(String.self, forKey: .projectsTerminal) ?? projectsTerminal
        projectsClaudeChannel = try c.decodeIfPresent(Bool.self, forKey: .projectsClaudeChannel) ?? projectsClaudeChannel
        fullscreenColumnWidth = try c.decodeIfPresent(Double.self, forKey: .fullscreenColumnWidth) ?? fullscreenColumnWidth
        appSidebarOpen = try c.decodeIfPresent(Bool.self, forKey: .appSidebarOpen) ?? appSidebarOpen
        notchTabs = try c.decodeIfPresent(Bool.self, forKey: .notchTabs) ?? notchTabs
        launcherPinned = try c.decodeIfPresent([String].self, forKey: .launcherPinned) ?? launcherPinned
        calendarEnabled = try c.decodeIfPresent(Bool.self, forKey: .calendarEnabled) ?? calendarEnabled
        terminalTheme = try c.decodeIfPresent(String.self, forKey: .terminalTheme) ?? terminalTheme
        editorSyntaxEnabled = try c.decodeIfPresent(Bool.self, forKey: .editorSyntaxEnabled) ?? editorSyntaxEnabled
        editorTheme = try c.decodeIfPresent(String.self, forKey: .editorTheme) ?? editorTheme
        editorColorOverrides = try c.decodeIfPresent([String: String].self, forKey: .editorColorOverrides) ?? editorColorOverrides
        terminalFontSize = try c.decodeIfPresent(Double.self, forKey: .terminalFontSize) ?? terminalFontSize
        surfaceOpacity = try c.decodeIfPresent(Double.self, forKey: .surfaceOpacity) ?? surfaceOpacity
        surfaceBlurAmount = try c.decodeIfPresent(Double.self, forKey: .surfaceBlurAmount) ?? surfaceBlurAmount
        rememberLastView = try c.decodeIfPresent(Bool.self, forKey: .rememberLastView) ?? rememberLastView
        restoreTerminals = try c.decodeIfPresent(Bool.self, forKey: .restoreTerminals) ?? restoreTerminals
        persistentTerminals = try c.decodeIfPresent(Bool.self, forKey: .persistentTerminals) ?? persistentTerminals
        quitWithTerminals = try c.decodeIfPresent(QuitPreference.self, forKey: .quitWithTerminals) ?? quitWithTerminals
        askBeforeHandoff = try c.decodeIfPresent(Bool.self, forKey: .askBeforeHandoff) ?? askBeforeHandoff
        forceNotchless = try c.decodeIfPresent(Bool.self, forKey: .forceNotchless) ?? forceNotchless
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? showMenuBarIcon
        showUsageFootnote = try c.decodeIfPresent(Bool.self, forKey: .showUsageFootnote) ?? showUsageFootnote
        showLimitLine = try c.decodeIfPresent(Bool.self, forKey: .showLimitLine) ?? showLimitLine
        showConversationForTerminalSessions = try c.decodeIfPresent(Bool.self, forKey: .showConversationForTerminalSessions) ?? showConversationForTerminalSessions
        switchTabsOnHover = try c.decodeIfPresent(Bool.self, forKey: .switchTabsOnHover) ?? switchTabsOnHover
        projectsGroups = try c.decodeIfPresent([String].self, forKey: .projectsGroups) ?? projectsGroups
        projectsList = try c.decodeIfPresent([String].self, forKey: .projectsList) ?? c.decodeIfPresent([String].self, forKey: .projectsPinned) ?? projectsList
        musicEnabled = try c.decodeIfPresent(Bool.self, forKey: .musicEnabled) ?? musicEnabled
        musicBarsAlbumColor = try c.decodeIfPresent(Bool.self, forKey: .musicBarsAlbumColor) ?? musicBarsAlbumColor
        musicProgressAlbumColor = try c.decodeIfPresent(Bool.self, forKey: .musicProgressAlbumColor) ?? musicProgressAlbumColor
        musicVolumeAlbumColor = try c.decodeIfPresent(Bool.self, forKey: .musicVolumeAlbumColor) ?? musicVolumeAlbumColor
        musicLyricsEnabled = try c.decodeIfPresent(Bool.self, forKey: .musicLyricsEnabled) ?? musicLyricsEnabled
        musicCoverBackdrop = try c.decodeIfPresent(Bool.self, forKey: .musicCoverBackdrop) ?? musicCoverBackdrop
        musicCardBackdrop = try c.decodeIfPresent(Bool.self, forKey: .musicCardBackdrop) ?? musicCardBackdrop
        musicWindowBackdrop = try c.decodeIfPresent(Bool.self, forKey: .musicWindowBackdrop) ?? musicWindowBackdrop
        musicWindowBackdropDim = try c.decodeIfPresent(Double.self, forKey: .musicWindowBackdropDim) ?? musicWindowBackdropDim
        musicWindowBackdropSharpness = try c.decodeIfPresent(Double.self, forKey: .musicWindowBackdropSharpness) ?? musicWindowBackdropSharpness
    }
}

/// Dono dos ajustes: carrega, valida (limites) e salva a cada mudança.
@MainActor
final class Preferences: ObservableObject {
    static let shared = Preferences()
    private static let key = "filchr.settings.v1"

    private let defaults: UserDefaults

    @Published var settings: LayoutSettings {
        didSet {
            let c = settings.clamped()
            if c != settings { settings = c; return }
            if let data = try? JSONEncoder().encode(c) { defaults.set(data, forKey: Self.key) }
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Arquivo corrompido ou de uma versão antiga: volta ao padrão em vez de quebrar.
        settings = (defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(LayoutSettings.self, from: $0) } ?? LayoutSettings()).clamped()
    }

    func reset() { settings = LayoutSettings() }

    /// Volta ao padrão só os campos de um grupo, sem mexer nos outros.
    func reset(_ group: SettingsGroup) {
        let d = LayoutSettings()
        switch group {
        case .closed: settings.closedExtraHeight = d.closedExtraHeight; settings.wing = d.wing
        case .list: settings.maxRows = d.maxRows; settings.listWidth = d.listWidth
        case .conversation:
            settings.conversationHeight = d.conversationHeight; settings.conversationWidth = d.conversationWidth
            settings.conversationSameAsList = d.conversationSameAsList
        case .music:
            settings.musicEnabled = d.musicEnabled; settings.musicBarsAlbumColor = d.musicBarsAlbumColor
            settings.musicProgressAlbumColor = d.musicProgressAlbumColor; settings.musicVolumeAlbumColor = d.musicVolumeAlbumColor
            settings.musicLyricsEnabled = d.musicLyricsEnabled; settings.musicCoverBackdrop = d.musicCoverBackdrop; settings.musicCardBackdrop = d.musicCardBackdrop
            settings.musicWindowBackdrop = d.musicWindowBackdrop; settings.musicWindowBackdropDim = d.musicWindowBackdropDim; settings.musicWindowBackdropSharpness = d.musicWindowBackdropSharpness
        case .notes: settings.notesEnabled = d.notesEnabled; settings.notesDefaultExpiryDays = d.notesDefaultExpiryDays; settings.notesTrashDays = d.notesTrashDays
        case .projects: settings.projectsEnabled = d.projectsEnabled; settings.projectsTerminal = d.projectsTerminal; settings.projectsList = d.projectsList; settings.projectsGroups = d.projectsGroups; settings.projectsClaudeChannel = d.projectsClaudeChannel
        case .behavior: settings.soundOn = d.soundOn; settings.activityGlow = d.activityGlow; settings.approvalHotkeys = d.approvalHotkeys; settings.collapseDelayMs = d.collapseDelayMs; settings.idleHideMinutes = d.idleHideMinutes
        }
    }
}
