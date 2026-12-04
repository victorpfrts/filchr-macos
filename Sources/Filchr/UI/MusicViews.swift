import SwiftUI

/// Barra de abas no topo da lista: Claude · Mesclado. A escolha fica guardada.
struct ViewModeTabs: View {
    @ObservedObject var music: MusicStore
    @ObservedObject var shell: ShellState            // observado de verdade: a aba escolhida muda na hora
    var sessionsEmpty = false
    /// Notch novo: o contador de cada aba (pela `id` do item). Vazio no notch antigo.
    var counts: [String: TabCount] = [:]
    @Environment(\.layout) private var layout
    @Environment(\.modules) private var modules

    private var items: [TabItem] { NotchTabs.items(modules: modules, music: music, newNotch: shell.newNotch()) }

    private static func symbol(_ target: TabTarget) -> String {
        switch target {
        case .notes: return "note.text"
        case .projects: return "folder"
        case .ci: return "arrow.triangle.pull"
        case .terminals: return "terminal"
        case .view(let mode):
            switch mode { case .mesclado: return "circle.circle"; case .claude: return "terminal"; case .spotify: return "music.note" }
        }
    }

    private func isOn(_ item: TabItem) -> Bool {
        shell.isTabSelected(item.target, sessionsEmpty: sessionsEmpty, hasMusic: music.hasMusic, effectiveMode: music.effectiveMode)
    }

    private func select(_ item: TabItem) {
        withAnimation(Anim.morph) {
            if shell.terminal != nil { shell.hideTerminal(byUser: true) }          // com o terminal à vista, escolher uma aba sai dele (ele segue vivo)
            shell.selectTab(item.target, music: music)
        }
    }

    /// Notch novo: poucas abas, todas com nome e contador.
    private var labeled: Bool { items.contains { $0.target == .terminals } }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                let on = isOn(item)
                if labeled { labeledTab(item, on: on) } else { iconTab(item, on: on) }
            }
        }
        .padding(3)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.card))
    }

    private func labeledTab(_ item: TabItem, on: Bool) -> some View {
        Button { select(item) } label: {
            HStack(spacing: 6) {
                if case .view = item.target { ClaudeMark(size: 12, color: on ? .white : .white.opacity(Ink.secondary)) }
                else { Image(systemName: Self.symbol(item.target)).font(.system(size: 11, weight: .medium)) }
                Text(item.title).lineLimit(1)
                if let c = counts[item.id], c.n > 0 { TabCountBadge(count: c) }
            }
            .font(.system(size: Typo.body, weight: on ? .semibold : .medium))
            .foregroundStyle(on ? .white : .white.opacity(Ink.secondary))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(on ? Color.white.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .selectOnHover(isOn: on) { if shell.terminal == nil { select(item) } }
        .help(item.title)
        .accessibilityLabel(item.title + (counts[item.id].map { $0.n > 0 ? ", \($0.n)" : "" } ?? ""))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func iconTab(_ item: TabItem, on: Bool) -> some View {
                Button { select(item) } label: {
                    HStack(spacing: 6) {
                        icon(item.target)
                        if on { Text(item.title).lineLimit(1) }       // só a aba ativa mostra o nome: cabem mais módulos
                    }
                    .font(.system(size: Typo.body, weight: .medium))
                    .foregroundStyle(on ? .white : .white.opacity(Ink.secondary))
                    .frame(maxWidth: on ? .infinity : 44, maxHeight: .infinity)
                    .background(on ? Color.white.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: Radius.control))
                    .overlay(alignment: .topTrailing) {
                        // Aba fechada com algo que pede você (ou erro): o indicador tem forma, não é só um número colorido.
                        if !on, let tab = item.tab, let st = modules?.attention(for: tab) { StateIcon(state: st, size: 9).padding(.top, 3).padding(.trailing, 4) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerCursor()
                .selectOnHover(isOn: on) { if shell.terminal == nil { select(item) } }          // sobre o terminal só o clique troca: passar o mouse não pode tirá-lo da vista
                .help(item.title)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// Música tocando mostra a capa do álbum com as barras por cima (o mesmo da pílula fechada); sem música tocando (nada aberto ou em pausa) a aba mostra o ícone do Spotify;
    /// as demais abas, o ícone do módulo.
    @ViewBuilder private func icon(_ target: TabTarget) -> some View {
        if target == .view(.spotify) {
            if let now = music.nowPlaying, MusicTabIcon.kind(for: now) == .bars {
                MusicBadge(now: now, artwork: music.artwork, barColor: barColor(now), size: 18, tooltip: false)          // a capa com as barras por cima, como na asa da pílula fechada
            } else {
                SpotifyGlyph(size: 14)
            }
        } else {
            Image(systemName: Self.symbol(target)).font(.system(size: 12, weight: .medium))
        }
    }

    private func barColor(_ now: NowPlaying) -> Color { music.color(.bars, playing: now.isPlaying, settings: layout.settings) }
}

/// O número de uma aba do notch novo. Laranja: algo pede você; vermelho: algo quebrou; cinza: só a quantidade. Zero não aparece.
struct TabCount: Equatable {
    enum Tone: Equatable { case plain, attention, broken }
    var n: Int
    var tone: Tone = .plain
}

struct TabCountBadge: View {
    let count: TabCount
    var body: some View {
        let fill: Color = count.tone == .broken ? .bad : (count.tone == .attention ? .claude : .white.opacity(0.18))
        Text("\(count.n)").font(.system(size: Typo.caption, weight: .bold)).monospacedDigit()
            .foregroundStyle(count.tone == .plain ? Color.ink1 : .black)
            .padding(.horizontal, 5).frame(minWidth: 16, minHeight: 16)
            .background(fill, in: Capsule())
            .fixedSize()
    }
}

/// Faixa fina da música no notch novo: capa, nome e artista, ⏸ e ⏭. O player completo fica no app.
struct MusicThinStrip: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let img = music.artwork?.image { Image(nsImage: img).resizable().scaledToFill() } else { Color.white.opacity(0.12) }
            }
            .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 5))
            (Text(now.track.title).foregroundStyle(Color.ink1).fontWeight(.semibold) + Text(" · " + now.track.artist).foregroundStyle(Color.ink2))
                .font(.system(size: Typo.meta)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 6)
            IconButton(symbol: now.isPlaying ? "pause.fill" : "play.fill", tint: .white.opacity(0.85), label: now.isPlaying ? "Pausar" : "Tocar") { music.playPause() }
            IconButton(symbol: "forward.fill", tint: .white.opacity(0.85), label: "Próxima") { music.next() }
        }
        .padding(.leading, 6).padding(.trailing, 2)
        .frame(height: NotchLayout.thinStrip)
        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

/// Faixa do player no rodapé da lista (aba Mesclado): um cartão com a capa desfocada de fundo.
/// Em cima, em três colunas: capa e título à esquerda, botões no centro exato do cartão, verso da letra à direita.
/// Embaixo, a barra de progresso de ponta a ponta, com o tempo atual e o total.
struct MusicStrip: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying
    @Environment(\.layout) private var layout

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    cover
                    VStack(alignment: .leading, spacing: 1) {
                        // O play fica no centro exato, então esta coluna é estreita: o título quebra em duas linhas em vez de ser cortado.
                        Text(now.track.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white)
                            .lineLimit(2).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        Text(now.track.artist).font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)      // as duas colunas laterais têm a mesma largura: os botões ficam no centro exato
                MusicControls(music: music, now: now)
                // A coluna existe mesmo sem verso (letra carregando, sem letra, pausa instrumental): senão ela some e os botões vão para a direita.
                ZStack(alignment: .trailing) { Color.clear; StripVerse(music: music) }.frame(maxWidth: .infinity)
            }
            .frame(height: NotchLayout.stripRow)
            ProgressLine(now: now, fill: music.color(.progress, settings: layout.settings), hoverFill: music.hoverAccent(settings: layout.settings)) { music.seek(toFraction: $0) }
        }
        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 9)
        .background {
            if let art = music.cardBackdrop(settings: layout.settings) { SpotifyBackdrop(artwork: art) } else { Color.white.opacity(0.07) }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.card))
        .animation(.easeInOut(duration: 0.4), value: music.artwork?.url)
    }

    @ViewBuilder private var cover: some View {
        Group {
            if let img = music.artwork?.image {
                Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.14)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
        .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
    }
}

/// Verso atual, alinhado à direita (até duas linhas). Sem letra, ou numa pausa instrumental, a coluna fica vazia.
struct StripVerse: View {
    @ObservedObject var music: MusicStore

    var body: some View {
        if music.lyricsEnabled, let lyrics = music.lyrics.lyrics {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let current = lyrics.window(at: music.position(at: ctx.date)).current
                Text(current ?? " ").font(.system(size: Typo.body, weight: .medium)).foregroundStyle(.white.opacity(Ink.primary))
                    .lineLimit(2).multilineTextAlignment(.trailing).contentTransition(.opacity)
                    .animation(.easeOut(duration: 0.25), value: current)
            }
        }
    }
}

/// Anterior, tocar/pausar (círculo branco) e próxima.
struct MusicControls: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying
    @Environment(\.layout) private var layout

    var body: some View {
        let accent = music.hoverAccent(settings: layout.settings)
        HStack(spacing: 4) {
            GlyphButton(symbol: "backward.end.fill", label: "Anterior", size: CGSize(width: 26, height: 28), fontSize: 11,
                        idle: .white.opacity(0.7), accent: accent ?? .white) { music.previous() }
            PlayButton(isPlaying: now.isPlaying, size: 28, fontSize: 12, accent: accent) { music.playPause() }
            GlyphButton(symbol: "forward.end.fill", label: "Próxima", size: CGSize(width: 26, height: 28), fontSize: 11,
                        idle: .white.opacity(0.7), accent: accent ?? .white) { music.next() }
        }
    }
}

/// "1:24 ▬▬▬▬ 3:20". Clicar na barra leva a música àquele ponto.
struct ProgressLine: View {
    let now: NowPlaying
    var fill: Color = .white.opacity(0.85)
    var hoverFill: Color?          // cor da barra com o mouse em cima (a do álbum); nil: não muda
    var onSeek: (Double) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) {
            time(now.position)
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.18))
                    .overlay(alignment: .leading) {
                        Capsule().fill(hovering ? (hoverFill ?? fill) : fill).frame(width: g.size.width * now.progress)
                            .animation(.linear(duration: 1), value: now.progress)
                    }
                    .frame(height: hovering ? 6 : 4).frame(maxHeight: .infinity)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onEnded { onSeek($0.location.x / max(g.size.width, 1)) })
                    .hoverTracking(pointer: true) { hovering = $0 }
            }
            .frame(height: 12)
            time(now.track.duration)
        }
    }

    private func time(_ t: TimeInterval) -> some View {
        Text(Self.format(t)).font(.system(size: Typo.caption, weight: .medium)).monospacedDigit()
            .foregroundStyle(.white.opacity(Ink.tertiary)).frame(width: 30)
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(max(t, 0).rounded(.down))
        return "\(s / 60):" + String(format: "%02d", s % 60)
    }
}

/// Modo só Spotify, pílula fechada: capa à esquerda, barras de som à direita.
struct SpotifyWings: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying
    @Environment(\.layout) private var layout

    var body: some View {
        HStack(spacing: 0) {
            Group {
                if let img = music.artwork?.image {
                    Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
                } else {
                    Color.white.opacity(0.14)
                }
            }
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: Radius.control))
            .frame(width: layout.wing)
            Spacer(minLength: 0)
            PlayingBars(color: music.color(.bars, playing: now.isPlaying, settings: layout.settings), playing: now.isPlaying, height: 14, low: 0.2, high: 1)
                .frame(width: layout.wing)
        }
        .help("\(now.track.title) · \(now.track.artist)")
    }
}

/// Aba Spotify: capa e título em cima, barra de progresso em toda a largura, controles centralizados e volume à direita.
struct SpotifyPanel: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying
    @Environment(\.layout) private var layout

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Group {
                    if let img = music.artwork?.image {
                        Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
                    } else {
                        Color.white.opacity(0.14)
                    }
                }
                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: Radius.card))
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.track.title).font(.system(size: Typo.screen, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(now.track.artist).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            if music.listExtras.lyrics {
                LyricsSlot(music: music).frame(height: NotchLayout.lyricsBlock)
            }
            ProgressLine(now: now, fill: music.color(.progress, settings: layout.settings), hoverFill: music.hoverAccent(settings: layout.settings)) { music.seek(toFraction: $0) }
            HStack(spacing: 0) {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                let accent = music.hoverAccent(settings: layout.settings)
                let on = music.color(.bars, settings: layout.settings)
                HStack(spacing: 6) {
                    GlyphButton(symbol: "shuffle", label: "Aleatório", idle: now.shuffling ? on : .white.opacity(0.55), accent: accent ?? .white, dot: now.shuffling) { music.toggleShuffle() }
                    GlyphButton(symbol: "backward.end.fill", label: "Anterior", accent: accent ?? .white) { music.previous() }
                    PlayButton(isPlaying: now.isPlaying, accent: accent) { music.playPause() }
                    GlyphButton(symbol: "forward.end.fill", label: "Próxima", accent: accent ?? .white) { music.next() }
                    GlyphButton(symbol: "repeat", label: "Repetir", idle: now.repeating ? on : .white.opacity(0.55), accent: accent ?? .white, dot: now.repeating) { music.toggleRepeat() }
                }
                VolumeSlider(volume: now.volume, fill: music.color(.volume, settings: layout.settings), hoverFill: music.hoverAccent(settings: layout.settings)) { music.setVolume($0) }
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: 32)
        }
    }
}

/// Alto-falante e barra de volume (do Spotify). Clicar ou arrastar muda o volume.
struct VolumeSlider: View {
    let volume: Int
    var fill: Color = .white.opacity(0.75)
    var hoverFill: Color?
    var onChange: (Int) -> Void
    @State private var hovering = false
    @State private var draft: Int?
    @State private var lastSent = Date.distantPast

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: shown == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.6)).frame(width: 14)
            GeometryReader { g in
                Capsule().fill(.white.opacity(0.18))
                    .overlay(alignment: .leading) { Capsule().fill(hovering ? (hoverFill ?? fill) : fill).frame(width: g.size.width * CGFloat(shown) / 100) }
                    .frame(height: hovering ? 6 : 4).frame(maxHeight: .infinity)
                    .animation(.easeOut(duration: 0.15), value: hovering)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let p = Self.percent(x: v.location.x, width: g.size.width)
                            draft = p
                            if Date().timeIntervalSince(lastSent) > 0.08 { lastSent = Date(); onChange(p) }   // o AppleScript não acompanha 60 eventos por segundo
                        }
                        .onEnded { v in onChange(Self.percent(x: v.location.x, width: g.size.width)); draft = nil })
                    .hoverTracking(pointer: true) { hovering = $0 }
            }
            .frame(width: 64, height: 16)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume").accessibilityValue("\(shown)%")
    }

    private var shown: Int { draft ?? volume }

    static func percent(x: CGFloat, width: CGFloat) -> Int {
        Int((min(max(x / max(width, 1), 0), 1) * 100).rounded())
    }
}

/// Aba Spotify com pedido do Claude esperando: o aviso leva de volta à aba Claude.
struct PendingBanner: View {
    @ObservedObject var store: SessionStore
    @ObservedObject var music: MusicStore

    var body: some View {
        let n = store.pending.count
        Button { withAnimation(Anim.morph) { music.viewMode = .claude } } label: {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.claude)
                Text(n == 1 ? "1 pedido do Claude espera você" : "\(n) pedidos do Claude esperam você")
                    .font(.system(size: Typo.body, weight: .medium)).foregroundStyle(.white)
                Spacer(minLength: 0)
                Text("Ver").font(.system(size: Typo.meta, weight: .semibold)).foregroundStyle(Color.claude)
            }
            .padding(.horizontal, 10).frame(maxHeight: .infinity)
            .background(Color.claude.opacity(0.16), in: RoundedRectangle(cornerRadius: Radius.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }
}

/// Aba Spotify: verso anterior, atual e próximo, no estilo karaokê. O atual é branco e maior.
struct LyricsWindow: View {
    @ObservedObject var music: MusicStore
    let lyrics: Lyrics

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let w = lyrics.window(at: music.position(at: ctx.date))
            VStack(spacing: 4) {
                line(w.previous, size: 12, opacity: 0.32, weight: .medium)
                line(w.current ?? "♪", size: 15, opacity: 1, weight: .semibold)      // ♪: começo da música ou pausa instrumental
                line(w.next, size: 12, opacity: 0.32, weight: .medium)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.25), value: w.index)
        }
    }

    private func line(_ text: String?, size: CGFloat, opacity: Double, weight: Font.Weight) -> some View {
        Text(text ?? " ").font(.system(size: size, weight: weight)).foregroundStyle(.white.opacity(opacity))
            .lineLimit(1).minimumScaleFactor(0.8).multilineTextAlignment(.center)
            .contentTransition(.opacity)
    }
}

/// Espaço fixo da letra na aba Spotify. Mostra os versos, ou o motivo de não haver: assim a altura não muda a cada faixa.
struct LyricsSlot: View {
    @ObservedObject var music: MusicStore

    var body: some View {
        switch music.lyrics.state {
        case .ready(let lyrics): LyricsWindow(music: music, lyrics: lyrics)
        case .loading: note("Buscando a letra…")
        case .unavailable: note("Sem letra para esta música")
        case .idle: Color.clear
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: Typo.body)).foregroundStyle(.white.opacity(Ink.tertiary)).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Fundo da aba Spotify e do cartão do Mesclado: a capa desfocada, ampliada e escurecida, para o texto branco seguir legível.
/// Ao trocar de faixa, o fundo novo entra por cima do antigo com um fade.
struct SpotifyBackdrop: View {
    let artwork: Artwork

    var body: some View {
        ZStack {
            if let img = artwork.blurred {
                Image(nsImage: img).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .scaleEffect(1.6).opacity(0.55)
            }
            LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
        }
        .id(artwork.url)
        .transition(.opacity)
        .allowsHitTesting(false)
    }
}

/// Fundo da janela do app: a capa desfocada preenchendo tudo, escurecida por `dim`, com um degradê extra no topo para a letra e o player do cabeçalho.
struct WindowCoverBackdrop: View {
    let artwork: Artwork
    let dim: Double
    let sharpness: Double      // 0 = bem desfocada, 1 = a capa como ela é

    var body: some View {
        // O GeometryReader fixa o tamanho ao da janela: a imagem em `.fill` ampliada pede mais que isso e, sem ele, alargava o ZStack
        // inteiro e empurrava a tela cheia para fora da janela.
        GeometryReader { g in
            ZStack {
                let soft = 1 - min(max(sharpness, 0), 1)
                Image(nsImage: artwork.image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
                    .frame(width: g.size.width, height: g.size.height)
                    .blur(radius: soft * 0.08 * max(g.size.width, g.size.height))
                    .scaleEffect(1 + 0.3 * soft)          // o desfoque deixa a borda transparente: a ampliação a esconde
                Color.black.opacity(dim)
                LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).frame(height: 70).frame(maxHeight: .infinity, alignment: .top)
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipped()
        }
        .id(artwork.url)
        .transition(.opacity)
        .allowsHitTesting(false)
    }
}

/// O ícone da aba Música: as barras só enquanto toca; sem música tocando (nada aberto ou em pausa), o ícone do Spotify.
enum MusicTabIcon: Equatable {
    case bars, spotify
    static func kind(for now: NowPlaying?) -> MusicTabIcon { (now?.isPlaying ?? false) ? .bars : .spotify }
}

/// O círculo do Spotify com as três ondas, desenhado em vetor e na cor do texto (como os outros ícones da barra de abas).
struct SpotifyGlyph: View {
    var size: CGFloat = 14
    var body: some View {
        Canvas { ctx, sz in
            let s = min(sz.width, sz.height)
            ctx.fill(Path(ellipseIn: CGRect(x: 0, y: 0, width: s, height: s)), with: .foreground)
            ctx.blendMode = .clear          // as ondas vazam o círculo
            func wave(_ x0: CGFloat, _ y0: CGFloat, _ cx: CGFloat, _ cy: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ w: CGFloat) {
                var p = Path()
                p.move(to: CGPoint(x: x0 * s, y: y0 * s))
                p.addQuadCurve(to: CGPoint(x: x1 * s, y: y1 * s), control: CGPoint(x: cx * s, y: cy * s))
                ctx.stroke(p, with: .color(.black), style: StrokeStyle(lineWidth: w * s, lineCap: .round))
            }
            wave(0.24, 0.37, 0.50, 0.29, 0.78, 0.46, 0.10)
            wave(0.29, 0.53, 0.50, 0.46, 0.72, 0.60, 0.085)
            wave(0.33, 0.68, 0.50, 0.62, 0.67, 0.73, 0.07)
        }
        .frame(width: size, height: size)
        .compositingGroup()
        .accessibilityHidden(true)
    }
}

/// A música no rodapé da pílula aberta (tela única e terminal): capa pequena, o título (ou o verso, com a letra ligada) e ⏸ ⏭.
struct FooterMusic: View {
    @ObservedObject var music: MusicStore
    let now: NowPlaying

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let img = music.artwork?.image { Image(nsImage: img).resizable().scaledToFill() } else { Color.white.opacity(0.12) }
            }
            .frame(width: 14, height: 14).clipShape(RoundedRectangle(cornerRadius: 3))
            text
            HoverGlyphButton(symbol: now.isPlaying ? "pause.fill" : "play.fill", size: 9, frame: 18, label: now.isPlaying ? "Pausar" : "Tocar") { music.playPause() }
            HoverGlyphButton(symbol: "forward.fill", size: 9, frame: 18, label: "Próxima") { music.next() }
        }
    }

    /// Com verso à vista o relógio bate 4 vezes por segundo; sem ele a faixa é estática (nada acorda à toa).
    @ViewBuilder private var text: some View {
        if music.lyricsEnabled, now.isPlaying, music.lyrics.lyrics != nil {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in line(music.position(at: ctx.date)) }
        } else {
            line(0)
        }
    }

    @ViewBuilder private func line(_ position: TimeInterval) -> some View {
        let t = now.track
        switch FooterLine.make(title: t.title, artist: t.artist, isPlaying: now.isPlaying, lyricsEnabled: music.lyricsEnabled, lyrics: music.lyrics.lyrics, position: position) {
        case .verse(let v):
            Text(v).font(.system(size: Typo.caption).italic()).foregroundStyle(Color.ink1).lineLimit(1).truncationMode(.tail)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.25), value: v)
                .help("\(t.title) · \(t.artist)")
        case .track(let title, let artist):
            (Text(title).foregroundStyle(Color.ink2) + Text(" · " + artist).foregroundStyle(Color.ink3))
                .font(.system(size: Typo.caption)).lineLimit(1).truncationMode(.tail)
        }
    }
}
