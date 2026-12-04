import SwiftUI

/// Glifo neutro de um agente (provisório: a identidade final de cada um deve seguir as regras de marca da empresa).
struct AgentGlyph: View {
    let kind: AgentKind
    var size: CGFloat = 10
    var color: Color = .white.opacity(0.6)

    var body: some View {
        switch kind {
        case .claude: ClaudeMark(size: size, color: color)
        case .codex:
            Canvas { c, s in
                let k = s.width / 16
                var p = Path()
                p.move(to: CGPoint(x: 5.5 * k, y: 4.5 * k)); p.addLine(to: CGPoint(x: 2 * k, y: 8 * k)); p.addLine(to: CGPoint(x: 5.5 * k, y: 11.5 * k))
                p.move(to: CGPoint(x: 10.5 * k, y: 4.5 * k)); p.addLine(to: CGPoint(x: 14 * k, y: 8 * k)); p.addLine(to: CGPoint(x: 10.5 * k, y: 11.5 * k))
                c.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: 1.5 * k, lineCap: .round, lineJoin: .round))
            }.frame(width: size, height: size)
        case .gemini:
            Canvas { c, s in
                let k = s.width / 16
                var p = Path()
                p.move(to: CGPoint(x: 8 * k, y: 1.5 * k))
                p.addQuadCurve(to: CGPoint(x: 14.5 * k, y: 8 * k), control: CGPoint(x: 8.6 * k, y: 7.4 * k))
                p.addQuadCurve(to: CGPoint(x: 8 * k, y: 14.5 * k), control: CGPoint(x: 8.6 * k, y: 8.6 * k))
                p.addQuadCurve(to: CGPoint(x: 1.5 * k, y: 8 * k), control: CGPoint(x: 7.4 * k, y: 8.6 * k))
                p.addQuadCurve(to: CGPoint(x: 8 * k, y: 1.5 * k), control: CGPoint(x: 7.4 * k, y: 7.4 * k))
                c.fill(p, with: .color(color))
            }.frame(width: size, height: size)
        case .other: Image(systemName: "terminal").font(.system(size: size * 0.9)).foregroundStyle(color)
        }
    }
}

/// Etiqueta cinza com o agente de uma sessão ou de um pedido. Identifica quem, sem usar cor de estado.
struct AgentChip: View {
    let tool: String
    var body: some View {
        let kind = AgentKind(tool: tool)
        HStack(spacing: 3) {
            AgentGlyph(kind: kind, size: 9)
            Text(kind.shortName)
        }
        .font(.system(size: Typo.caption, weight: .medium)).monospacedDigit()
        .foregroundStyle(.white.opacity(Ink.secondary))
        .lineLimit(1).fixedSize()          // a tag nunca quebra nem encolhe: num card estreito quem cede é o nome do projeto
        .padding(.horizontal, 5).padding(.vertical, 1.5)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.shortName)
    }
}
