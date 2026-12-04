import Foundation

/// Uma cor em sRGB, de 0 a 1.
struct SyntaxColor: Equatable {
    var r: Double
    var g: Double
    var b: Double

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

    /// "#RRGGBB" (o # é opcional). nil se não for uma cor válida.
    init?(hex: String) {
        var h = hex.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    var hex: String {
        func c(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    /// Luminância relativa (WCAG), para conferir o contraste.
    var luminance: Double {
        func lin(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    func contrast(with other: SyntaxColor) -> Double {
        let a = luminance, b = other.luminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// Um tema de cores para o texto dos arquivos. Os prontos são fixos; o usuário troca cores soltas por cima (`overrides`).
struct SyntaxTheme: Identifiable, Equatable {
    let id: String
    let name: String
    var background: SyntaxColor?          // nil: o fundo padrão do app (cinza escuro translúcido)
    var foreground: SyntaxColor
    var colors: [SyntaxKind: SyntaxColor]
    var isLight: Bool = false

    func color(_ kind: SyntaxKind) -> SyntaxColor { colors[kind] ?? foreground }

    /// O fundo contra o qual as cores são lidas (o do tema, ou o cinza do app).
    var effectiveBackground: SyntaxColor { background ?? SyntaxColor(0.15, 0.15, 0.15) }

    /// Aplica as trocas do usuário: chaves "foreground", "background" e o nome de cada tipo (`SyntaxKind.rawValue`). Valores inválidos são ignorados.
    func applying(_ overrides: [String: String]) -> SyntaxTheme {
        var t = self
        if let c = overrides["foreground"].flatMap(SyntaxColor.init(hex:)) { t.foreground = c }
        if let c = overrides["background"].flatMap(SyntaxColor.init(hex:)) { t.background = c; t.isLight = c.luminance > 0.4 }
        for kind in SyntaxKind.allCases { if let c = overrides[kind.rawValue].flatMap(SyntaxColor.init(hex:)) { t.colors[kind] = c } }
        return t
    }
}

enum SyntaxThemes {
    static let defaultID = "filchr"

    private static func theme(_ id: String, _ name: String, bg: String?, fg: String, light: Bool = false, _ c: [SyntaxKind: String]) -> SyntaxTheme {
        SyntaxTheme(id: id, name: name, background: bg.flatMap(SyntaxColor.init(hex:)), foreground: SyntaxColor(hex: fg)!, colors: c.mapValues { SyntaxColor(hex: $0)! }, isLight: light)
    }

    static let all: [SyntaxTheme] = [
        theme("filchr", "Filchr (escuro)", bg: nil, fg: "#E8E8E8", [
            .keyword: "#FF7AB2", .string: "#FF9A82", .comment: "#8A96A3", .number: "#E0CE82", .type: "#5DD8FF", .function: "#7DD3AE",
            .constant: "#BBA6FF", .key: "#7DB7FF", .heading: "#FFB86C", .link: "#6CB6FF", .emphasis: "#E6C07B"]),
        theme("contraste", "Alto contraste", bg: "#000000", fg: "#FFFFFF", [
            .keyword: "#FF6EC7", .string: "#FFB347", .comment: "#A3AEBB", .number: "#FFE066", .type: "#4FD6FF", .function: "#5CFFB0",
            .constant: "#C3A6FF", .key: "#6FB5FF", .heading: "#FFB347", .link: "#6FB5FF", .emphasis: "#FFE066"]),
        theme("papel", "Papel (claro)", bg: "#FAF9F6", fg: "#24292F", light: true, [
            .keyword: "#CF222E", .string: "#0A3069", .comment: "#6E7781", .number: "#0550AE", .type: "#8250DF", .function: "#6639BA",
            .constant: "#0550AE", .key: "#116329", .heading: "#0550AE", .link: "#0969DA", .emphasis: "#953800"]),
        theme("solarizado", "Solarizado", bg: "#002B36", fg: "#A9B8B8", [
            .keyword: "#9DB300", .string: "#2AA198", .comment: "#6C8590", .number: "#E0508E", .type: "#CC9A06", .function: "#3B9AE0",
            .constant: "#E0602A", .key: "#3B9AE0", .heading: "#E0602A", .link: "#8A8FD8", .emphasis: "#CC9A06"]),
    ]

    static func theme(id: String) -> SyntaxTheme { all.first { $0.id == id } ?? all[0] }

    /// O tema escolhido com as cores soltas do usuário por cima.
    static func resolved(id: String, overrides: [String: String]) -> SyntaxTheme { theme(id: id).applying(overrides) }

    /// Só as trocas que valem: chave conhecida e cor válida.
    static func cleaned(_ overrides: [String: String]) -> [String: String] {
        let keys = Set(SyntaxKind.allCases.map(\.rawValue) + ["foreground", "background"])
        return overrides.filter { keys.contains($0.key) && SyntaxColor(hex: $0.value) != nil }
    }
}
