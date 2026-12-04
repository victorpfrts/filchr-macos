import SwiftUI
import AppKit

/// Janela de ajustes. Nos tamanhos (em pt) só há a barra de arrastar: sem número e sem degraus, mas cada uma
/// respeita os limites de `LayoutSettings`. Ao mexer ou passar o mouse, a pílula abre no estado que o grupo afeta.
struct SettingsView: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject var modules: ModuleRegistry
    private let store: SessionStore
    @StateObject private var preview: PreviewCoordinator
    @State private var pinOn = false
    @State private var target: PreviewTarget = .list
    @State private var page: Page = .general
    @State private var loginOn = false
    @State private var loginNeedsApproval = false
    @State private var diagnostics: [String] = []

    enum Page: String, CaseIterable, Identifiable {
        case general, pill, modules, editor, approvals, shortcuts, advanced
        var id: String { rawValue }
        var label: String { switch self { case .general: return "Geral"; case .pill: return "Pílula"; case .modules: return "Módulos"; case .editor: return "Editor"; case .approvals: return "Aprovações"; case .shortcuts: return "Atalhos"; case .advanced: return "Avançado" } }
    }

    /// Resumo do registro para a página Avançado: a última medida de saúde, quantos erros e as últimas linhas relevantes.
    static func readDiagnostics(log: AppLog = .shared) -> [String] {
        let lines = log.tail(400)
        guard !lines.isEmpty else { return ["Sem registro ainda."] }
        func short(_ l: String) -> String { l.split(separator: " ", maxSplits: 1).last.map(String.init) ?? l }
        var out: [String] = []
        if let h = lines.last(where: { $0.contains("[SAUDE]") }) { out.append("Última medida: " + short(h)) }
        let problems = lines.filter { $0.contains("[ERRO]") || $0.contains("[WARN]") }
        out.append("\(problems.count) aviso(s)/erro(s) no registro recente")
        out += problems.suffix(5).map(short)
        return out
    }

    init(prefs: Preferences, store: SessionStore, modules: ModuleRegistry) {
        self.prefs = prefs; self.modules = modules; self.store = store
        _preview = StateObject(wrappedValue: PreviewCoordinator(store: store))
    }

    var body: some View {
        Form {
            Section {
                Picker("Página", selection: $page) { ForEach(Page.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden()
            }
            if page == .general {
                Section {
                    let entries = modules.orderedEntries
                    ForEach(Array(entries.enumerated()), id: \.element.info.id) { index, entry in
                        let id = entry.info.id
                        HStack(spacing: 8) {
                            Toggle(entry.info.title, isOn: Binding(get: { modules.isEnabled(id) }, set: { modules.setEnabled(id, $0) }))
                                .disabled(id == .agents)        // os pedidos de aprovação vêm daqui: não dá para esconder
                            Spacer()
                            Button { modules.move(id, by: -1) } label: { Image(systemName: "chevron.up") }
                                .disabled(index == 0).accessibilityLabel("Mover \(entry.info.title) para a esquerda")
                            Button { modules.move(id, by: 1) } label: { Image(systemName: "chevron.down") }
                                .disabled(index == entries.count - 1).accessibilityLabel("Mover \(entry.info.title) para a direita")
                        }
                        .buttonStyle(.borderless)
                    }
                } header: {
                    Text("Abas")
                } footer: {
                    Text("A ordem de cima para baixo é a da esquerda para a direita na pílula. Agentes fica sempre ligada, porque é por ela que chegam os pedidos de aprovação.")
                }
                // Um grupo por estado da pílula, na ordem em que o usuário os encontra; cada um com altura e largura.
            }
            if page == .pill {
                Section {
                    bar("Altura (abaixo do notch)", $prefs.settings.closedExtraHeight, LayoutSettings.closedExtraHeightRange, shows: .closedHeight, group: .extended)
                    bar("Largura (asas ao lado do notch)", $prefs.settings.wing, LayoutSettings.wingRange, shows: .wing, group: .extended)
                } header: {
                    header("1 · Fechada", group: .closed, shows: .closedHeight)
                } footer: {
                    Text("O ícone e a porcentagem ao lado do notch, e o pedido de aprovação.")
                }
            }
            if page == .pill {
                Section {
                    Stepper("Altura (linhas visíveis): \(prefs.settings.maxRows)", value: $prefs.settings.maxRows, in: LayoutSettings.maxRowsRange)
                        .onChange(of: prefs.settings.maxRows) { _, _ in preview.adjusting(.listRows); preview.finishedAdjusting() }
                        .onHover { preview.hover($0 ? .list : nil) }
                    bar("Largura", $prefs.settings.listWidth, LayoutSettings.listWidthRange, shows: .listWidth, group: .list)
                } header: {
                    header("2 · Lista", group: .list, shows: .listWidth)
                } footer: {
                    Text("Abre ao passar o mouse sobre a pílula.")
                }
            }
            if page == .pill {
                Section {
                    bar("Altura", $prefs.settings.conversationHeight, LayoutSettings.conversationHeightRange, shows: .conversationHeight, group: .conversation)
                    Toggle("Mesma largura da lista", isOn: $prefs.settings.conversationSameAsList)
                        .onChange(of: prefs.settings.conversationSameAsList) { _, _ in preview.adjusting(.conversationWidth); preview.finishedAdjusting() }
                        .onHover { preview.hover($0 ? .conversation : nil) }
                    bar(prefs.settings.conversationSameAsList ? "Largura (igual à da lista)" : "Largura",
                        $prefs.settings.conversationWidth, LayoutSettings.conversationWidthRange, shows: .conversationWidth, group: .conversation)
                        .disabled(prefs.settings.conversationSameAsList)
                        .opacity(prefs.settings.conversationSameAsList ? 0.4 : 1)
                } header: {
                    header("3 · Conversa", group: .conversation, shows: .conversationHeight)
                } footer: {
                    Text(prefs.settings.conversationSameAsList
                         ? "Abre ao clicar numa sessão. Com a lista abaixo de 460 pt, a conversa usa 460 (o mínimo para caber)."
                         : "Abre ao clicar numa sessão.")
                }
            }
            if page == .general {
                Section {
                    Toggle("Tocar sons de aviso", isOn: $prefs.settings.soundOn)
                    Toggle("Luz na borda enquanto o Claude trabalha", isOn: $prefs.settings.activityGlow)
                        .onChange(of: prefs.settings.activityGlow) { _, _ in preview.adjusting(.wing); preview.finishedAdjusting() }   // mostra a pílula fechada
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("Espera para recolher ao tirar o mouse")
                            Spacer()
                            Text("\(Int(prefs.settings.collapseDelayMs)) ms").monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $prefs.settings.collapseDelayMs, in: LayoutSettings.collapseDelayRange, step: 20)
                    }
                    Toggle("Notch novo: abas Agentes, Terminais e Repos (beta)", isOn: $prefs.settings.notchTabs)
                    Text("Cada aba mostra o número do que pede atenção. \u{201C}＋ Novo\u{201D}, no cabeçalho, abre o Claude ou um terminal num projeto. A música vira uma faixa fina sob as sessões, e as abas Projetos, Música e Notas saem do notch. Desligado, o notch fica como antes.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Trocar de aba ao passar o mouse", isOn: $prefs.settings.switchTabsOnHover)
                    Text("A aba abre depois de o mouse ficar um instante em cima dela (um décimo de segundo), sem precisar clicar. Clicar continua funcionando.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Abrir a conversa (e não o terminal) das sessões do terminal do Filchr", isOn: $prefs.settings.showConversationForTerminalSessions)
                    Text("Desligado (padrão), clicar numa sessão que roda num terminal do Filchr abre o terminal, que já faz tudo. Ligado, abre a conversa. Sessões de fora sempre abrem a conversa.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Lembrar o terminal ou a conversa aberta", isOn: $prefs.settings.rememberLastView)
                    Text("Ao tirar o mouse e voltar ao notch, a pílula reabre o terminal ou a conversa em que você estava, e não só a mesma aba. Desligado, volta sempre à lista.").font(.caption).foregroundStyle(.secondary)
                    Picker("Recolher sessões concluídas e paradas", selection: $prefs.settings.idleHideMinutes) {
                        Text("Nunca").tag(0)
                        ForEach(LayoutSettings.idleHideChoices.dropFirst(), id: \.self) { Text("após \($0) min").tag($0) }
                    }
                } header: {
                    header("Comportamento", group: .behavior, shows: nil)
                }
            }
            if page == .modules {
                Section {
                    Toggle("Mostrar o que toca no Spotify", isOn: $prefs.settings.musicEnabled)
                    Group {
                        Toggle("Mostrar a letra da música", isOn: $prefs.settings.musicLyricsEnabled)
                        Toggle("Capa do álbum como fundo da janela do app", isOn: $prefs.settings.musicWindowBackdrop)
                        if prefs.settings.musicWindowBackdrop {
                            appearanceSlider("Escurecimento da capa", $prefs.settings.musicWindowBackdropDim, range: 0...0.95)
                            appearanceSlider("Nitidez da capa", $prefs.settings.musicWindowBackdropSharpness, range: 0...1)
                        }
                        colorChoice("Barras de som tocando", $prefs.settings.musicBarsAlbumColor)
                        colorChoice("Barra de progresso", $prefs.settings.musicProgressAlbumColor)
                        colorChoice("Barra de volume", $prefs.settings.musicVolumeAlbumColor)
                    }
                    .disabled(!prefs.settings.musicEnabled)
                    .opacity(prefs.settings.musicEnabled ? 1 : 0.4)
                } header: {
                    header("Música (Spotify)", group: .music, shows: nil)
                } footer: {
                    Text("Na primeira vez, o macOS pede permissão para o Filchr controlar o Spotify. Com o Spotify fechado, nada de música aparece. As abas Agentes e Música ficam no topo da lista. A letra vem do LRCLIB (serviço da comunidade): ao ligar, o título, o artista, o álbum e a duração de cada música são enviados a ele, uma vez por música.")
                }
            }
            if page == .modules {
                Section {
                    Toggle("Ativar o módulo de Notas", isOn: $prefs.settings.notesEnabled)
                    Group {
                        Picker("Prazo padrão das notas novas", selection: $prefs.settings.notesDefaultExpiryDays) {
                            Text("Nunca expiram").tag(0)
                            ForEach(LayoutSettings.notesExpiryChoices.dropFirst(), id: \.self) { Text($0 == 1 ? "1 dia" : "\($0) dias").tag($0) }
                        }
                        Picker("Guardar apagadas por", selection: $prefs.settings.notesTrashDays) {
                            ForEach(LayoutSettings.notesTrashChoices, id: \.self) { Text($0 == 1 ? "1 dia" : "\($0) dias").tag($0) }
                        }
                    }
                    .disabled(!prefs.settings.notesEnabled)
                    .opacity(prefs.settings.notesEnabled ? 1 : 0.4)
                } header: {
                    header("Notas", group: .notes, shows: nil)
                } footer: {
                    Text("Notas fixadas nunca expiram. Uma nota que expira vai para \"Apagadas recentemente\" e some de vez depois do prazo da lixeira. Com o módulo ligado, passar o mouse no notch abre a pílula mesmo sem sessões. O Claude cria e lista notas nas sessões abertas com `Filchr claude`.")
                }
            }
            if page == .pill {
                Section {
                    Picker("Tema do terminal", selection: $prefs.settings.terminalTheme) {
                        ForEach(TerminalTheme.all) { Text($0.name).tag($0.id) }
                    }
                    AppearancePreview(prefs: prefs)
                    appearanceSlider("Opacidade", $prefs.settings.surfaceOpacity, range: Appearance.minimumOpacity...1)
                    appearanceSlider("Desfoque", $prefs.settings.surfaceBlurAmount, range: 0...1)
                } header: {
                    Text("Aparência")
                } footer: {
                    Text("Uma opacidade e um desfoque para tudo: o terminal, a pílula aberta e a tela cheia. A opacidade vai de 50% a 100% (abaixo disso o texto perde leitura). O desfoque vai de 0% a 100% e só aparece com a opacidade abaixo de 100%; sobre um papel de parede liso ele quase não se nota. A faixa preta do topo, que se funde com o notch, nunca fica transparente. O tema muda as cores do terminal, inclusive as que o Claude Code desenha.")
                }
            }
            if page == .modules {
                Section {
                    Toggle("Ativar o módulo de Repos (PRs, pipelines e board)", isOn: $prefs.settings.ciEnabled)
                    TextField("Organização do Azure DevOps", text: $prefs.settings.ciAzureOrg, prompt: Text("detectada pelo az (ex.: minha-org)"))
                        .disabled(!prefs.settings.ciEnabled)
                    Group {
                        Stepper("Mostrar execuções OK das últimas \(prefs.settings.ciRunsOkHours) h (falhas e em andamento sempre aparecem)", value: $prefs.settings.ciRunsOkHours, in: 1...720, step: 6)
                        TextField("Estado do item que significa \"em revisão\"", text: $prefs.settings.ciReviewState, prompt: Text("Code Review"))
                        TextField("Estados concluídos (não aparecem em \"No meu nome\")", text: $prefs.settings.ciClosedStates, prompt: Text("Done, Closed, Removed, Invalidado"))
                        TextField("Estados que ficam recolhidos no Board", text: $prefs.settings.ciResolvedStates, prompt: Text("Resolvido"))
                        TextField("Ordem das etapas do Board (vazio = a do Azure)", text: $prefs.settings.ciStageOrder, prompt: Text("In Progress, Em desenvolvimento"))
                        TextField("Etapas do time que \"Todos\" mostra", text: $prefs.settings.ciTodosStages, prompt: Text("Em desenvolvimento, Code Review"))
                        Stepper("Item parado a partir de \(prefs.settings.ciStaleDays) d na mesma etapa", value: $prefs.settings.ciStaleDays, in: 1...365)
                        Stepper("Item crítico a partir de \(prefs.settings.ciCriticalDays) d na mesma etapa", value: $prefs.settings.ciCriticalDays, in: 1...365)
                    }
                    .disabled(!prefs.settings.ciEnabled)
                    Group {
                        Toggle("Avisar quando o build do meu PR ou branch falha", isOn: $prefs.settings.ciAlertBuild)
                        Toggle("Avisar quando pedem mudanças ou rejeitam meu PR", isOn: $prefs.settings.ciAlertVotes)
                        Toggle("Avisar de conflito de merge no meu PR", isOn: $prefs.settings.ciAlertConflicts)
                        Toggle("Avisar de conversa nova aberta no meu PR", isOn: $prefs.settings.ciAlertComments)
                        Toggle("Avisar de aprovação de ambiente esperando por mim", isOn: $prefs.settings.ciAlertApprovals)
                        Toggle("Avisar quando meu PR está aprovado e pronto (silencioso)", isOn: $prefs.settings.ciAlertReady)
                        Toggle("Avisar quando um item entra em revisão e é meu ou tem PR esperando meu voto", isOn: $prefs.settings.ciAlertItemInReview)
                        Toggle("Avisar de novo item atribuído a mim (silencioso)", isOn: $prefs.settings.ciAlertNewItem)
                        Toggle("Faixa de notícias sob a pílula fechada (uma frase por vez, sem som)", isOn: $prefs.settings.ciTickerEnabled)
                        Toggle("Tocar som nos avisos que pedem você", isOn: $prefs.settings.ciAlertSound)
                    }
                    .disabled(!prefs.settings.ciEnabled)
                } header: {
                    Text("Repos (PRs, pipelines e board)")
                } footer: {
                    Text("Mostra seus PRs, as execuções dos pipelines e o board do Azure DevOps (seus itens e os que estão em revisão, com os PRs ligados). Só leitura: o Filchr não vota, não aprova e não dispara nada. Usa o login do `az` (rode `az login` no terminal); nenhum token é gravado. Os avisos são por mudança (não por estado): o que já era assim quando o Filchr abriu não avisa. Pedidos de revisão não geram aviso, só aparecem na aba. Deixe a organização vazia para usar a que o `az devops configure` já tem.")
                }
            }
            if page == .modules {
                Section {
                    Toggle("Ativar o módulo de Projetos", isOn: $prefs.settings.projectsEnabled)
                    Group {
                        Picker("Terminal", selection: $prefs.settings.projectsTerminal) {
                            ForEach(TerminalApp.installed()) { Text($0.name).tag($0.bundleID) }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Abrir o Claude com o canal do Filchr", isOn: $prefs.settings.projectsClaudeChannel)
                            Text("Ligado: você escreve para o Claude pelo notch, e o Claude mostra um aviso de \"desenvolvimento local\" a cada abertura (Enter confirma). Desligado: sem aviso, e a conversa no notch fica só para leitura.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Projetos no notch")
                            if prefs.settings.projectsList.isEmpty {
                                Text("Nenhum. Só aparece o que você adicionar, com ou sem .git.").font(.callout).foregroundStyle(.secondary)
                            } else {
                                ForEach(prefs.settings.projectsList, id: \.self) { path in
                                    HStack {
                                        Text((path as NSString).abbreviatingWithTildeInPath + (prefs.settings.projectsGroups.contains(path) ? "  · grupo" : "")).font(.callout).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Remover") { prefs.settings.projectsList.removeAll { $0 == path }; prefs.settings.projectsGroups.removeAll { $0 == path } }.buttonStyle(.link).font(.caption)
                                    }
                                }
                            }
                            Button("Adicionar pasta…") { chooseProjectFolders() }
                        }
                    }
                    .disabled(!prefs.settings.projectsEnabled)
                    .opacity(prefs.settings.projectsEnabled ? 1 : 0.4)
                } header: {
                    header("Projetos", group: .projects, shows: nil)
                } footer: {
                    Text("A aba Projetos lista os repositórios git dessas pastas (até 3 níveis). Cada projeto abre um terminal vazio ou já com o Claude, numa janela nova, sem pedir permissão ao macOS.")
                }
            }
            if page == .pill {
                Section {
                    Toggle("Manter um exemplo aberto na tela", isOn: $pinOn)
                    Picker("Estado", selection: $target) { ForEach(PreviewTarget.allCases) { Text($0.label).tag($0) } }
                        .pickerStyle(.segmented).disabled(!pinOn)
                } header: {
                    Text("Prévia")
                } footer: {
                    Text("Ao mexer em qualquer tamanho, a pílula abre sozinha no estado que ele afeta.")
                }
            }
            if page == .editor { editorPage }
            if page == .approvals { ApprovalsSettingsSections(prefs: prefs, store: store) }
            if page == .shortcuts { shortcutsPage }
            if page == .advanced {
                Section {
                    Toggle("Abrir o Filchr ao iniciar a sessão", isOn: Binding(get: { loginOn }, set: { loginOn = LoginItemSetup(service: SystemLoginItem(), defaults: .standard, log: .shared).set($0) }))
                    if loginNeedsApproval { Text("O macOS pediu sua aprovação: Ajustes do Sistema › Geral › Itens de Início.").font(.caption).foregroundStyle(.secondary) }
                    Toggle("Mostrar a linha do limite na pílula fechada", isOn: $prefs.settings.showLimitLine)
                    Text("A barra fina sob a pílula que aparece quando o uso passa de 85% (âmbar) e de 95% (laranja), e esvazia até o limite voltar. O número e o anel de porcentagem continuam.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Mostrar o uso do Claude no rodapé", isOn: $prefs.settings.showUsageFootnote)
                    Text("Uma linha cinza com a porcentagem e o tempo até reiniciar (5 horas e semana). O número só muda de cor a partir de 90%.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Mostrar o ícone na barra de menus", isOn: $prefs.settings.showMenuBarIcon)
                    Text("Escondido, os Ajustes abrem pela engrenagem da pílula e dá para sair pelo botão abaixo.").font(.caption).foregroundStyle(.secondary)
                    Button("Sair do Filchr") { NSApp.terminate(nil) }
                    Toggle("Reabrir os terminais ao abrir o app", isOn: $prefs.settings.restoreTerminals)
                    Text("Volta a pasta e o tipo de cada terminal; o Claude retoma a última conversa da pasta. O que estava rodando no terminal (servidores, por exemplo) não sobrevive.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Manter os terminais ao fechar o app (beta)", isOn: $prefs.settings.persistentTerminals)
                    Text("O terminal comum passa a viver num processo separado (Filchr ptyd) e continua rodando quando você fecha ou atualiza o Filchr; ao abrir de novo, ele volta com o que já tinha na tela. Vale para terminais novos, o comum e o do Claude, e exige \"Reabrir os terminais\" ligado para eles voltarem ao abrir o app. Sem terminais por 10 min o processo se encerra; um terminal esquecido há 24 h é encerrado.").font(.caption).foregroundStyle(.secondary)
                    Toggle("Forçar o modo sem notch (teste)", isOn: $prefs.settings.forceNotchless)
                    Text("Desenha a pílula como uma cápsula flutuante abaixo da barra de menus, como num Mac sem notch, para você ver como fica. Vale ao abrir o Filchr de novo. Em Macs sem notch isso já é o padrão.").font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("Início")
                }
                TerminalsSettingsSection(prefs: prefs)
                Section {
                    ForEach(diagnostics, id: \.self) { Text($0).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled) }
                    HStack {
                        Button("Abrir a pasta dos registros") { NSWorkspace.shared.open(AppLog.defaultDirectory) }
                        Button("Atualizar") { diagnostics = Self.readDiagnostics() }
                    }
                } header: {
                    Text("Diagnóstico")
                } footer: {
                    Text("O registro fica em ~/.filchr/logs/filchr.log e guarda só eventos, contagens e erros: nunca tokens, títulos de PR nem o texto das conversas. A memória e a CPU são medidas a cada 5 minutos. Para uma checagem completa do ambiente, rode scripts/doctor.sh.")
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(SettingsPageRequest.shared.$page.compactMap { $0 }) { page = $0; SettingsPageRequest.shared.page = nil }          // "⌘/ atalhos" e o menu abrem já na página certa
        .safeAreaInset(edge: .bottom) {           // fixo: o botão geral não some ao rolar
            HStack {
                Spacer()
                Button("Restaurar tudo ao padrão") {
                    prefs.reset()
                    preview.adjusting(.listWidth); preview.finishedAdjusting()
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .background(.bar)
        }
        .frame(minWidth: 460, maxWidth: 460, minHeight: 420, idealHeight: 780)   // um Form não tem altura própria: sem isto a janela colapsa
        .onChange(of: pinOn) { _, on in preview.pin(on ? target : nil) }
        .onChange(of: target) { _, t in if pinOn { preview.pin(t) } }
        .onAppear {
            let l = SystemLoginItem(); loginOn = l.isEnabled; loginNeedsApproval = l.needsApproval; diagnostics = Self.readDiagnostics()
        }
        .onDisappear { preview.stop() }
    }

    /// Cor de um elemento da música: tons de branco (padrão) ou a cor predominante do álbum.
    private func colorChoice(_ label: String, _ album: Binding<Bool>) -> some View {
        Picker(label, selection: album) {
            Text("Branco").tag(false)
            Text("Cor do álbum").tag(true)
        }
        .pickerStyle(.segmented)
    }

    /// Opacidade e desfoque de uma superfície (terminal, pílula aberta ou tela cheia).
    /// Uma barra de porcentagem da aparência. A pílula real abre como prévia enquanto você arrasta (junto com a prévia desta janela).
    private func appearanceSlider(_ title: String, _ value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: 0.01) { editing in
                if editing { preview.adjusting(.listWidth) } else { preview.finishedAdjusting() }
            }
        }
        .onHover { preview.hover($0 ? .list : nil) }
    }

    private func chooseProjectFolders() {
        FolderPicker.choose(prompt: "Adicionar", message: "Escolha as pastas para deixar na aba Projetos") { urls in
            for url in urls {
                let path = (url.path as NSString).standardizingPath
                if !prefs.settings.projectsList.contains(path) {
                    prefs.settings.projectsList.append(path)
                    if ProjectKind.suggestsGroup(path) { prefs.settings.projectsGroups.append(path) }      // nos Ajustes vale a sugestão; o painel pergunta
                }
            }
        }
    }

    /// Título do grupo com o botão de restaurar só dele.
    // MARK: página Editor

    /// Cor de sintaxe e tema do texto dos arquivos abertos (pílula e tela cheia).
    /// Os atalhos do app, lidos do catálogo (a barra de baixo da janela não os mostra mais).
    @ViewBuilder private var shortcutsPage: some View {
        ForEach(ShortcutCatalog.groups, id: \.title) { group in
            Section {
                ForEach(group.items, id: \.keys) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(item.keys).font(.system(size: Typo.body, weight: .semibold, design: .monospaced)).frame(width: 120, alignment: .leading)
                        Text(item.what).font(.callout).foregroundStyle(.secondary)
                    }
                }
            } header: { Text(group.title) }
        }
    }

    @ViewBuilder private var editorPage: some View {
        let theme = SyntaxThemes.resolved(id: prefs.settings.editorTheme, overrides: prefs.settings.editorColorOverrides)
        Section {
            Toggle("Colorir o código", isOn: $prefs.settings.editorSyntaxEnabled)
            Picker("Tema", selection: $prefs.settings.editorTheme) { ForEach(SyntaxThemes.all) { Text($0.name).tag($0.id) } }
                .onChange(of: prefs.settings.editorTheme) { _, _ in prefs.settings.editorColorOverrides = [:] }
            SyntaxPreview(theme: theme, enabled: prefs.settings.editorSyntaxEnabled)
        } header: {
            Text("Cores do código")
        } footer: {
            Text("Vale para os arquivos abertos na pílula e na tela cheia. Colore Swift, JavaScript, TypeScript, JSON, Markdown, YAML, Shell, Python, Go, C#, CSS, HTML e SQL. Trocar de tema desfaz as cores que você ajustou. Arquivos acima de 400 KB abrem sem cor.")
        }
        Section {
            colorRow("Texto", key: "foreground", current: theme.foreground)
            colorRow("Fundo", key: "background", current: theme.effectiveBackground)
            ForEach(SyntaxKind.allCases, id: \.self) { kind in colorRow(kind.label, key: kind.rawValue, current: theme.color(kind)) }
            Button("Restaurar as cores do tema") { prefs.settings.editorColorOverrides = [:] }
                .disabled(prefs.settings.editorColorOverrides.isEmpty)
        } header: {
            Text("Ajustar cores")
        }
    }

    private func colorRow(_ title: String, key: String, current: SyntaxColor) -> some View {
        ColorPicker(title, selection: Binding(
            get: { Color(current) },
            set: { prefs.settings.editorColorOverrides[key] = SyntaxColor($0).hex }
        ), supportsOpacity: false)
    }

    private func header(_ title: String, group: SettingsGroup, shows control: PreviewTarget.Control?) -> some View {
        HStack {
            Text(title)
            Spacer()
            Button("Restaurar") {
                prefs.reset(group)
                if let control { preview.adjusting(control); preview.finishedAdjusting() }   // mostra o resultado
            }
            .buttonStyle(.link).font(.caption)
        }
    }

    /// Barra de arrastar livre (como um controle de volume): sem número, sem degraus. Guarda em pt inteiros.
    private func bar(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                     shows control: PreviewTarget.Control, group: PreviewTarget) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
            Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }), in: range) { editing in
                if editing { preview.adjusting(control) } else { preview.finishedAdjusting() }
            }
        }
        .onHover { preview.hover($0 ? group : nil) }      // mouse em cima da linha: mostra o estado do grupo
    }
}

/// Pedido de abrir os Ajustes numa página (a janela pode nem existir ainda: a view lê o pedido ao aparecer e o limpa).
@MainActor
final class SettingsPageRequest: ObservableObject {
    static let shared = SettingsPageRequest()
    @Published var page: SettingsView.Page?
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?
    private weak var store: SessionStore?
    var modules: ModuleRegistry?       // definido uma vez ao abrir o app
    func show(prefs: Preferences, store: SessionStore) {
        self.store = store
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(prefs: prefs, store: store, modules: modules ?? ModuleRegistry())))
            w.title = "Ajustes do Filchr"
            w.styleMask = [.titled, .closable, .resizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            // Canto direito: a pílula (centralizada no topo) fica visível enquanto você ajusta.
            let screenH = NSScreen.main?.visibleFrame.height ?? 800
            w.setContentSize(NSSize(width: 460, height: min(780, screenH - 80)))     // tamanho definido ANTES de posicionar (senão o cálculo usa 0)
            if let f = NSScreen.main?.visibleFrame {
                w.setFrameOrigin(NSPoint(x: f.maxX - w.frame.width - 20, y: f.maxY - w.frame.height - 20))
            } else { w.center() }
            window = w
        }
        // Só para desenvolvimento: fica acima das outras janelas (o app de teste às vezes perde o foco).
        if Legacy.env("OPEN_SETTINGS") != nil { window?.level = .floating }
        NSApp.activate(ignoringOtherApps: true)     // app "accessory": precisa se ativar para a janela receber o foco
        window?.makeKeyAndOrderFront(nil)
        window?.orderFrontRegardless()
    }

    func windowWillClose(_ notification: Notification) {
        store?.stopPreview()
        window = nil
    }
}


/// Um trecho de código de exemplo colorido com o tema atual.
private struct SyntaxPreview: View {
    let theme: SyntaxTheme
    let enabled: Bool
    private static let sample = """
    // Salva o arquivo só com ⌘S
    struct Nota: Codable {
        var titulo: String
        let linhas = 42
        func salvar() -> Bool { return true }
    }
    """

    var body: some View {
        Text(attributed)
            .font(.system(size: Typo.body, design: .monospaced))
            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(theme.background.map { Color($0) } ?? Color(white: 0.15), in: RoundedRectangle(cornerRadius: Radius.card))
            .accessibilityLabel("Prévia das cores do código")
    }

    private var attributed: AttributedString {
        let ns = NSMutableAttributedString(string: Self.sample, attributes: [.foregroundColor: NSColor(theme.foreground)])
        if enabled { for s in SyntaxHighlighter.spans(Self.sample, language: .swift) { ns.addAttribute(.foregroundColor, value: NSColor(theme.color(s.kind)), range: s.range) } }
        return (try? AttributedString(ns, including: \.appKit)) ?? AttributedString(Self.sample)
    }
}
