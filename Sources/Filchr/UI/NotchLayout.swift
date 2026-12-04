import SwiftUI

struct NotchMetrics {
    var width: CGFloat           // o centro: o notch físico, ou o espaço entre as asas quando a pílula flutua
    var height: CGFloat          // a faixa do cabeçalho (a das asas)
    var topInset: CGFloat = 0    // pílula flutuante: quanto ela fica abaixo do topo da tela (a barra de menus mais uma folga)
    var isFloating = false       // sem notch físico (ou "forçar sem notch"): cápsula solta em vez de notch colado ao topo
    static let fallback = NotchMetrics(width: 190, height: 32)

    static let floatingCenter: CGFloat = 24
    static let floatingHeader: CGFloat = 30
    static let floatingGap: CGFloat = 6
    /// A cápsula flutuante: asas em volta de um centro estreito, abaixo da barra de menus.
    static func floating(menuBarHeight: CGFloat, center: CGFloat = floatingCenter) -> NotchMetrics {
        NotchMetrics(width: center, height: floatingHeader, topInset: FloatingPlacement.clampedMenuBar(menuBarHeight) + floatingGap, isFloating: true)
    }
}

/// Onde a pílula fica na tela e onde o mouse a "toca". Puro, para testar sem tela.
enum FloatingPlacement {
    /// Altura da barra de menus: a diferença entre a tela e a área visível (zero com a barra escondida, como num app em tela cheia).
    /// Sem leitura confiável, 24 pt (a barra de um Mac sem notch).
    static func menuBarHeight(frame: CGRect, visibleFrame: CGRect) -> CGFloat {
        let h = frame.maxY - visibleFrame.maxY
        return h > 0 ? h : 24
    }
    static func clampedMenuBar(_ h: CGFloat) -> CGFloat { min(max(h, 0), 60) }

    /// Faixa de gatilho de uma pílula escondida: só a borda de cima da tela, na largura da pílula fechada.
    static let hotZoneHeight: CGFloat = 4

    /// O retângulo da pílula em coordenadas de tela (origem embaixo à esquerda).
    static func pillRect(screen f: CGRect, size: CGSize, notch: NotchMetrics, mode: PillMode, closedWidth: CGFloat) -> CGRect {
        if notch.isFloating, mode == .hidden {
            return CGRect(x: f.midX - closedWidth / 2, y: f.maxY - hotZoneHeight, width: closedWidth, height: hotZoneHeight)
        }
        return CGRect(x: f.midX - size.width / 2, y: f.maxY - notch.topInset - size.height, width: size.width, height: size.height)
    }
}

/// Medidas da pílula. Os valores ajustáveis vêm de `LayoutSettings`; o resto são constantes de design.
/// Chega às views pelo Environment, então mudar um ajuste redesenha tudo ao vivo.
struct NotchLayout: Equatable {
    let settings: LayoutSettings
    init(_ settings: LayoutSettings = LayoutSettings()) { self.settings = settings.clamped() }

    // Ajustáveis
    var wing: CGFloat { CGFloat(settings.wing) }
    var expandedWidth: CGFloat { CGFloat(settings.listWidth) }
    var conversationWidth: CGFloat { CGFloat(settings.effectiveConversationWidth) }
    var convLog: CGFloat { CGFloat(settings.conversationHeight) }
    var maxRows: Int { settings.maxRows }
    /// Altura extra da pílula fechada (estendida e mini), abaixo do notch físico.
    var extraHeight: CGFloat { CGFloat(settings.closedExtraHeight) }
    /// Altura da linha das asas (a faixa do topo dos estados fechados).
    func wingsHeight(_ notch: NotchMetrics) -> CGFloat { notch.height + extraHeight }

    // Fixas
    static let miniWidth: CGFloat = 350
    /// Margem entre a borda da pílula e os componentes (lista, conversa, cabeçalho, rodapé).
    static let edge: CGFloat = 12
    static let listGap: CGFloat = 4              // entre a faixa do notch e a primeira linha
    static let convGap: CGFloat = 4              // entre a faixa do notch e a conversa
    static let convFooter: CGFloat = 66
    static let tickerHeight: CGFloat = 22          // faixa de notícias sob o notch (pílula fechada)
    static let tabBar: CGFloat = 30                // barra de abas (Claude · Mesclado · Spotify)
    static let notesPanel: CGFloat = 268           // área do módulo de Notas (lista e editor)
    static let projectsPanel: CGFloat = 300        // área do módulo de Projetos (busca e lista)
    static let ciPanel: CGFloat = 340              // aba PRs e CI (lista com rolagem)
    static let terminalHeader: CGFloat = 36        // voltar, nome, branch, tipo

    /// O terminal dentro da pílula tem o MESMO tamanho da conversa (largura e altura dos Ajustes): é a altura do cabeçalho mais o corpo do terminal.
    var terminalPanelHeight: CGFloat { convLog + Self.convFooter - Self.edge }
    static let stripRow: CGFloat = 44              // linha do título e dos botões: cabe o título em duas linhas
    static let musicStrip: CGFloat = 10 + stripRow + 8 + 12 + 9   // cartão do player no rodapé da lista
    static let thinStrip: CGFloat = 32             // notch novo: a faixa fina (capa, nome, ⏸ e ⏭)
    static func stripHeight(_ e: ListExtras) -> CGFloat { e.strip ? 8 + (e.thinStrip ? thinStrip : musicStrip) : 0 }
    static let playerPanel: CGFloat = 112          // aba Spotify: capa, barra e controles
    static let lyricsBlock: CGFloat = 66           // aba Spotify: três versos da letra
    static let banner: CGFloat = 30                // aviso de pedido do Claude na aba Spotify
    static let historyHeader: CGFloat = ProjectsMetrics.headerHeight    // "Recentes · N": a mesma linha dos grupos da aba Projetos
    static let historyRow: CGFloat = 40
    static let historyBottom: CGFloat = 0          // respiro entre "Recentes" recolhido e a borda de baixo da pílula
    static let historyGap: CGFloat = 4
    static let historyExpandedRows = 7             // aberto, mostra até 7 linhas e rola o resto
    static let usageLift: CGFloat = 8              // na lista aberta a linha sobe sobre a folga embaixo de "Recentes": o espaço entre as duas fica pela metade
    static let usageFooter: CGFloat = 12           // uma linha de uso do Claude no rodapé da pílula aberta
    static let attachTray: CGFloat = 48            // fileira de miniaturas acima do campo de texto

    static let previewLine: CGFloat = 14
    /// Altura que a prévia do Edit/Write acrescenta à mini: cabeçalho do arquivo, as linhas do diff e, se couber mais, a linha "+N linhas".
    static func miniPreviewHeight(_ preview: (path: String, rendered: ApprovalPreview.Rendered)?) -> CGFloat {
        guard let r = preview?.rendered else { return 0 }
        return 6 + previewLine + CGFloat(r.lines.count) * previewLine + (r.hidden > 0 || r.omittedPieces > 0 ? previewLine : 0) + 6 + 6      // o último 6 é o respiro sob a prévia
    }

    static func isRiskyPending(_ s: AgentSession) -> Bool { s.status == .waitingApproval && !s.manual && Risk.isRisky(s) }
    static func rowHeight(_ s: AgentSession) -> CGFloat { isRiskyPending(s) ? 58 : 44 }

    static func radius(_ mode: PillMode) -> CGFloat {
        switch mode {
        case .hidden, .extended: return 10
        case .mini: return 16
        case .expanded, .conversation: return 22
        }
    }

    /// A janela transparente tem sempre o maior tamanho que os ajustes permitem; só o desenho SwiftUI muda.
    /// Assim a animação não briga com o redimensionamento da janela, e mudar um ajuste nunca precisa mexer nela.
    static func windowSize(notch: NotchMetrics) -> CGSize {
        let m = NotchLayout(.maximum)
        let list = notch.height + listGap + CGFloat(m.maxRows) * 58 + CGFloat(m.maxRows - 1) * 8 + (8 + 16) + (edge - 2)
            + tabBar + listGap + 8 + musicStrip + 8 + historyHeader + CGFloat(historyExpandedRows) * (historyRow + historyGap) + usageFooter
        let conv = notch.height + convGap + m.convLog + convFooter + attachTray + usageFooter + tabBar + listGap          // o terminal pode ter a barra de abas acima
        let notes = notch.height + listGap + tabBar + listGap + max(notesPanel, projectsPanel) + (edge - 2)
        return .init(width: max(m.expandedWidth, m.conversationWidth), height: max(list, conv, notes) + notch.topInset)      // o terminal da pílula usa o tamanho da conversa; a pílula flutuante deixa a folga de cima
    }

    /// Altura máxima da pílula com a lista aberta ("mostrar todas"). Quem cria a janela ajusta para a altura da tela.
    nonisolated(unsafe) static var maxListHeight: CGFloat = 620

    /// Tudo o que a lista aberta ocupa além das linhas de sessão.
    private func listChrome(notch: NotchMetrics, extras: ListExtras) -> CGFloat {
        notch.height + Self.listGap + (Self.edge - 2) + (8 + 16)       // cabeçalho, respiro embaixo e a linha "+N mais"
            + (extras.tabs ? Self.tabBar + Self.listGap : 0) + Self.stripHeight(extras) + extras.history
    }

    /// Altura da área de sessões. Compacta: as primeiras `maxRows` linhas. Com "mostrar todas": todas, até o limite da tela (depois rola).
    func listViewport(notch: NotchMetrics, sessions: [AgentSession], showAll: Bool, extras: ListExtras = .none) -> CGFloat {
        func height(_ list: ArraySlice<AgentSession>) -> CGFloat {
            list.reduce(0) { $0 + Self.rowHeight($1) } + CGFloat(max(list.count - 1, 0)) * 8
        }
        let compact = height(sessions.prefix(maxRows))
        guard showAll, sessions.count > maxRows else { return compact }
        let room = max(Self.maxListHeight - listChrome(notch: notch, extras: extras), compact)
        return min(height(sessions[...]), room)
    }

    func size(_ mode: PillMode, notch: NotchMetrics, sessions: [AgentSession], attachments: Bool = false, extras: ListExtras = .none, showAll: Bool = false) -> CGSize {
        var s = baseSize(mode, notch: notch, sessions: sessions, attachments: attachments, extras: extras, showAll: showAll)
        if extras.usage || extras.footerMusic, mode == .expanded || mode == .conversation {      // a lista, o terminal e a conversa ganham a linha do uso
            s.height += (mode == .expanded && !extras.terminal) ? Self.usageFooter - Self.usageLift : Self.usageFooter      // só a lista a puxa para cima
        }
        return s
    }

    private func baseSize(_ mode: PillMode, notch: NotchMetrics, sessions: [AgentSession], attachments: Bool, extras: ListExtras, showAll: Bool) -> CGSize {
        switch mode {
        case .hidden: return .init(width: notch.width, height: notch.height)
        case .extended: return .init(width: notch.width + wing * 2, height: wingsHeight(notch) + (extras.ticker ? Self.tickerHeight : 0))
        case .mini: return .init(width: max(Self.miniWidth, notch.width + wing * 2), height: wingsHeight(notch) + 36 + Self.miniPreviewHeight(ApprovalPreview.forMini(sessions: sessions)))
        case .conversation:
            return .init(width: conversationWidth, height: notch.height + Self.convGap + convLog + Self.convFooter + (attachments ? Self.attachTray : 0))
        case .expanded where extras.terminal:
            // igual à conversa; com a barra de abas acima do terminal, a pílula cresce a altura dela (o terminal mantém o tamanho)
            return .init(width: conversationWidth, height: notch.height + Self.convGap + convLog + Self.convFooter + (extras.tabs ? Self.tabBar + Self.listGap : 0))
        case .expanded where extras.ci:
            return .init(width: expandedWidth, height: notch.height + Self.listGap + Self.tabBar + Self.listGap + (extras.panelHeight ?? Self.ciPanel) + (Self.edge - 2))
        case .expanded where extras.projects:
            return .init(width: expandedWidth, height: notch.height + Self.listGap + Self.tabBar + Self.listGap + (extras.panelHeight ?? Self.projectsPanel) + (Self.edge - 2))
        case .expanded where extras.unified:
            return .init(width: expandedWidth, height: notch.height + Self.listGap + (extras.panelHeight ?? Self.projectsPanel) + (Self.edge - 2))
        case .expanded where extras.terminals:
            return .init(width: expandedWidth, height: notch.height + Self.listGap + Self.tabBar + Self.listGap + (extras.panelHeight ?? Self.projectsPanel) + (Self.edge - 2))
        case .expanded where extras.notes:
            return .init(width: expandedWidth, height: notch.height + Self.listGap + Self.tabBar + Self.listGap + (extras.panelHeight ?? Self.notesPanel) + (Self.edge - 2))
        case .expanded where extras.player:
            let h = notch.height + Self.listGap + Self.tabBar + Self.listGap + (extras.banner ? Self.banner + 8 : 0) + Self.playerPanel + (extras.lyrics ? Self.lyricsBlock + 8 : 0) + (Self.edge - 2)
            return .init(width: expandedWidth, height: h)
        case .expanded:
            let hidden = sessions.count - min(sessions.count, maxRows)
            let h = notch.height + Self.listGap + listViewport(notch: notch, sessions: sessions, showAll: showAll, extras: extras)
                + (hidden > 0 ? 8 + 16 : 0) + (Self.edge - 2)
                + (extras.tabs ? Self.tabBar + Self.listGap : 0) + Self.stripHeight(extras) + extras.history
            return .init(width: expandedWidth, height: h)
        }
    }
}

private struct LayoutKey: EnvironmentKey { static let defaultValue = NotchLayout() }
extension EnvironmentValues {
    var layout: NotchLayout {
        get { self[LayoutKey.self] }
        set { self[LayoutKey.self] = newValue }
    }
}
