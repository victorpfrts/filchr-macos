import SwiftUI

extension UIState {
    /// Laranja = precisa de você (a mesma do ícone do Claude até aqui), azul = trabalhando, verde = concluído, vermelho = erro.
    var color: Color {
        switch self {
        case .needsYou: return .claude
        case .working: return .info
        case .done: return .ok
        case .error: return .bad
        }
    }
}

/// O ícone de um estado: cor e forma. O de "trabalhando" gira, e fica parado com "reduzir movimento".
struct StateIcon: View {
    let state: UIState
    var size: CGFloat = 16
    /// "Trabalhando" gira; com `animated: false` (sessão parada) o arco fica quieto.
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if state == .working && animated && !reduceMotion {
                TimelineView(.animation) { ctx in
                    Canvas { c, s in Self.draw(.working, in: &c, size: s, angle: AnimationClock.date(ctx.date).timeIntervalSinceReferenceDate * 360 / 1.4) }
                }
            } else {
                Canvas { c, s in Self.draw(state, in: &c, size: s, angle: 0) }
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(state.label)
    }

    /// Desenho em coordenadas de 16 x 16, escalado para o tamanho pedido.
    static func draw(_ state: UIState, in ctx: inout GraphicsContext, size: CGSize, angle: Double) {
        let k = min(size.width, size.height) / 16
        ctx.scaleBy(x: k, y: k)
        let color = state.color, dark = Color(red: 0.10, green: 0.06, blue: 0.04)
        switch state {
        case .needsYou:
            ctx.fill(Path(ellipseIn: CGRect(x: 1, y: 1, width: 14, height: 14)), with: .color(color))
            var bar = Path(); bar.move(to: CGPoint(x: 8, y: 4)); bar.addLine(to: CGPoint(x: 8, y: 9))
            ctx.stroke(bar, with: .color(dark), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: 7, y: 10.4, width: 2, height: 2)), with: .color(dark))
        case .working:
            ctx.stroke(Path(ellipseIn: CGRect(x: 2, y: 2, width: 12, height: 12)), with: .color(color.opacity(0.28)), lineWidth: 2)
            ctx.translateBy(x: 8, y: 8); ctx.rotate(by: .degrees(angle)); ctx.translateBy(x: -8, y: -8)
            var arc = Path(); arc.addArc(center: CGPoint(x: 8, y: 8), radius: 6, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
            ctx.stroke(arc, with: .color(color), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        case .done:
            ctx.stroke(Path(ellipseIn: CGRect(x: 1.6, y: 1.6, width: 12.8, height: 12.8)), with: .color(color), lineWidth: 1.6)
            var tick = Path(); tick.move(to: CGPoint(x: 5, y: 8.2)); tick.addLine(to: CGPoint(x: 7.2, y: 10.4)); tick.addLine(to: CGPoint(x: 11, y: 6))
            ctx.stroke(tick, with: .color(color), style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
        case .error:
            ctx.fill(Path(roundedRect: CGRect(x: 1.5, y: 1.5, width: 13, height: 13), cornerRadius: Radius.control), with: .color(color))
            var x = Path(); x.move(to: CGPoint(x: 5.5, y: 5.5)); x.addLine(to: CGPoint(x: 10.5, y: 10.5)); x.move(to: CGPoint(x: 10.5, y: 5.5)); x.addLine(to: CGPoint(x: 5.5, y: 10.5))
            ctx.stroke(x, with: .color(Color(red: 0.10, green: 0.04, blue: 0.04)), style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
        }
    }
}
