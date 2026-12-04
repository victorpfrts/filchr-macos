import SwiftUI

/// A aba Agentes da tela cheia: uma faixa de cards (um por sessão de agente, mais os terminais sem agente) e, embaixo, o detalhe do escolhido:
/// o terminal, se a sessão roda num terminal do Filchr; a conversa, se roda fora. A decisão é pura (testável) e vive aqui.
@MainActor
enum FullscreenAgents {
    // MARK: largura dos cards da faixa

    static let cardSpacing: CGFloat = 8
    static let cardMaxWidth: CGFloat = 340
    static let cardMinWidth: CGFloat = 280
    static let stripPadding: CGFloat = 14

    /// A largura de cada card: 340 pt quando cabem folgados, encolhendo até 280 pt para caberem todos; abaixo disso a faixa rola.
    static func cardWidth(count: Int, available: CGFloat) -> CGFloat {
        CardStripLayout.width(count: count, available: available, min: cardMinWidth, max: cardMaxWidth, spacing: cardSpacing, padding: stripPadding)
    }

    /// Mesmo na largura mínima os cards passam da borda: a faixa rola (e a borda esmaece, avisando que há mais).
    static func cardsOverflow(count: Int, available: CGFloat) -> Bool {
        CardStripLayout.overflows(count: count, available: available, min: cardMinWidth, max: cardMaxWidth, spacing: cardSpacing, padding: stripPadding)
    }

    enum Selection: Hashable {
        case agent(String)
        case terminal(ObjectIdentifier)
        case history(String)          // uma conversa antiga (o id da sessão) aberta em leitura
    }

    struct Card: Identifiable {
        let selection: Selection
        let session: AgentSession?          // o agente (se o card é de um agente)
        let terminal: TerminalSession?      // o terminal do Filchr onde ele roda, ou o próprio terminal (card sem agente)
        var id: Selection { selection }
    }

    enum Detail {
        case terminal(TerminalSession)
        case conversation(AgentSession)
        case history(ConversationSummary)
        case none
    }

    /// Os agentes na ordem da pílula (quem precisa de você primeiro), cada um com o terminal em que roda (se for do Filchr); depois os
    /// terminais vivos que nenhum agente ocupa (um shell comum, ou um Claude que ainda não mandou o primeiro evento).
    static func cards(sessions: [AgentSession], terminals: [TerminalSession],
                      isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> [Card] {
        var used = Set<ObjectIdentifier>()
        var out: [Card] = sessions.map { s in
            let t = terminals.first { $0.exitCode == nil && s.pid > 1 && isInside(s.pid, $0.shellPid) }
            if let t { used.insert(t.id) }
            return Card(selection: .agent(s.id), session: s, terminal: t)
        }
        out += terminals.filter { $0.exitCode == nil && !used.contains($0.id) }.map { Card(selection: .terminal($0.id), session: nil, terminal: $0) }
        return out
    }

    /// A seleção que vale: a que o usuário fez (se o card ainda existe); senão o card do terminal que já estava à vista; senão o primeiro
    /// (que é o que mais precisa de você).
    static func resolve(_ selection: Selection?, cards: [Card], currentTerminal: TerminalSession?) -> Selection? {
        if case .history = selection { return selection }          // não é um card: vem da faixa "Recentes"
        if let selection, cards.contains(where: { $0.selection == selection }) { return selection }
        if let t = currentTerminal, let card = cards.first(where: { $0.terminal === t }) { return card.selection }
        return cards.first?.selection
    }

    // MARK: tipo e projeto do card

    /// De onde vem o card, para a etiqueta: um Claude num terminal do Filchr, um Claude de fora (só leitura) ou um terminal comum.
    enum Kind: Equatable { case claude, outside, terminal }

    static func kind(of card: Card) -> Kind {
        if card.session != nil { return card.terminal != nil ? .claude : .outside }
        return card.terminal?.kind == .claude ? .claude : .terminal
    }

    // MARK: estado do card (trilho, rótulo, idade, contadores)

    /// Em que pé está o card: o que o trilho colorido e a palavra de estado dizem.
    enum Phase: Equatable {
        case needsYou, error, running, finishedNew, finishedSeen, idle          // idle: um terminal sem nada rodando
        var label: String {
            switch self {
            case .needsYou: return "Precisa de você"
            case .error: return "Erro"
            case .running: return "Rodando"
            case .finishedNew, .finishedSeen: return "Concluída"
            case .idle: return "Parado"
            }
        }
    }

    static func phase(of session: AgentSession) -> Phase {
        switch session.status {
        case .waitingApproval: return .needsYou
        case .error: return .error
        case .working: return .running
        case .done: return session.unseen ? .finishedNew : .finishedSeen
        }
    }

    static func phase(of card: Card, isBusy: ((TerminalSession) -> Bool)? = nil) -> Phase {
        if let s = card.session { return phase(of: s) }
        guard let t = card.terminal else { return .idle }
        return t.kind == .claude || (isBusy?(t) ?? t.isBusy) ? .running : .idle          // um Claude que ainda não mandou o primeiro evento está começando
    }

    /// A estrela do Claude no card, com o MESMO movimento da pílula e do terminal: pensando respira, ferramenta gira, pedindo você pulsa forte, concluída pisca e leva o ✓.
    static func starState(for phase: Phase, agentPhase: AgentPhase) -> ClaudeTerminalState {
        switch phase {
        case .needsYou: return .waiting
        case .error: return .error
        case .running: return .working(agentPhase)
        case .finishedNew: return .done
        case .finishedSeen, .idle: return .idle
        }
    }

    /// A cor do trilho do card.
    static func railColor(_ phase: Phase) -> Color {
        switch phase {
        case .needsYou: return .claude
        case .error: return .bad
        case .running: return .info
        case .finishedNew: return .alertGreen
        case .finishedSeen, .idle: return .white.opacity(0.3)
        }
    }

    /// O filtro dos contadores do topo. Um terminal parado não entra em nenhum (só aparece sem filtro).
    enum StateFilter: Hashable, CaseIterable {
        case needsYou, running, finished
        func title(count: Int) -> String {
            switch self { case .needsYou: return "precisa de você"; case .running: return "rodando"; case .finished: return count == 1 ? "concluída" : "concluídas" }
        }
    }

    static func filter(of phase: Phase) -> StateFilter? {
        switch phase {
        case .needsYou, .error: return .needsYou
        case .running: return .running
        case .finishedNew, .finishedSeen: return .finished
        case .idle: return nil
        }
    }

    static func counts(_ cards: [Card], isBusy: ((TerminalSession) -> Bool)? = nil) -> [StateFilter: Int] {
        var out: [StateFilter: Int] = [:]
        for c in cards { if let f = filter(of: phase(of: c, isBusy: isBusy)) { out[f, default: 0] += 1 } }
        return out
    }

    /// Com o filtro ligado só ficam os cards do estado; sem filtro, todos.
    static func apply(_ filter: StateFilter?, to cards: [Card], isBusy: ((TerminalSession) -> Bool)? = nil) -> [Card] {
        guard let filter else { return cards }
        return cards.filter { Self.filter(of: phase(of: $0, isBusy: isBusy)) == filter }
    }

    /// A idade de uma conclusão já vista: aos 15 min o card esmaece, aos 30 sai da faixa. Só sai da faixa quem não tem terminal do Filchr
    /// (uma sessão de fora): o terminal vivo nunca some, só esmaece. Sessão que ainda não foi vista, rodando ou pedindo você nunca envelhece.
    enum Age: Equatable { case fresh, faded, hidden }
    static let fadeAfter: TimeInterval = 15 * 60
    static let removeAfter: TimeInterval = 30 * 60

    static func age(of card: Card, now: Date) -> Age {
        guard let s = card.session, phase(of: s) == .finishedSeen else { return .fresh }
        let idle = now.timeIntervalSince(s.updatedAt)
        if idle >= removeAfter, kind(of: card) == .outside { return .hidden }
        return idle >= fadeAfter ? .faded : .fresh
    }

    /// Os cards da faixa: sem os que já saíram por idade (menos o escolhido, que continua à vista), e com o filtro dos contadores.
    static func stripCards(_ cards: [Card], filter: StateFilter?, selected: Selection?, now: Date, isBusy: ((TerminalSession) -> Bool)? = nil) -> [Card] {
        apply(filter, to: cards, isBusy: isBusy).filter { age(of: $0, now: now) != .hidden || $0.selection == selected }
    }

    /// O projeto (da lista) a que o card pertence: a pasta da sessão ou do terminal, ou a mais específica que a contém.
    static func projectPath(of card: Card, among roots: [String]) -> String? {
        guard let dir = card.terminal?.directory ?? card.session?.cwd, !dir.isEmpty else { return nil }
        return ProjectMatch.root(containing: dir, among: roots)
    }

    static func detail(for selection: Selection?, cards: [Card], preferConversation: Bool = false, history: [ConversationSummary] = []) -> Detail {
        if case .history(let id) = selection { return history.first { $0.id == id }.map(Detail.history) ?? .none }
        guard let card = cards.first(where: { $0.selection == selection }) else { return .none }
        if preferConversation, let s = card.session { return .conversation(s) }          // opção dos Ajustes
        if let t = card.terminal { return .terminal(t) }
        if let s = card.session { return .conversation(s) }
        return .none
    }
}

/// Um card de terminal sem agente (um shell comum): o mesmo desenho dos cards de agente, com a bolinha de estado.
struct TerminalCardRow: View {
    @ObservedObject var shell: ShellState
    let terminal: TerminalSession
    let selected: Bool
    let onTap: () -> Void
    @State private var hovering = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let claude = shell.claudeState(of: terminal)          // um Claude que ainda não mandou o primeiro evento: a estrela dele, e não o bloco de terminal
            let busy = claude != nil ? true : terminal.isBusy
            let confirming = shell.confirmingEnd == terminal.id
            let showClose = hovering || confirming
            HStack(spacing: 4) {
              Button(action: onTap) {
                HStack(spacing: 10) {
                    // O bloco `>_` é do terminal comum (reconhece-se de longe); o Claude tem a estrela, com o movimento da pílula.
                    Group {
                        if let claude { ClaudeStateStar(state: claude, size: 16) } else { TerminalTile(phase: busy ? .running : .idle) }
                    }
                    .frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(shell.displayName(terminal)).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                        Text(busy ? (terminal.lastLine.isEmpty ? "rodando" : terminal.lastLine) : "terminal aberto")
                            .font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                }
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain).pointerCursor()
              .accessibilityLabel("Terminal de \((terminal.directory as NSString).lastPathComponent)")
              // A palavra do estado e o ✕ ocupam o MESMO lugar (só a opacidade troca), como nos cards de agente: o ✕ fecha o terminal (com confirmação se há o que perder).
              let phase: FullscreenAgents.Phase = busy ? .running : .idle
              ZStack(alignment: .trailing) {
                Text(phase.label).font(.system(size: Typo.caption, weight: .bold)).textCase(.uppercase).foregroundStyle(FullscreenAgents.railColor(phase)).lineLimit(1).fixedSize()
                    .padding(.trailing, 6).opacity(showClose ? 0 : 1).allowsHitTesting(false)
                CardCloseButton(shell: shell, terminal: terminal, pointer: showClose).opacity(showClose ? 1 : 0).allowsHitTesting(showClose).accessibilityHidden(!showClose)
              }
            }
            .padding(.leading, 12).padding(.trailing, 6).frame(height: 44).frame(maxWidth: .infinity)
            .background(Color.white.opacity(selected ? 0.14 : (hovering ? 0.11 : 0.07)), in: RoundedRectangle(cornerRadius: Radius.card))
            .animation(Hover.ease, value: hovering)
            .overlay(alignment: .leading) { Rectangle().fill(FullscreenAgents.railColor(busy ? .running : .idle)).frame(width: 4).accessibilityHidden(true) }
            .hoverTracking { hovering = $0 }
        }
    }
}

/// O ✕ do card: fecha o terminal. Se há o que perder (um comando rodando, ou um Claude), pede confirmação ali mesmo (✓ encerra, ↩ cancela),
/// com o mesmo estado do ⌘W (`confirmingEnd`).
struct CardCloseButton: View {
    @ObservedObject var shell: ShellState
    let terminal: TerminalSession
    var pointer = true

    var body: some View {
        if shell.confirmingEnd == terminal.id {
            HStack(spacing: 2) {
                IconButton(symbol: "checkmark", tint: .bad, label: "Confirmar: encerrar o terminal") { shell.confirmingEnd = nil; shell.end(terminal) }
                IconButton(symbol: "arrow.uturn.backward", tint: .white.opacity(0.7), label: "Cancelar") { shell.confirmingEnd = nil }
            }
        } else {
            IconButton(symbol: "xmark", tint: .white.opacity(0.7), label: "Fechar o terminal", pointer: pointer) { shell.end(terminal) }          // clique: fecha na hora; só o ⌘W pergunta
        }
    }
}

/// O bloco `>_` de um terminal comum: quadrado, cinza; rodando, um arco azul gira em volta (parado com "reduzir movimento").
struct TerminalTile: View {
    let phase: FullscreenAgents.Phase
    var size: CGFloat = 22
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24).fill(.white.opacity(0.08))
            Text(">_").font(.system(size: size * 0.42, weight: .bold, design: .monospaced)).foregroundStyle(.white.opacity(Ink.secondary))
            switch phase {
            case .running:
                if reduceMotion { Circle().trim(from: 0, to: 0.28).stroke(Color.info, style: StrokeStyle(lineWidth: 2, lineCap: .round)).frame(width: size + 3, height: size + 3).rotationEffect(.degrees(-30)) }
                else {
                    TimelineView(.animation) { ctx in
                        Circle().trim(from: 0, to: 0.28).stroke(Color.info, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: size + 3, height: size + 3).rotationEffect(.degrees(ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
                    }
                }
            case .error: RoundedRectangle(cornerRadius: size * 0.24).stroke(Color.bad, lineWidth: 1.5)
            default: RoundedRectangle(cornerRadius: size * 0.24).stroke(.white.opacity(0.28), lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore).accessibilityLabel(phase == .running ? "Terminal, rodando" : "Terminal")
    }
}

/// O projeto como etiqueta pequena, sob o nome da conversa (corta o nome comprido no meio, sem empurrar o resto).
struct ProjectTag: View {
    let name: String
    var maxWidth: CGFloat = 96          // numa barra estreita o nome comprido encolhe (o meio some) em vez de empurrar o card
    var body: some View {
        Text(name).font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit().foregroundStyle(.white.opacity(Ink.secondary))
            .lineLimit(1).truncationMode(.middle).frame(maxWidth: maxWidth, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
            .accessibilityLabel("Projeto \(name)")
    }
}

/// A etiqueta de uma sessão que roda fora do Filchr: aqui ela é só leitura (a resposta é no terminal onde ela roda).
struct OutsideKindChip: View {
    let tool: String
    var body: some View {
        HStack(spacing: 3) {
            AgentGlyph(kind: AgentKind(tool: tool), size: 9)
            Text("de fora")
        }
            .font(.system(size: Typo.caption, weight: .medium)).monospacedDigit()
            .foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1).fixedSize()
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sessão de fora do Filchr, somente leitura")
    }
}

/// A etiqueta de um terminal comum, no mesmo desenho da etiqueta do agente ("✳ Claude"): é o que diferencia, de relance, um shell de uma conversa com o Claude.
struct TerminalKindChip: View {
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "chevron.right").font(.system(size: 7.5, weight: .bold))
            Text("Terminal")
        }
        .font(.system(size: Typo.caption, weight: .medium)).monospacedDigit()
        .foregroundStyle(.white.opacity(Ink.secondary))
        .padding(.horizontal, 5).padding(.vertical, 1.5)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Terminal")
    }
}
