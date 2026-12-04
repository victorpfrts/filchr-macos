import AppKit
import SwiftUI

/// Adia uma ação até haver uma pausa: cada nova chamada reinicia a espera.
final class Debouncer {
    private var work: DispatchWorkItem?
    func schedule(after seconds: TimeInterval, _ block: @escaping () -> Void) {
        work?.cancel()
        let w = DispatchWorkItem(block: block)
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
    func cancel() { work?.cancel(); work = nil }
}

/// Dá ao SwiftUI acesso ao texto atual sem que cada tecla passe por um `@State`.
final class NoteTextHandle {
    weak var textView: NSTextView?
    var text: String { textView?.string ?? "" }
}

/// Campo de texto nativo (NSTextView) para as notas. O `TextEditor` do SwiftUI faz cada tecla passar pelo estado da tela, o que
/// atrasava a digitação dentro da pílula; aqui o texto fica no próprio NSTextView e o app só é avisado depois de uma pausa.
struct NoteTextEditor: NSViewRepresentable {
    let initialText: String
    let handle: NoteTextHandle
    var onPause: () -> Void             // pausa na digitação: hora de salvar
    var onFocusChange: (Bool) -> Void   // foco no campo: a pílula não recolhe enquanto você digita
    var onEscape: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.borderType = .noBorder
        let tv = EditorTextView()
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.font = .systemFont(ofSize: 13)
        tv.textColor = .white
        tv.insertionPointColor = NSColor(Color.claude)
        tv.drawsBackground = false
        tv.textContainerInset = NSSize(width: 4, height: 4)
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.textContainer?.widthTracksTextView = true
        tv.string = initialText
        tv.onFocusChange = { [weak coordinator = context.coordinator] on in coordinator?.parent.onFocusChange(on) }
        tv.onEscape = { [weak coordinator = context.coordinator] in coordinator?.parent.onEscape() }
        scroll.documentView = tv
        handle.textView = tv
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        handle.textView = nsView.documentView as? NSTextView      // o pai pode ter criado outro handle: ele precisa enxergar o mesmo campo
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteTextEditor
        private let debouncer = Debouncer()
        init(_ parent: NoteTextEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            debouncer.schedule(after: 0.35) { [weak self] in self?.parent.onPause() }
        }
        deinit { debouncer.cancel() }
    }
}

/// O campo em si: avisa quando ganha ou perde o foco, trata Esc e, ao aparecer, pede o teclado para a janela da pílula
/// (ele só aparece depois de você clicar em "Nova" ou numa nota, então não rouba o teclado de quem está no terminal).
final class EditorTextView: NSTextView {
    var onFocusChange: ((Bool) -> Void)?
    var onEscape: (() -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let w = self.window else { return }
            w.makeKey()
            w.makeFirstResponder(self)
        }
    }
    override func becomeFirstResponder() -> Bool { let ok = super.becomeFirstResponder(); if ok { onFocusChange?(true) }; return ok }
    override func resignFirstResponder() -> Bool { let ok = super.resignFirstResponder(); if ok { onFocusChange?(false) }; return ok }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
