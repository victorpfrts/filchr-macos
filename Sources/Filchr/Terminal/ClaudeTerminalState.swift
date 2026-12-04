import SwiftUI

/// O estado de um terminal que roda o Claude, para mostrar na estrela dos chips e das linhas de projeto.
/// Vem da sessão do Claude (os mesmos eventos que alimentam a aba Agentes), ligada ao terminal pelo processo.
enum ClaudeTerminalState: Equatable {
    case starting            // o terminal abriu e o primeiro evento do Claude ainda não chegou
    case idle                // parado, esperando o seu próximo pedido
    case working(AgentPhase) // pensando (a estrela respira) ou rodando uma ferramenta (a estrela gira)
    case waiting             // pede aprovação: precisa de você
    case done                // acabou de concluir
    case error

    /// Por quanto tempo o "concluído" fica verde antes de voltar ao neutro (como a lista de Agentes faz com os concluídos).
    static let doneWindow: TimeInterval = 120
    /// Sem nenhum evento depois disto, o terminal deixa de ser "iniciando" e vira "parado" (a sessão pode ter sido dispensada).
    static let startingWindow: TimeInterval = 30

    static func derive(session: AgentSession?, terminalAge: TimeInterval, now: Date) -> ClaudeTerminalState {
        guard let s = session else { return terminalAge < startingWindow ? .starting : .idle }
        switch s.status {
        case .working: return .working(s.phase)
        case .waitingApproval: return .waiting
        case .error: return .error
        case .done: return now.timeIntervalSince(s.updatedAt) < doneWindow ? .done : .idle
        }
    }

    /// Qual aparece quando há vários terminais na mesma pasta: o que mais precisa de você.
    var urgency: Int {
        switch self {
        case .waiting: return 5
        case .error: return 4
        case .working: return 3
        case .done: return 2
        case .idle: return 1
        case .starting: return 0
        }
    }

    /// O filete de 2 px no topo do terminal: só quando o estado diz algo (parado e iniciando não desenham nada).
    var showsStripe: Bool {
        switch self {
        case .waiting, .working, .done, .error: return true
        case .idle, .starting: return false
        }
    }

    /// A cor do estado, para o texto que acompanha a estrela (a etiqueta "Claude" do cabeçalho): a mesma da estrela, e não sempre o laranja da marca.
    var tint: Color {
        switch self {
        case .starting: return .white.opacity(0.5)
        case .idle: return .white.opacity(0.65)
        case .working: return .info
        case .waiting: return .claude
        case .done: return .ok
        case .error: return .bad
        }
    }

    var label: String {
        switch self {
        case .starting: return "iniciando"
        case .idle: return "parado"
        case .working(let p): return p == .tool ? "rodando uma ferramenta" : "pensando"
        case .waiting: return "esperando você"
        case .done: return "concluído"
        case .error: return "erro"
        }
    }

    static func mostUrgent(_ states: [ClaudeTerminalState]) -> ClaudeTerminalState? { states.max { $0.urgency < $1.urgency } }
}

/// A estrela do Claude como indicador. A FORMA diz "é um Claude"; a cor e o movimento dizem o estado:
/// pensando respira e girando (ferramenta) é o movimento da pílula fechada; "esperando você" é o único que pulsa forte.
struct ClaudeStateStar: View {
    let state: ClaudeTerminalState
    var size: CGFloat = 14
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var flash = false           // o concluído pulsa uma vez quando a sessão ACABA de concluir (abrir a pílula não repete)

    var body: some View {
        ZStack {
            star
            badge
        }
        .frame(width: size + 4, height: size + 4)
        .onChange(of: state) { old, new in
            guard case .done = new, old != new, !reduceMotion else { return }
            flash = true
            DispatchQueue.main.async { withAnimation(.easeOut(duration: 0.8)) { flash = false } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Claude \(state.label)")
    }

    @ViewBuilder private var star: some View {
        switch state {
        case .starting: ClaudeMark(size: size, color: .white.opacity(0.28))
        case .idle: ClaudeMark(size: size, color: .white.opacity(0.45))
        case .working(let phase): AnimatedStar(size: size, phase: phase, color: .info)
        case .waiting:
            if reduceMotion { ClaudeMark(size: size, color: .claude) } else {
                TimelineView(.animation) { ctx in
                    let s = 0.5 + 0.5 * sin(2 * .pi * ctx.date.timeIntervalSinceReferenceDate / 1.1)
                    ClaudeMark(size: size, color: .claude).scaleEffect(1 + 0.28 * s).opacity(1 - 0.4 * s)
                }
            }
        case .done:
            ClaudeMark(size: size, color: .ok)
                .scaleEffect(flash ? 1.25 : 1)          // dentro da própria moldura: não invade o texto ao lado
        case .error: ClaudeMark(size: size, color: .bad)
        }
    }

    /// Reforço que não depende da cor: ponto laranja = pede você; ✓ = concluído.
    @ViewBuilder private var badge: some View {
        switch state {
        case .waiting:
            Circle().fill(Color.claude).frame(width: 6, height: 6).overlay(Circle().stroke(.black, lineWidth: 1.2))
                .offset(x: size / 2 - 1, y: -size / 2 + 1)
        case .done:
            Image(systemName: "checkmark").font(.system(size: 5.5, weight: .black)).foregroundStyle(.black)
                .frame(width: 8, height: 8).background(Color.ok, in: Circle()).overlay(Circle().stroke(.black, lineWidth: 1))
                .offset(x: size / 2 - 1, y: size / 2 - 1)
        default: EmptyView()
        }
    }
}


/// O filete de estado no topo do terminal. A cor segue a estrela; só o "esperando você" pulsa, devagar (parado com "reduzir movimento").
/// Observa a loja de sessões (os eventos do Claude chegam por ela) e relê a cada segundo (o "concluído" expira com o tempo):
/// sem isso o filete só mudava quando a tela era refeita por outro motivo, por exemplo ao sair do terminal e voltar.
struct TerminalStateStripe: View {
    @ObservedObject var shell: ShellState
    @ObservedObject var store: SessionStore
    let session: TerminalSession

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let st = shell.claudeState(of: session, now: ctx.date), st.showsStripe {
                StripeBar(color: color(st), pulses: st == .waiting).id(st.label)
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func color(_ st: ClaudeTerminalState) -> Color {
        switch st {
        case .waiting: return .claude
        case .working: return .info
        case .done: return .ok
        default: return .bad
        }
    }
}

private struct StripeBar: View {
    let color: Color
    let pulses: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Rectangle().fill(color).frame(height: 2)
            .opacity(pulses && !reduceMotion && dim ? 0.35 : 1)
            .onAppear {
                guard pulses, !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}
