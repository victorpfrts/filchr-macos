import SwiftUI
import AppKit

/// Um comentário já feito, logo abaixo da linha. Enviado: apagado; desatualizado: âmbar (a linha mudou, o trecho citado segue na mensagem).
struct ReviewCommentRow: View {
    let comment: ReviewComment
    let stale: Bool
    let onRemove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Rectangle().fill(stale ? Color.warn : Color.ink3).frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(comment.rangeLabel).font(.system(size: Typo.caption)).monospacedDigit().foregroundStyle(.white.opacity(Ink.tertiary))
                    if comment.isSent { Text("enviado").font(.system(size: Typo.caption, weight: .semibold)).foregroundStyle(.white.opacity(Ink.tertiary)) }
                    else if stale { Text("desatualizado").font(.system(size: Typo.caption, weight: .semibold)).foregroundStyle(Color.warn) }
                    else { Text("rascunho").font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.tertiary)) }
                    Spacer(minLength: 4)
                    if !comment.isSent { IconButton(symbol: "xmark", tint: .white.opacity(0.6), label: "Remover o comentário", action: onRemove).scaleEffect(0.8).frame(width: 22, height: 22) }
                }
                Text(comment.text).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(comment.isSent ? Ink.tertiary : Ink.primary)).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 5).padding(.trailing, 8)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control))
        .padding(.leading, 56).padding(.trailing, 8).padding(.vertical, 3)
        .frame(maxWidth: 560, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Comentário na \(comment.rangeLabel): \(comment.text)" + (comment.isSent ? ", enviado" : stale ? ", desatualizado" : ""))
    }
}

/// O campo para escrever o comentário da linha escolhida. ⌘⏎ comenta, Esc cancela.
struct ReviewComposerRow: View {
    @ObservedObject var review: ReviewSession
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("O que o Claude deve mudar aqui?", text: $review.draftText, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: Typo.body)).lineLimit(1...5)
                .padding(8).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: Radius.control))
                .focused($focused)
                .accessibilityLabel("Comentário")
            HStack(spacing: 8) {
                TextActionButton(title: "Comentar", prominent: true) { review.commit() }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(review.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                TextActionButton(title: "Cancelar") { review.cancelComposing() }
                    .keyboardShortcut(.cancelAction)
                Text("⌘⏎ comenta · Esc cancela").font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.tertiary))
            }
        }
        .padding(.leading, 56).padding(.trailing, 8).padding(.vertical, 4)
        .frame(maxWidth: 560, alignment: .leading)
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// A faixa sob o diff: quantos comentários, para quem vão, a prévia da mensagem e o envio.
struct ReviewTray: View {
    @ObservedObject var review: ReviewSession

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if review.pending.isEmpty && review.comments.isEmpty {
                Text("Clique no número de uma linha para comentar. Os comentários vão ao Claude de uma vez.")
                    .font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary))
            } else {
                summary
                if review.previewing { preview }
                if let s = review.status {
                    Text(s.text).font(.system(size: Typo.meta)).foregroundStyle(s.isError ? Color.bad : Color.ok).fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(s.text)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private var summary: some View {
        let n = review.pending.count, files = Set(review.pending.map(\.path)).count
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(n == 0 ? "Nenhum comentário novo" : "\(n) \(n == 1 ? "comentário" : "comentários") em \(files) \(files == 1 ? "arquivo" : "arquivos")")
                    .font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(.white)
                if let d = review.destinationLabel {
                    Text("para: \(d)").font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if review.comments.contains(where: \.isSent) { TextActionButton(title: "Limpar enviados") { review.clearSent() } }
            TextActionButton(title: "Copiar") { copy() }.disabled(review.pending.isEmpty)
            TextActionButton(title: "Descartar") { review.discardPending() }.disabled(review.pending.isEmpty)
            if review.previewing {
                TextActionButton(title: "Voltar") { review.previewing = false }
                TextActionButton(title: review.sending ? "Enviando…" : "Enviar agora", prominent: true) { Task { await review.send() } }
                    .keyboardShortcut(.return, modifiers: .command).disabled(review.sending || review.pending.isEmpty)
            } else {
                TextActionButton(title: "Enviar ao Claude…", prominent: true) { review.previewing = true }.disabled(review.pending.isEmpty)
            }
        }
    }

    @ViewBuilder private var preview: some View {
        let text = review.messageText()
        VStack(alignment: .leading, spacing: 4) {
            if case .blocked(let why) = review.readiness {
                Text(why).font(.system(size: Typo.meta)).foregroundStyle(Color.warn).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                Text(text).font(.system(size: Typo.meta, design: .monospaced)).foregroundStyle(.white.opacity(Ink.primary)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 120).padding(8).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.control))
            if case .ready(_, let route) = review.readiness {
                let style: ReviewFormatter.Style = route == .channel ? .multiline : .oneLine
                if !ReviewFormatter.fits(text, style: style) {
                    Text("Longa demais para a mensagem: vai por arquivo e o Claude é avisado do caminho.").font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary))
                }
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(review.copyText(), forType: .string)
    }
}
