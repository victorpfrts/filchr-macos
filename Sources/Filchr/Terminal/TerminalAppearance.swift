import AppKit
import SwiftUI
import SwiftTerm

/// Um tema de cor do terminal: fundo, texto e as 16 cores ANSI (que o Claude Code e o shell usam).
struct TerminalTheme: Identifiable, Equatable {
    let id: String
    let name: String
    let background: UInt32        // 0xRRGGBB
    let foreground: UInt32
    let ansi: [UInt32]?           // 16 cores; nil = a paleta padrão do emulador

    static func color(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
    /// As cores do emulador são de 16 bits por canal: 8 bits viram 16 repetindo o byte (0xAB → 0xABAB).
    static func termColor(_ hex: UInt32) -> SwiftTerm.Color {
        func ch(_ v: UInt32) -> UInt16 { UInt16(v & 0xFF) * 257 }
        return SwiftTerm.Color(red: ch(hex >> 16), green: ch(hex >> 8), blue: ch(hex))
    }

    /// O de hoje: o preto do notch e a paleta padrão do emulador.
    static let preto = TerminalTheme(id: "preto", name: "Preto", background: 0x0A0A0A, foreground: 0xE6E6E6, ansi: nil)
    static let grafite = TerminalTheme(id: "grafite", name: "Grafite", background: 0x15171C, foreground: 0xD7DAE0, ansi: [
        0x484F58, 0xFF7B72, 0x7EE787, 0xE3B341, 0x58A6FF, 0xBC8CFF, 0x39C5CF, 0xB1BAC4,
        0x6E7681, 0xFFA198, 0x56D364, 0xF2CC60, 0x79C0FF, 0xD2A8FF, 0x56D4DD, 0xF0F6FC])
    static let meiaNoite = TerminalTheme(id: "meianoite", name: "Meia-noite", background: 0x0B1020, foreground: 0xCDD6F4, ansi: [
        0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
        0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8])
    static let tokyo = TerminalTheme(id: "tokyo", name: "Tokyo", background: 0x1A1B26, foreground: 0xC0CAF5, ansi: [
        0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6,
        0x414868, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xC0CAF5])

    static let dracula = TerminalTheme(id: "dracula", name: "Dracula", background: 0x282A36, foreground: 0xF8F8F2, ansi: [
        0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
        0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF])
    static let nord = TerminalTheme(id: "nord", name: "Nord", background: 0x2E3440, foreground: 0xD8DEE9, ansi: [
        0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
        0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4])
    static let gruvbox = TerminalTheme(id: "gruvbox", name: "Gruvbox", background: 0x282828, foreground: 0xEBDBB2, ansi: [
        0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
        0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2])
    private static let solarizedAnsi: [UInt32] = [
        0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
        0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3]
    static let solarizedEscuro = TerminalTheme(id: "solarized-escuro", name: "Solarized escuro", background: 0x002B36, foreground: 0x93A1A1, ansi: solarizedAnsi)
    /// O único claro. Dentro da pílula escura vira uma janela clara: por isso fica por último na lista.
    static let solarizedClaro = TerminalTheme(id: "solarized-claro", name: "Solarized claro", background: 0xFDF6E3, foreground: 0x586E75, ansi: solarizedAnsi)

    static let all = [preto, grafite, meiaNoite, tokyo, dracula, nord, gruvbox, solarizedEscuro, solarizedClaro]
    static func named(_ id: String) -> TerminalTheme { all.first { $0.id == id } ?? .preto }
}

/// O que o terminal precisa para se desenhar: o tema. A opacidade e o desfoque são da superfície em volta (a pílula), uma camada só.
struct TerminalAppearance: Equatable {
    static let fontSizeRange: ClosedRange<Double> = 9...28
    static let defaultFontSize = 12.0
    static func clampFontSize(_ v: Double) -> Double { min(max(v.rounded(), fontSizeRange.lowerBound), fontSizeRange.upperBound) }

    var theme: TerminalTheme = .preto
    var fontSize = defaultFontSize
    init(theme: TerminalTheme = .preto, fontSize: Double = defaultFontSize) { self.theme = theme; self.fontSize = Self.clampFontSize(fontSize) }
    init(_ s: LayoutSettings) { self.init(theme: .named(s.terminalTheme), fontSize: s.terminalFontSize) }
}

/// Regras puras da transparência e do desfoque.
enum Appearance {
    /// Abaixo disto o texto perde leitura sobre um fundo claro ou cheio de detalhes.
    static let minimumOpacity = 0.5
    static func clampOpacity(_ v: Double) -> Double { min(max(v, minimumOpacity), 1) }

    /// O desfoque é uma quantidade de 0 a 1 (0% a 100% na barra), que vira o raio do desfoque do sistema.
    static func clampBlur(_ v: Double) -> Double { min(max(v, 0), 1) }
    /// Raio do desfoque, em pontos, a 100%. Os materiais prontos do macOS usam todos 30; aqui vai de 0 a 60.
    static let maxBlurRadius = 60.0
    static func blurRadius(_ amount: Double) -> Double { clampBlur(amount) * maxBlurRadius }
    static func percent(_ amount: Double) -> Int { Int((clampBlur(amount) * 100).rounded()) }
}


/// Desfoque do que está atrás da janela, no estilo do Terminal.app, com raio CONTÍNUO. O macOS só oferece materiais prontos, e todos têm o
/// mesmo raio (30): mudam a cor, não o desfoque. Por isso o raio é ajustado direto no filtro de desfoque da camada do sistema.
/// Se uma versão futura do macOS mudar essa camada, o desfoque cai para o raio padrão do material (nada quebra).
final class BlurBackdropView: NSVisualEffectView {
    var radius: Double = 30 { didSet { if radius != oldValue { applyRadius() } } }

    private func backdropLayer(in layer: CALayer) -> CALayer? {
        if String(describing: type(of: layer)) == "CABackdropLayer" { return layer }
        for sub in layer.sublayers ?? [] { if let found = backdropLayer(in: sub) { return found } }
        return nil
    }

    func applyRadius() {
        guard let root = layer, let backdrop = backdropLayer(in: root), let filters = backdrop.filters else { return }
        var changed = false
        for f in filters {
            guard let filter = f as? NSObject else { continue }
            let name = String(describing: filter)
            if name.contains("gaussianBlur"), (filter.value(forKey: "inputRadius") as? NSNumber)?.doubleValue != radius {
                filter.setValue(radius, forKey: "inputRadius"); changed = true
            }
            // O material do sistema também satura as cores. Sem isto, ligar o desfoque já muda as cores do fundo, e a barra não é só desfoque.
            if name.contains("colorSaturate"), (filter.value(forKey: "inputAmount") as? NSNumber)?.doubleValue != 1 {
                filter.setValue(1.0, forKey: "inputAmount"); changed = true
            }
        }
        if changed { backdrop.filters = filters }          // reatribuir faz o CoreAnimation notar a mudança
        hideMaterialTint(next: backdrop)
    }

    /// As camadas irmãs do desfoque (tinta e vibrância do material) escurecem ou clareiam o fundo de uma vez ao ligar o desfoque,
    /// e isso parecia "5% já é igual a 100%". Escondidas, a barra controla só o raio do desfoque; quem escurece é o fundo por cima.
    private func hideMaterialTint(next backdrop: CALayer) {
        guard let siblings = backdrop.superlayer?.sublayers else { return }
        for l in siblings where l !== backdrop && !l.isHidden { l.isHidden = true }
    }

    // A camada do sistema só existe depois que a view entra numa janela, e pode ser refeita: reaplica nesses momentos.
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); applyRadius(); DispatchQueue.main.async { [weak self] in self?.applyRadius() } }
    override func layout() { super.layout(); applyRadius() }
    override func updateLayer() { super.updateLayer(); applyRadius() }
    override func viewDidChangeEffectiveAppearance() { super.viewDidChangeEffectiveAppearance(); applyRadius() }
}

struct VisualEffectBlur: NSViewRepresentable {
    let radius: Double
    /// `.behindWindow` no app (desfoca o que está atrás da janela); `.withinWindow` na prévia dos Ajustes (desfoca o papel de parede de exemplo).
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> BlurBackdropView {
        let v = BlurBackdropView()
        v.blendingMode = blending
        v.state = .active                                        // a pílula nunca é a janela ativa: sem isto o desfoque apagaria
        v.appearance = NSAppearance(named: .vibrantDark)
        v.material = .underWindowBackground                      // o de menos cor: quem escurece é o fundo por cima, com a opacidade escolhida
        v.radius = radius
        return v
    }
    func updateNSView(_ v: BlurBackdropView, context: Context) { v.blendingMode = blending; v.radius = radius }
}

/// O fundo de uma superfície translúcida: desfoque (se houver) e a cor com a opacidade escolhida.
struct TranslucentBackground: View {
    let color: SwiftUI.Color
    let opacity: Double
    let blur: Double
    var blending: NSVisualEffectView.BlendingMode = .behindWindow

    var body: some View {
        ZStack {
            if opacity < 1, blur > 0 { VisualEffectBlur(radius: Appearance.blurRadius(blur), blending: blending) }     // com fundo opaco o desfoque não se vê
            color.opacity(opacity)
        }
    }
}
