import SwiftUI

/// O que o Edit ou o Write vai gravar, em poucas linhas de diff sob o cartão do pedido. Só leitura: aprovar ou negar continua no cartão.
struct MiniDiffPreview: View {
    let path: String
    let rendered: ApprovalPreview.Rendered

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text").font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                Text((path as NSString).lastPathComponent).font(.system(size: Typo.caption, weight: .semibold, design: .monospaced)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(1)
                Spacer(minLength: 4)
                if rendered.added > 0 { Text("+\(rendered.added)").foregroundStyle(Color.ok) }
                if rendered.removed > 0 { Text("−\(rendered.removed)").foregroundStyle(Color.bad) }
            }
            .font(.system(size: Typo.caption, weight: .semibold, design: .monospaced))
            .frame(height: NotchLayout.previewLine)
            ForEach(Array(rendered.lines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 5) {
                    Text(marker(line.kind)).foregroundStyle(color(line.kind)).frame(width: 8)
                    Text(line.text.isEmpty ? " " : line.text).foregroundStyle(line.kind == .context ? .white.opacity(Ink.tertiary) : .white.opacity(Ink.primary)).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.system(size: Typo.caption, design: .monospaced))
                .frame(height: NotchLayout.previewLine)
                .background(color(line.kind).opacity(line.kind == .context ? 0 : 0.13))
            }
            if rendered.hidden > 0 || rendered.omittedPieces > 0 {
                Text(more).font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.tertiary)).frame(height: NotchLayout.previewLine)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: Radius.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Prévia da mudança em \((path as NSString).lastPathComponent): \(rendered.added) linhas adicionadas, \(rendered.removed) removidas")
    }

    private var more: String {
        var parts: [String] = []
        if rendered.hidden > 0 { parts.append("+\(rendered.hidden) linhas") }
        if rendered.omittedPieces > 0 { parts.append("+\(rendered.omittedPieces) edições") }
        return parts.joined(separator: " · ")
    }

    private func marker(_ k: DiffLineKind) -> String { k == .added ? "+" : k == .removed ? "−" : " " }
    private func color(_ k: DiffLineKind) -> Color { k == .added ? .ok : k == .removed ? .bad : .white }
}

/// "3/7" com uma barra fina: quantas tarefas da lista do Claude já foram feitas. Concluída fica verde.
struct TodoChip: View {
    let todo: TodoProgress

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: todo.isComplete ? "checkmark" : "checklist").font(.system(size: 8, weight: .bold))
            Text(todo.label).font(.system(size: Typo.caption, weight: .semibold)).monospacedDigit()
            Capsule().fill(.white.opacity(0.15)).frame(width: 22, height: 3)
                .overlay(alignment: .leading) { Capsule().fill(tint).frame(width: 22 * todo.fraction, height: 3) }
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5).padding(.vertical, 1.5)
        .background(tint.opacity(0.14), in: Capsule())
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tarefas do Claude: \(todo.done) de \(todo.total)" + (todo.current.isEmpty ? "" : ", agora: \(todo.current)"))
    }

    private var tint: Color { todo.isComplete ? .ok : .info }
}
