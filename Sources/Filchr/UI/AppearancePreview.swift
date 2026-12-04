import SwiftUI
import SwiftTerm

/// Prévia ao vivo da aparência dentro dos Ajustes: um papel de parede de exemplo (com detalhe, para o desfoque aparecer) e, por cima, a pílula
/// aberta com um terminal, no tema, na opacidade e no desfoque escolhidos. O desfoque do app desfoca o que está atrás da janela, que aqui seria o seu
/// desktop; por isso a prévia usa um desfoque "dentro da janela" sobre o papel de parede de exemplo.
struct AppearancePreview: View {
    @ObservedObject var prefs: Preferences

    private var s: LayoutSettings { prefs.settings }
    private var theme: TerminalTheme { .named(s.terminalTheme) }

    var body: some View {
        ZStack {
            wallpaper
            pill
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .overlay(RoundedRectangle(cornerRadius: Radius.card).stroke(.white.opacity(0.12), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Prévia da aparência")
    }

    // MARK: papel de parede de exemplo

    private var wallpaper: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.11, green: 0.21, blue: 0.34), Color(red: 0.43, green: 0.29, blue: 0.48), Color(red: 0.88, green: 0.48, blue: 0.37)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { ctx, size in                         // listras e formas: com um fundo liso o desfoque não se nota
                for i in stride(from: -Int(size.height), to: Int(size.width), by: 26) {
                    var p = Path(); p.move(to: CGPoint(x: CGFloat(i), y: size.height)); p.addLine(to: CGPoint(x: CGFloat(i) + size.height, y: 0))
                    ctx.stroke(p, with: .color(.white.opacity(0.14)), lineWidth: 8)
                }
                ctx.fill(Path(ellipseIn: CGRect(x: size.width * 0.62, y: 20, width: 90, height: 90)), with: .color(.white.opacity(0.35)))
                ctx.fill(Path(ellipseIn: CGRect(x: size.width * 0.12, y: size.height * 0.55, width: 120, height: 120)), with: .color(.yellow.opacity(0.35)))
            }
            Text("texto atrás da janela").font(.system(size: 22, weight: .heavy)).foregroundStyle(.white.opacity(Ink.tertiary)).rotationEffect(.degrees(-6))
        }
    }

    // MARK: pílula

    /// A faixa do notch (sempre preta e opaca) e, abaixo, UMA camada na cor do tema, com a opacidade e o desfoque escolhidos.
    private var pill: some View {
        VStack(spacing: 0) {
            HStack {
                Text("✻ 1 sessão").foregroundStyle(Color.claude); Spacer(); Text("5h ▬▬▭ 62%").foregroundStyle(.white.opacity(Ink.secondary))
            }
            .font(.system(size: Typo.caption, weight: .semibold, design: .monospaced)).padding(.horizontal, 10).frame(height: 18).background(Color.black)
            terminalText.padding(8).frame(maxHeight: .infinity)
                .background(TranslucentBackground(color: Color(nsColor: TerminalTheme.color(theme.background)), opacity: Appearance.clampOpacity(s.surfaceOpacity), blur: s.surfaceBlurAmount, blending: .withinWindow))
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .padding(.horizontal, 26).padding(.top, 8)
    }

    // MARK: terminal de exemplo

    private var terminalText: some View {
        VStack(alignment: .leading, spacing: 2) {
            (line("~/Documents/Acme ", 4) + line("(feat/csv)", 3))
            (line("❯ ", 2) + Text("pnpm dev").foregroundColor(SwiftUI.Color(nsColor: TerminalTheme.color(theme.foreground))))
            (line("VITE ", 6) + Text("ready in 412 ms").foregroundColor(SwiftUI.Color(nsColor: TerminalTheme.color(theme.foreground))))
            (line("✻ ", 1) + line("Claude Code ", 5) + line("pensando…", 3))
            HStack(spacing: 3) { ForEach(0..<8, id: \.self) { Rectangle().fill(ansi($0)).frame(width: 12, height: 8) } }.padding(.top, 3)
        }
        .font(.system(size: Typo.meta, design: .monospaced))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(9)
    }

    /// A cor ANSI `i` (0 a 7) do tema; no tema Preto, a paleta padrão do emulador.
    private func ansi(_ i: Int) -> SwiftUI.Color {
        if let list = theme.ansi { return SwiftUI.Color(nsColor: TerminalTheme.color(list[i])) }
        let c = SwiftTerm.Color.defaultInstalledColors[i]
        return SwiftUI.Color(red: Double(c.red) / 65535, green: Double(c.green) / 65535, blue: Double(c.blue) / 65535)
    }
    private func line(_ text: String, _ i: Int) -> Text { Text(text).foregroundColor(ansi(i)) }
}
