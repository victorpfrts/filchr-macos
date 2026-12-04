import SwiftUI

// O painel "No seu nome · Azure" por work item (desenho A de 2026-11-25): um bloco por card do board, com os PRs dele como chips.
// O estado de cada PR vira um chip; a cor do bloco segue o pior chip e, havendo problema, uma linha diz o que quebrou.
// Tudo puro (o que aparece e a altura); a tela só desenha.

/// O estado de um PR numa palavra curta, para o chip. A ordem (`rank`) é a gravidade: o menor número vence o bloco.
struct AzureChip: Identifiable, Equatable {
    let id: String
    let label: String            // "#418"
    let text: String             // "✓", "✕ build", "⇄ conflito", "⚠ mudanças", "💬 3", "◔ 1 revisor", "rascunho"
    let level: AzureLine.Level
    let rank: Int                // 0 build/CI ou conflito · 1 mudança pedida · 2 conversas abertas · 3 aguardando revisão · 4 aprovado · 5 rascunho
    let title: String            // a dica: "PR #418 · título"
    let url: URL?
    let short: String            // o que o bloco diz à direita quando este é o pior: "build falhou", "conflito", "mudanças", "conversas"
    let detail: String           // a linha de detalhe (só usada quando é problema, rank 0 a 2)

    static let problemRank = 2
    var isProblem: Bool { rank <= Self.problemRank }

    static func make(_ pr: PullRequestSummary) -> AzureChip {
        let label = "#\(pr.number)", title = "PR #\(pr.number) · \(pr.title)"
        func chip(_ text: String, _ level: AzureLine.Level, _ rank: Int, short: String = "", detail: String = "") -> AzureChip {
            AzureChip(id: pr.id, label: label, text: text, level: level, rank: rank, title: title, url: pr.url, short: short, detail: detail)
        }
        let conversations = pr.openComments == 1 ? "1 conversa aberta" : "\(pr.openComments) conversas abertas"
        if let c = pr.blockingCheck {
            let failed = c.status == .rejected || c.status == .broken
            return chip(failed ? "✕ build" : "✕ CI expirou", .broken, 0, short: failed ? "CI falhou" : "CI expirou", detail: "\(c.name) \(failed ? "falhou" : "expirou")")
        }
        if pr.hasMergeConflicts { return chip("⇄ conflito", .broken, 0, short: "conflito", detail: "conflito com \(pr.targetBranch)") }
        if pr.votes.rejected > 0 || pr.votes.waitingForAuthor > 0 {
            return chip("⚠ mudanças", .needsYou, 1, short: "mudança pedida", detail: pr.openComments > 0 ? "mudança pedida · \(conversations)" : "mudança pedida por quem revisou")
        }
        if pr.openComments > 0 { return chip("💬 \(pr.openComments)", .needsYou, 2, short: "conversas", detail: conversations) }
        if pr.isDraft { return chip("rascunho", .plain, 5) }
        if pr.votes.approved > 0 { return chip("✓", .good, 4) }
        let waiting = pr.votes.noVote
        return chip(waiting == 0 ? "◔ sem revisor" : (waiting == 1 ? "◔ 1 revisor" : "◔ \(waiting) revisores"), .plain, 3)
    }
}

/// A linha de detalhe do pior PR de um bloco.
struct AzureDetail: Equatable {
    let number: String           // "#412"
    let text: String
    let level: AzureLine.Level
    let url: URL?
}

/// Um work item do board com os PRs abertos dele.
struct AzureGroup: Identifiable, Equatable {
    static let chipsRow: CGFloat = 24
    static let detailRow: CGFloat = 22
    static let bottomPad: CGFloat = 4

    let line: AzureLine          // o card, já na cor do bloco e com o motivo à direita
    let chips: [AzureChip]
    let detail: AzureDetail?
    let stage: String            // a etapa do item, que vai à direita dos chips (sem chips, fica na linha do título)
    var id: String { line.id }
    var focused: Bool { line.focused }          // a asa mostrava o aviso desta linha quando a pílula abriu: ela acende
    var height: CGFloat {
        let extra = (chips.isEmpty ? 0 : Self.chipsRow) + (detail == nil ? 0 : Self.detailRow)
        return UnifiedMetrics.azureRow + (extra == 0 ? 0 : extra + Self.bottomPad)
    }

    /// O pior estado entre os PRs (rascunho não conta): vazio se não há PR ou todos estão bem.
    static func worst(_ chips: [AzureChip]) -> AzureChip? { chips.filter { $0.rank < 5 }.min { $0.rank < $1.rank } }
    /// A ordem do bloco na lista: o que tem problema primeiro (build e conflito, depois mudança pedida, depois conversas); sem problema, todos juntos.
    var severity: Int { AzureGroup.worst(chips).flatMap { $0.isProblem ? $0.rank : nil } ?? AzureChip.problemRank + 1 }

    /// Monta o bloco: `base` é a linha do item (como no board), `prs` os PRs abertos dele (já com checks e votos), `marks` os avisos novos do item e dos PRs.
    static func make(base: AzureLine, prs: [PullRequestSummary], marks: [CIAlert], focus: Set<String> = []) -> AzureGroup {
        let chips = prs.sorted { $0.number < $1.number }.map(AzureChip.make)
        let worst = worst(chips)
        let problem = worst.flatMap { $0.isProblem ? $0 : nil }
        let line = AzureLine(id: base.id, kind: base.kind, number: base.number, title: base.title, state: base.state, age: base.age,
                             level: problem?.level ?? base.level, url: base.url, why: problem?.short ?? "", tint: problem == nil ? base.tint : nil,
                             mark: AzureMark.make(marks), card: base.card, focused: marks.contains { focus.contains($0.id) })
        let detail = problem.map { AzureDetail(number: $0.label, text: $0.detail, level: $0.level, url: $0.url) }
        return AzureGroup(line: line, chips: chips, detail: detail, stage: base.state)
    }
}

/// O que deu errado com o Azure inteiro (e não com um PR): a faixa no topo do painel, com os dados antigos esmaecidos embaixo.
enum AzureNotice: Equatable {
    case signedOut
    case notConfigured
    case offline(String)         // "há 12 min": quando foi o último dado bom, ou "sem dados"
    case failing(Int, String)    // erro do servidor (código) e o último dado bom

    var text: String {
        switch self {
        case .signedOut: return "Sem login no Azure · rode az login no terminal"
        case .notConfigured: return "Escolha a organização do Azure nos Ajustes"
        case .offline(let ago): return ago.isEmpty ? "Sem conexão com o Azure" : "Sem conexão · atualizado \(ago)"
        case .failing(let code, let ago): return "Azure com erro \(code)" + (ago.isEmpty ? "" : " · atualizado \(ago)")
        }
    }
    /// Só a sessão expirada tem o que fazer daqui: copiar o comando de login.
    var action: String? { self == .signedOut ? "Copiar comando" : nil }
    var isError: Bool { self == .signedOut }
    var color: Color { isError ? .bad : .ink3 }

    static func make(_ state: CIStore.State?, now: Date) -> AzureNotice? {
        guard case .failed(let error, let previous)? = state else { return nil }
        let ago = previous.map { CIPresentation.age($0.fetchedAt, now: now) } ?? ""
        switch error {
        case .notConfigured: return .notConfigured
        case .signedOut: return .signedOut
        case .network: return .offline(ago)
        case .http(let code): return code == 401 || code == 403 ? .signedOut : .failing(code, ago)
        }
    }
}

/// O acender da linha que a asa mostrava: um contorno na cor da gravidade que some em 1,5 s. Com "reduzir movimento", o contorno fica e some sem animar.
struct FocusPulse: ViewModifier {
    let active: Bool
    let color: Color
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let seconds: Double = 1.5

    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: Radius.control).stroke(color, lineWidth: 1.5).opacity(glow ? 0.9 : 0).allowsHitTesting(false) }
            .onAppear {
                guard active else { return }
                glow = true
                DispatchQueue.main.async {
                    if reduceMotion { DispatchQueue.main.asyncAfter(deadline: .now() + Self.seconds) { glow = false } }
                    else { withAnimation(.easeOut(duration: Self.seconds)) { glow = false } }
                }
            }
    }
}

/// A faixa de falha do módulo.
struct AzureNoticeBar: View {
    let notice: AzureNotice
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: notice.isError ? "exclamationmark.triangle.fill" : "wifi.slash").font(.system(size: 10)).foregroundStyle(notice.color)
            Text(notice.text).font(.system(size: Typo.meta)).foregroundStyle(notice.isError ? Color.ink1 : Color.ink2).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            if let action = notice.action {
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString("az login", forType: .string)
                    withAnimation(Hover.ease) { copied = true }
                } label: {
                    Text(copied ? "copiado" : action).font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(copied ? Color.ok : Color.ink1).fixedSize()
                }
                .buttonStyle(.plain).pointerCursor()
            }
        }
        .padding(.horizontal, 8).frame(height: UnifiedMetrics.azureRow)
        .background(notice.color.opacity(notice.isError ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: Radius.control))
    }
}

/// Um bloco: a linha do card (a mesma de sempre), os chips dos PRs e, com problema, a linha de detalhe.
struct AzureGroupRow: View {
    let group: AzureGroup
    let fallback: () -> Void
    let onSeen: (AzureMark) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            AzureLineRow(line: group.line, showsState: group.chips.isEmpty, fallback: fallback, onSeen: onSeen)
            if !group.chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(group.chips) { AzureChipButton(chip: $0) }
                    Spacer(minLength: 6)
                    if !group.stage.isEmpty {
                        Text(group.stage).font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).lineLimit(1).truncationMode(.tail).frame(maxWidth: 130, alignment: .trailing)
                    }
                }
                .padding(.leading, 18).padding(.trailing, 6).frame(height: AzureGroup.chipsRow)
            }
            if let d = group.detail { AzureDetailRow(detail: d).padding(.leading, 18).padding(.trailing, 6) }
        }
        .frame(height: group.height, alignment: .top)
        .modifier(FocusPulse(active: group.focused, color: group.line.level.color))
    }
}

/// O chip de um PR: o número e o estado, na cor da gravidade. O clique abre o PR no Azure; a dica traz o título.
struct AzureChipButton: View {
    let chip: AzureChip
    @State private var hovering = false

    var body: some View {
        Button { if let url = chip.url { NSWorkspace.shared.open(url) } } label: {
            HStack(spacing: 4) {
                Text(chip.label).foregroundStyle(Color.ink2)
                Text(chip.text).foregroundStyle(chip.level.color)
            }
            .font(.system(size: Typo.meta, design: .monospaced)).lineLimit(1).fixedSize()
            .padding(.horizontal, 7).frame(height: 18)
            .background(chip.level.color.opacity(hovering ? 0.22 : (chip.level == .plain ? 0.08 : 0.14)), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(chip.title).pointerCursor()
        .hoverFill(radius: 6, fill: 0) { hovering = $0 }
    }
}

/// "#412 Testes · LaudoAnexoTests falhou  abrir ↗": o que quebrou no pior PR do bloco, sem abrir o Azure.
struct AzureDetailRow: View {
    let detail: AzureDetail

    var body: some View {
        Button { if let url = detail.url { NSWorkspace.shared.open(url) } } label: {
            HStack(spacing: 6) {
                (Text(detail.number + " ").foregroundStyle(detail.level.color).fontWeight(.semibold) + Text(detail.text).foregroundStyle(Color.ink1))
                    .font(.system(size: Typo.meta)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text("abrir ↗").font(.system(size: Typo.meta)).foregroundStyle(Color.ink3).fixedSize()
            }
            .padding(.horizontal, 8).frame(height: AzureGroup.detailRow)
            .background(detail.level.color.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Abrir o PR no Azure").pointerCursor()
    }
}
