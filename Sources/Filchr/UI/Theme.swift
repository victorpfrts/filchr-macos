import SwiftUI

// MARK: - Tokens de desenho
// Fonte única de tamanho de texto, cinza de texto, raio e espaço. Uma tela nova usa só estes valores.
// Regras: nada de texto abaixo de 10 pt; monoespaçada só para código, comando, caminho, branch e atalho de teclado;
// cor de estado (azul, laranja, verde, vermelho, amarelo) nunca para seleção ou decoração.

/// Tamanhos de texto por papel. Ícones (`Image`) não entram: eles seguem o tamanho do desenho.
enum Typo {
    /// Rótulo de seção, rodapé, legenda.
    static let caption: CGFloat = 10
    /// Tempo, branch, contador, detalhe secundário.
    static let meta: CGFloat = 11
    /// Texto corrido e detalhe principal da linha.
    static let body: CGFloat = 12
    /// Nome da sessão, do projeto, do arquivo na linha.
    static let title: CGFloat = 13
    /// Título de tela e campo de busca.
    static let screen: CGFloat = 15
}

/// Os três cinzas de texto sobre fundo escuro (opacidade do branco). Abaixo do terciário, só o que não precisa ser lido.
enum Ink {
    static let primary: Double = 0.92
    static let secondary: Double = 0.62
    static let tertiary: Double = 0.5
}

/// Raios de canto por papel.
enum Radius {
    /// Botão, chip, campo pequeno.
    static let control: CGFloat = 6
    /// Linha, card, campo de busca.
    static let card: CGFloat = 10
    /// Painel e janela interna.
    static let panel: CGFloat = 14
}

/// Espaçamentos. Usados nas telas novas e nas que mudarem; o resto migra quando for tocado.
enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
}

extension Color {
    static let ink1 = Color.white.opacity(Ink.primary)
    static let ink2 = Color.white.opacity(Ink.secondary)
    static let ink3 = Color.white.opacity(Ink.tertiary)
    /// Fundo de um filtro ou seleção ligada: neutro, nunca cor de estado.
    static let selectedFill = Color.white.opacity(0.16)
}

extension Color {
    /// Laranja do ícone do Claude: cor de "precisa de você".
    static let claude = Color(red: 217 / 255, green: 128 / 255, blue: 95 / 255)
    static let ok = Color(red: 74 / 255, green: 222 / 255, blue: 128 / 255)
    /// Cores da borda piscando: mais escuras e menos saturadas que as do resto, para chamar atenção sem parecer neon.
    static let alertOrange = Color(red: 0.72, green: 0.43, blue: 0.31)
    static let alertGreen = Color(red: 0.40, green: 0.67, blue: 0.48)
    /// Tons escuros de preenchimento da pílula piscando: chamam atenção sem apagar o ícone e os pontos.
    static let flashGreen = Color(red: 0.12, green: 0.48, blue: 0.26)
    static let flashOrange = Color(red: 0.71, green: 0.33, blue: 0.04)
    /// Texto (ex.: "há 1 min") de uma conclusão não vista: um verde mais claro para ler sobre o fundo verde escuro.
    /// Azul suave da luz de atividade na borda: discreto, para não competir com os alertas (laranja e verde).
    static let glowBlue = Color(red: 0.50, green: 0.70, blue: 0.96)
    static let unseenText = Color(red: 0.56, green: 0.82, blue: 0.63)
    static let warn = Color(red: 250 / 255, green: 204 / 255, blue: 21 / 255)
    static let bad = Color(red: 248 / 255, green: 113 / 255, blue: 113 / 255)
    static let info = Color(red: 96 / 255, green: 165 / 255, blue: 250 / 255)
    /// O roxo do calendário: cor só dele, fora das cores de estado (ADR 2026-11-16, decisão 11).
    static let calendar = Color(red: 167 / 255, green: 139 / 255, blue: 250 / 255)

    /// Uso do limite: neutro até o limiar de aviso (85%) e vermelho a partir dele. Uso normal não é alarme: nada de amarelo.
    static let usageNeutral = Color.white.opacity(0.85)
    static func level(_ p: Double) -> Color { p >= SessionStore.tokenThreshold ? .bad : usageNeutral }
}

/// Estrela de 8 pontas (substituta do ícone do Claude).
extension Color {
    /// O laranja da marca mais claro: o ícone do Claude "acende" com ele quando o mouse está em cima.
    static let claudeBright = Color(red: 1.0, green: 0.62, blue: 0.47)
}

struct ClaudeMark: View {
    var size: CGFloat
    var color: Color = .claude
    var body: some View {
        Canvas { ctx, sz in
            let c = CGPoint(x: sz.width / 2, y: sz.height / 2), len = sz.width * 0.375
            var p = Path()
            for deg in stride(from: 0.0, to: 180.0, by: 45.0) {
                let r = deg * .pi / 180, d = CGPoint(x: cos(r) * len, y: sin(r) * len)
                p.move(to: CGPoint(x: c.x - d.x, y: c.y - d.y)); p.addLine(to: CGPoint(x: c.x + d.x, y: c.y + d.y))
            }
            ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: sz.width * 0.108, lineCap: .round))
        }
        .frame(width: size, height: size)
    }
}

/// Topo reto (cola na borda da tela), cantos inferiores arredondados, como o notch real.
struct NotchShape: Shape {
    var radius: CGFloat
    var animatableData: CGFloat { get { radius } set { radius = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: r.minX, y: r.minY))
        p.addLine(to: .init(x: r.maxX, y: r.minY))
        p.addLine(to: .init(x: r.maxX, y: r.maxY - radius))
        p.addQuadCurve(to: .init(x: r.maxX - radius, y: r.maxY), control: .init(x: r.maxX, y: r.maxY))
        p.addLine(to: .init(x: r.minX + radius, y: r.maxY))
        p.addQuadCurve(to: .init(x: r.minX, y: r.maxY - radius), control: .init(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// A forma da pílula: com notch, o topo é reto e cola na borda da tela; flutuando, é uma cápsula de cantos arredondados em volta.
struct PillShape: Shape {
    var radius: CGFloat
    var floating: Bool
    var animatableData: CGFloat { get { radius } set { radius = newValue } }
    func path(in r: CGRect) -> Path {
        floating ? RoundedRectangle(cornerRadius: min(radius, r.height / 2, r.width / 2), style: .continuous).path(in: r) : NotchShape(radius: radius).path(in: r)
    }
}

/// Pulso contínuo (0...1) baseado no relógio; respeita "reduzir movimento".
struct Pulsing<Content: View>: View {
    var period: Double = 1.1
    var low: Double = 0.18
    var high: Double = 1
    var active = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewBuilder var content: () -> Content

    var body: some View {
        if active && !reduceMotion {
            TimelineView(.animation) { ctx in
                let phase = 0.5 + 0.5 * sin(AnimationClock.date(ctx.date).timeIntervalSinceReferenceDate * 2 * .pi / period)
                content().opacity(low + (high - low) * phase)
            }
        } else {
            content()
        }
    }
}

/// Contorno aberto: lados e parte de baixo, sem a linha do topo (o topo cola na borda da tela).
struct NotchOutline: Shape {
    var radius: CGFloat
    var animatableData: CGFloat { get { radius } set { radius = newValue } }
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: .init(x: r.minX, y: r.minY))
        p.addLine(to: .init(x: r.minX, y: r.maxY - radius))
        p.addQuadCurve(to: .init(x: r.minX + radius, y: r.maxY), control: .init(x: r.minX, y: r.maxY))
        p.addLine(to: .init(x: r.maxX - radius, y: r.maxY))
        p.addQuadCurve(to: .init(x: r.maxX, y: r.maxY - radius), control: .init(x: r.maxX, y: r.maxY))
        p.addLine(to: .init(x: r.maxX, y: r.minY))
        return p
    }
}

/// A pílula inteira pisca: o fundo preto vai a um tom escuro do aviso e volta.
/// `.once`: duas piscadas e para (tarefa concluída). `.loop`: pulsa até você responder (precisa de você).
/// Com "reduzir movimento" ligado, fica num tom fixo em vez de piscar.
struct PillFlash: View {
    enum Kind { case once, loop }
    var kind: Kind
    var color: Color
    static let blinks = 2
    static let riseSeconds = 0.35, fallSeconds = 0.4

    /// A sequência da piscada: acende, apaga, acende, apaga… (pura, para testar). Cada passo diz para onde ir e em quanto tempo.
    static func steps(blinks: Int = PillFlash.blinks) -> [(on: Bool, seconds: Double)] {
        (0..<max(blinks, 1)).flatMap { _ in [(true, riseSeconds), (false, fallSeconds)] }
    }
    static var totalSeconds: Double { steps().reduce(0) { $0 + $1.seconds } }

    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion { color.opacity(0.7) }
            else if kind == .loop { Pulsing(period: 1.5, low: 0, high: 1) { color } }
            else { color.opacity(on ? 1 : 0).onAppear { run(Self.steps()[...]) } }
        }
        .allowsHitTesting(false)
    }

    private func run(_ steps: ArraySlice<(on: Bool, seconds: Double)>) {
        guard let step = steps.first else { return }
        withAnimation(.easeInOut(duration: step.seconds)) { on = step.on }
        DispatchQueue.main.asyncAfter(deadline: .now() + step.seconds) { run(steps.dropFirst()) }
    }
}

struct Ring: View {
    var value: Double
    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.16), lineWidth: 2.6)
            Circle().trim(from: 0, to: min(max(value, 0), 1))
                .stroke(Color.level(value), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 14, height: 14)
    }
}

/// Botão de texto: a ação principal de uma linha quando não cabe um ícone ("Abrir terminal"). `prominent` = fundo claro.
struct TextActionButton: View {
    var title: String
    var prominent = false
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: Typo.meta, weight: .semibold))
                .foregroundStyle(prominent ? Color.black : .white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(prominent ? Color.white : Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: Radius.card))
                .contentShape(Rectangle())
                .fixedSize()          // o nome do botão nunca vira "Di…": quem cede espaço é o texto ao lado
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .accessibilityLabel(title)
    }
}

/// Botão redondo só com ícone (a área clicável é maior que o desenho).
struct IconButton: View {
    var symbol: String
    var tint: Color
    var label: String
    var pointer = true          // false: o botão está escondido (só ocupa o lugar) e não deve mostrar a mãozinha
    var flat = false            // sem o círculo: ação secundária (cabeçalho do notch novo), em cinza, que acende com o mouse em cima
    var action: () -> Void
    @State private var hovering = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: flat ? 12 : 10, weight: flat ? .medium : .heavy))
                .foregroundStyle(flat ? (hovering ? Color.ink1 : Color.ink3) : tint)
                .frame(width: 22, height: 22)
                .background(flat ? Color.white.opacity(hovering ? 0.1 : 0) : tint.opacity(0.2), in: flat ? AnyShape(RoundedRectangle(cornerRadius: Radius.control)) : AnyShape(Circle()))
                .padding(3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTracking(pointer: pointer) { hovering = $0 }
        .animation(Hover.ease, value: hovering)
        .accessibilityLabel(label)      // sem .help: o tooltip do macOS reseta o cursor para a seta enquanto aparece, e a mãozinha piscava
    }
}

// MARK: - Hover
// As três formas de reagir ao mouse (desenho aprovado em 2026-11-16): linha (fundo), botão de ícone (ícone acende com um quadradinho)
// e texto que leva a outro lugar (só o texto acende). Sempre com a mão e a mesma transição curta.
enum Hover {
    static let ease = Animation.easeOut(duration: 0.12)
    static let rowFill = 0.07
    static let iconFill = 0.12
}

/// Linha clicável: fundo branco suave em toda a linha com o mouse em cima. `onChange` avisa quem precisa saber (ex.: o fio entre linhas).
struct HoverFill: ViewModifier {
    var radius: CGFloat = Radius.control
    var fill: Double = Hover.rowFill
    var onChange: (Bool) -> Void = { _ in }
    @State private var on = false
    func body(content: Content) -> some View {
        content
            .background(Color.white.opacity(on ? fill : 0), in: RoundedRectangle(cornerRadius: radius))
            .hoverTracking(pointer: true) { on = $0; onChange($0) }
            .animation(Hover.ease, value: on)
    }
}

extension View {
    func hoverFill(radius: CGFloat = Radius.control, fill: Double = Hover.rowFill, onChange: @escaping (Bool) -> Void = { _ in }) -> some View {
        modifier(HoverFill(radius: radius, fill: fill, onChange: onChange))
    }
}

/// Botão de ícone pequeno (▶, ⏭, terminal no chip…): cinza que acende para branco, com um quadradinho de fundo.
struct HoverGlyphButton: View {
    let symbol: String
    var size: CGFloat = 10
    var frame: CGFloat = 20
    var tint: Color = .ink2
    let label: String
    let action: () -> Void
    @State private var on = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size)).foregroundStyle(on ? Color.ink1 : tint)
                .frame(width: frame, height: frame)
                .background(Color.white.opacity(on ? Hover.iconFill : 0), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTracking(pointer: true) { on = $0 }
        .animation(Hover.ease, value: on)
        .accessibilityLabel(label)
    }
}

/// Texto que leva a outro lugar ("ver todos ↗"): só o texto acende.
struct HoverLink: View {
    let text: String
    var size: CGFloat = Typo.meta
    let action: () -> Void
    @State private var on = false
    var body: some View {
        Button(action: action) {
            Text(text).font(.system(size: size)).foregroundStyle(on ? Color.ink1 : Color.ink3).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTracking(pointer: true) { on = $0 }
        .animation(Hover.ease, value: on)
    }
}

/// Uma dica de atalho: a tecla um tom acima da palavra, os dois pequenos e sem moldura (a dica não pode pesar mais que a lista).
struct KeyHint: View {
    let keys: String
    let what: String
    init(_ keys: String, _ what: String) { self.keys = keys; self.what = what }
    var body: some View {
        (Text(keys).foregroundStyle(Color.ink2) + Text(" " + what).foregroundStyle(Color.ink3))
            .font(.system(size: Typo.caption)).lineLimit(1).fixedSize()
    }
}

/// Engrenagem que abre a janela de Ajustes. Só aparece nos estados abertos (lista e conversa).
struct SettingsGearButton: View {
    let store: SessionStore
    var flat = false
    var body: some View {
        IconButton(symbol: flat ? "gearshape" : "gearshape.fill", tint: .white.opacity(0.75), label: "Ajustes", flat: flat) {
            SettingsWindowController.shared.show(prefs: .shared, store: store)
        }
    }
}

/// Selo com o número de conclusões não vistas, no canto do ícone da pílula fechada (como o de uma notificação).
struct UnseenBadge: View {
    let count: Int
    var body: some View {
        Text("\(min(count, 9))\(count > 9 ? "+" : "")")
            .font(.system(size: Typo.caption, weight: .bold, design: .rounded)).foregroundStyle(Color(red: 0.02, green: 0.09, blue: 0.04))
            .padding(.horizontal, 3.5).frame(minWidth: 13, minHeight: 13)
            .background(Color.alertGreen, in: Capsule())
            .overlay(Capsule().stroke(.black, lineWidth: 1.5))
            .accessibilityLabel("\(count) concluídas que você ainda não viu")
    }
}

/// O movimento de cada fase, como funções do tempo (puras, para testar). Pensando = orgânico e lento; ferramenta = mecânico e rápido.
enum ActivityMotion {
    static let breathPeriod = 1.8, spinPeriod = 2.2
    static func glowPeriod(_ p: AgentPhase) -> Double { p == .tool ? 1.2 : 2.6 }

    /// Graus de rotação da estrela: gira só ao rodar uma ferramenta.
    static func starRotation(_ p: AgentPhase, t: Double) -> Double {
        p == .tool ? (t.truncatingRemainder(dividingBy: spinPeriod) / spinPeriod) * 360 : 0
    }

    /// "Respirar" da estrela: só ao pensar.
    static func starBreath(_ p: AgentPhase, t: Double) -> (opacity: Double, scale: Double) {
        guard p == .thinking else { return (1, 1) }
        let s = 0.5 + 0.5 * sin(2 * .pi * t / breathPeriod)
        return (0.55 + 0.45 * s, 0.9 + 0.18 * s)
    }

    static let dotPeriod = 1.8, ringPeriod = 0.9, shimmerPeriod = 1.8

    /// Opacidade do ponto da lista: respira ao pensar.
    static func dotOpacity(_ p: AgentPhase, t: Double) -> Double {
        guard p == .thinking else { return 1 }
        return 0.4 + 0.6 * (0.5 + 0.5 * sin(2 * .pi * t / dotPeriod))
    }

    /// Graus do anel que gira ao redor do ponto quando roda uma ferramenta.
    static func ringRotation(_ p: AgentPhase, t: Double) -> Double {
        p == .tool ? (t.truncatingRemainder(dividingBy: ringPeriod) / ringPeriod) * 360 : 0
    }

    /// Posição (x, de -1 a 1) por onde passa a faixa clara do texto "Pensando…".
    static func shimmerStart(t: Double) -> Double { -1 + 2 * (t.truncatingRemainder(dividingBy: shimmerPeriod) / shimmerPeriod) }

    /// Progresso 0...1 do brilho percorrendo a borda.
    static func glowProgress(_ p: AgentPhase, t: Double) -> Double {
        guard p != .idle else { return 0 }
        let period = glowPeriod(p)
        return t.truncatingRemainder(dividingBy: period) / period
    }
}

/// Estrela do Claude que reflete a atividade: quieta parada, respira pensando, gira rodando uma ferramenta.
/// Com "Reduzir movimento" no macOS não anima: o estado passa a ser dado pela cor (azul).
struct AnimatedStar: View {
    let size: CGFloat
    let phase: AgentPhase
    var color: Color = .claude
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if phase == .idle {
            ClaudeMark(size: size, color: color)
        } else if reduceMotion {
            ClaudeMark(size: size, color: .info)
        } else {
            TimelineView(.animation) { ctx in
                let t = AnimationClock.date(ctx.date).timeIntervalSinceReferenceDate
                let b = ActivityMotion.starBreath(phase, t: t)
                ClaudeMark(size: size, color: color)
                    .rotationEffect(.degrees(ActivityMotion.starRotation(phase, t: t)))
                    .scaleEffect(b.scale).opacity(b.opacity)
            }
        }
    }
}

/// Luz azul suave correndo pela borda de baixo enquanto algo trabalha (mais rápida ao rodar uma ferramenta).
struct ActivityGlow: View {
    let phase: AgentPhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(.white.opacity(0.06)).frame(height: 2)
                if reduceMotion {
                    Rectangle().fill(Color.glowBlue.opacity(0.5)).frame(height: 2)
                } else {
                    TimelineView(.animation) { ctx in
                        let p = ActivityMotion.glowProgress(phase, t: AnimationClock.date(ctx.date).timeIntervalSinceReferenceDate)
                        Rectangle()
                            .fill(LinearGradient(colors: [.clear, .glowBlue, .clear], startPoint: .leading, endPoint: .trailing))
                            .frame(width: w * 0.45, height: 2)
                            .offset(x: (-0.45 + 1.45 * p) * w)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .allowsHitTesting(false)
    }
}

/// Ponto de status da linha em atividade: respira ao pensar; ganha um anel girando ao rodar uma ferramenta.
struct ActivityDot: View {
    let phase: AgentPhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion || phase == .idle {
            Circle().fill(Color.info).frame(width: 8, height: 8)
        } else {
            TimelineView(.animation) { ctx in
                let t = AnimationClock.date(ctx.date).timeIntervalSinceReferenceDate
                ZStack {
                    Circle().fill(Color.info).frame(width: phase == .tool ? 6 : 8, height: phase == .tool ? 6 : 8)
                        .opacity(ActivityMotion.dotOpacity(phase, t: t))
                    if phase == .tool {
                        Circle().trim(from: 0, to: 0.7).stroke(Color.info, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: 13, height: 13)
                            .rotationEffect(.degrees(ActivityMotion.ringRotation(phase, t: t)))
                    }
                }
                .frame(width: 14, height: 14)
            }
            .frame(width: 14, height: 14)
        }
    }
}

/// "Pensando…" com uma faixa clara correndo pelo texto. Sem movimento (acessibilidade): texto claro fixo.
struct ShimmerText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Text(text).foregroundStyle(.white.opacity(Ink.primary))
        } else {
            TimelineView(.animation) { ctx in
                let x = ActivityMotion.shimmerStart(t: AnimationClock.date(ctx.date).timeIntervalSinceReferenceDate)
                Text(text).foregroundStyle(LinearGradient(
                    stops: [.init(color: .white.opacity(0.4), location: 0), .init(color: .white, location: 0.5), .init(color: .white.opacity(0.4), location: 1)],
                    startPoint: UnitPoint(x: x, y: 0.5), endPoint: UnitPoint(x: x + 1, y: 0.5)))
            }
        }
    }
}

/// Ferramenta em execução, numa frase: "Rodando `swift test`", "Editando `Risk.swift`". Só o comando ou o caminho vai em monoespaçada.
struct ToolChip: View {
    let name: String
    let command: String
    var body: some View {
        let target = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let verb = Text(Self.verb(name) + (target.isEmpty ? "" : " "))
        (target.isEmpty ? verb : verb + Text(Self.shortTarget(name, target)).font(.system(size: Typo.meta, design: .monospaced)))
            .lineLimit(1).truncationMode(.tail)
    }

    /// O verbo de cada ferramenta do Claude; ferramenta desconhecida (MCP, nova) mostra o próprio nome.
    static func verb(_ tool: String) -> String {
        switch tool {
        case "Bash", "BashOutput": return "Rodando"
        case "Edit", "MultiEdit", "NotebookEdit": return "Editando"
        case "Write": return "Escrevendo"
        case "Read": return "Lendo"
        case "Grep", "Glob": return "Buscando"
        case "WebFetch", "WebSearch": return "Pesquisando"
        case "Task", "Agent": return "Delegando"
        case "TodoWrite": return "Planejando"
        default: return tool
        }
    }

    /// Para arquivo, basta o nome (o projeto já está na linha); comando vai inteiro.
    static func shortTarget(_ tool: String, _ target: String) -> String {
        switch tool {
        case "Edit", "MultiEdit", "NotebookEdit", "Write", "Read": return (target as NSString).lastPathComponent
        default: return target
        }
    }
}

/// O relógio das animações contínuas (pulso, giro, brilho na borda). Só os testes de captura o congelam, para a imagem sair igual em toda execução
/// (sem isto o brilho do anel e da barra mudava a cada rodada e o portão de capturas ficava sempre vermelho).
enum AnimationClock {
    nonisolated(unsafe) static var frozen: Date?
    static func date(_ real: Date) -> Date { frozen ?? real }
}
