import SwiftUI

/// O diff de um arquivo, só para ler: cabeçalho (voltar, caminho, +/−) e as linhas com número e cor. Serve a pílula e a tela cheia.
struct DiffView: View {
    @ObservedObject var store: ChangesStore
    let target: DiffTarget
    let backLabel: String
    let onBack: () -> Void
    /// A revisão com comentários deste repositório (nil: o diff é só para ler).
    var review: ReviewSession? = nil

    var body: some View {
        VStack(spacing: 8) {
            header
            content
            if let review { ReviewTray(review: review) }
        }
    }

    // MARK: cabeçalho

    private var header: some View {
        HStack(spacing: 8) {
            IconButton(symbol: "chevron.left", tint: .white.opacity(0.75), label: backLabel, action: onBack)
            Text(title).font(.system(size: Typo.body, weight: .semibold, design: .monospaced)).foregroundStyle(.white).lineLimit(1).truncationMode(.head)
            if target.range != nil {
                Text("sessão").font(.system(size: Typo.caption, weight: .medium)).monospacedDigit().foregroundStyle(.white.opacity(Ink.secondary))
                    .padding(.horizontal, 6).padding(.vertical, 1.5).background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
            }
            Spacer(minLength: 6)
            if case .ready(let f) = store.diff, !f.isBinary, f.added + f.removed > 0 {
                HStack(spacing: 6) {
                    Text("+\(f.added)").foregroundStyle(Color.ok)
                    Text("−\(f.removed)").foregroundStyle(Color.bad)
                }
                .font(.system(size: Typo.meta, weight: .semibold)).monospacedDigit()
            } else if target.untracked {
                Text("novo").font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
            }
        }
    }

    private var title: String {
        if case .ready(let f) = store.diff { return DiffPresentation.title(for: f) }
        return target.path
    }

    // MARK: corpo

    @ViewBuilder private var content: some View {
        switch store.diff {
        case .idle, .loading:
            message("Carregando…", detail: nil, retry: false)
        case .failed(let why):
            message("Não foi possível ler este diff.", detail: why, retry: true)
        case .tooLarge:
            message("Diff grande demais para mostrar aqui.", detail: "O git devolveu mais de \(DiffLimits.maxOutputBytes / 1_000_000) MB para este arquivo.", retry: false)
        case .folder(let n, let more):
            message("Pasta nova, fora do git.", detail: more ? "Mais de \(n.formatted(.number.locale(Locale(identifier: "pt_BR")))) arquivos dentro." : (n == 1 ? "1 arquivo dentro." : "\(n.formatted(.number.locale(Locale(identifier: "pt_BR")))) arquivos dentro."), retry: false)
        case .ready(let f):
            if let notice = DiffPresentation.notice(for: f), f.isBinary || f.hasNoLines {
                message(notice, detail: nil, retry: false)
            } else {
                lines(f)
            }
        }
    }

    private func message(_ text: String, detail: String?, retry: Bool) -> some View {
        VStack(spacing: 6) {
            Text(text).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.secondary)).multilineTextAlignment(.center)
            if let detail { Text(detail).font(.system(size: Typo.meta)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary)).multilineTextAlignment(.center).lineLimit(3) }
            if retry {
                Button("Tentar de novo") { store.openDiff(target) }.buttonStyle(.plain).pointerCursor()
                    .font(.system(size: Typo.meta, weight: .medium)).foregroundStyle(.white).padding(.horizontal, 10).frame(height: 24)
                    .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private func lines(_ f: FileDiff) -> some View { DiffLinesView(file: f, review: review ?? .inactive) }
}

/// As linhas de um diff (números, +/−, cores), com rolagem nos dois sentidos. Serve ao diff do git e à comparação do conflito.
struct DiffLinesView: View {
    let file: FileDiff
    /// Com uma revisão ativa, o número da linha vira botão de comentar e os comentários aparecem sob as linhas.
    @ObservedObject var review: ReviewSession = .inactive
    private var commentable: Bool { review.isActive }

    private static let numberWidth: CGFloat = 36
    private static let markWidth: CGFloat = 14

    /// Cabeçalhos de bloco e linhas numa lista só, cada item com id único (um ForEach dentro do outro deixava linhas sem desenhar).
    private enum Entry: Identifiable {
        case header(Int, String)
        case line(Int, DiffLine)
        case comment(Int, ReviewComment)
        case composer(Int)
        var id: Int { switch self { case .header(let i, _), .line(let i, _), .comment(let i, _), .composer(let i): return i } }
    }

    private func entries(_ f: FileDiff) -> [Entry] {
        var out: [Entry] = []
        let mine = commentable ? review.comments(in: f.path) : []
        var placed = Set<UUID>()
        for hunk in f.hunks {
            out.append(.header(out.count, hunk.header))
            for l in hunk.lines {
                out.append(.line(out.count, l))
                guard commentable else { continue }
                for c in mine where (c.side == .new ? l.newNumber : (l.kind == .removed ? l.oldNumber : nil)) == c.endLine && !placed.contains(c.id) {
                    placed.insert(c.id); out.append(.comment(out.count, c))
                }
                if let t = review.composing, t.path == f.path, (t.side == .new ? l.newNumber : (l.kind == .removed ? l.oldNumber : nil)) == t.line { out.append(.composer(out.count)) }
            }
        }
        for c in mine where !placed.contains(c.id) { out.append(.comment(out.count, c)) }          // a linha saiu do diff: o comentário continua à vista, no fim
        return out
    }

    var body: some View {
        let f = file
        return GeometryReader { g in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(entries(f)) { entry in
                        switch entry {
                        case .header(_, let text):
                            Text(text).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(Color.info.opacity(0.8))
                                .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
                                .frame(minWidth: g.size.width, alignment: .leading).background(Color.white.opacity(0.05))
                        case .line(_, let line):
                            row(line).frame(minWidth: g.size.width, alignment: .leading)
                        case .comment(_, let c):
                            ReviewCommentRow(comment: c, stale: review.staleIDs.contains(c.id)) { review.remove(c.id) }
                        case .composer:
                            ReviewComposerRow(review: review)
                        }
                    }
                    if let notice = DiffPresentation.notice(for: f) {
                        Text(notice).font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary)).padding(10)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
        .onAppear { if commentable { review.reconcile(f) } }
        .onChange(of: f) { _, new in if commentable { review.reconcile(new) } }
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.card))
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
    }

    private func row(_ line: DiffLine) -> some View {
        HStack(spacing: 0) {
            number(line)
            Text(mark(line.kind)).foregroundStyle(color(line.kind)).frame(width: Self.markWidth)
            Text(line.text.isEmpty ? " " : line.text).foregroundStyle(line.kind == .context ? .white.opacity(Ink.secondary) : .white.opacity(Ink.primary)).fixedSize(horizontal: true, vertical: false)
            Spacer(minLength: 0)
        }
        .font(.system(size: Typo.meta, design: .monospaced))
        .padding(.horizontal, 4)
        .background(tint(line.kind))
    }

    /// O número da linha; com revisão ativa é o botão de comentar (e a linha comentada ganha o azul).
    @ViewBuilder private func number(_ line: DiffLine) -> some View {
        let text = line.newNumber.map(String.init) ?? line.oldNumber.map(String.init) ?? ""
        if commentable, line.newNumber != nil || line.kind == .removed {
            Button { review.startComposing(path: file.path, line: line) } label: {
                Text(text).foregroundStyle(Color.info.opacity(0.75)).frame(width: Self.numberWidth, alignment: .trailing).padding(.trailing, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
            .accessibilityLabel("Comentar a linha \(text)")
        } else {
            Text(text).foregroundStyle(.white.opacity(Ink.tertiary)).frame(width: Self.numberWidth, alignment: .trailing).padding(.trailing, 6)
        }
    }

    private func mark(_ k: DiffLineKind) -> String { k == .added ? "+" : k == .removed ? "−" : " " }
    private func color(_ k: DiffLineKind) -> Color { k == .added ? .ok : k == .removed ? .bad : .clear }
    private func tint(_ k: DiffLineKind) -> Color { k == .added ? Color.ok.opacity(0.13) : k == .removed ? Color.bad.opacity(0.13) : .clear }
}
