import AppKit
import Combine
import SwiftUI

/// Capa já baixada e a cor que ela puxa.
struct Artwork {
    let url: URL
    let image: NSImage
    let dominant: RGB
    /// Versão desfocada, para o fundo da aba Spotify. nil se a imagem não pôde ser processada.
    let blurred: NSImage?
}

/// Estado da música para a interface. Fica separado do SessionStore: o Claude e a música não se conhecem.
/// Partes da interface de música que têm cor própria nos Ajustes.
enum MusicElement { case bars, progress, volume }

@MainActor
final class MusicStore: ObservableObject {
    @Published private(set) var nowPlaying: NowPlaying?
    /// Capa da faixa atual; nil até baixar (ou se a faixa não tem capa).
    @Published private(set) var artwork: Artwork?

    /// Escolha do usuário nas abas; lembrada entre execuções.
    @Published var viewMode: ViewMode {
        didSet { defaults.set(viewMode.rawValue, forKey: Self.viewModeKey) }
    }

    static let viewModeKey = "filchr.viewMode"
    /// Usado quando a música está desligada: a interface aceita um MusicStore sempre, sem "talvez".
    static let disabled = MusicStore(provider: NoMusicProvider())

    /// Letra da faixa atual (só é buscada com `lyricsEnabled`).
    let lyrics: LyricsStore
    var lyricsEnabled = false {
        didSet {
            guard lyricsEnabled != oldValue else { return }
            if lyricsEnabled { lyrics.load(for: nowPlaying?.track) } else { lyrics.clear() }
        }
    }
    private var bag = Set<AnyCancellable>()
    private var readAt = Date()

    private let provider: MusicProvider
    private let defaults: UserDefaults
    private let loadImage: (URL) async -> NSImage?
    private var timer: Timer?
    /// Fila onde o player é lido e comandado. Falar com o Spotify por AppleScript leva de 100 a 700 ms; na thread principal isso travava
    /// cliques e digitação a cada segundo. `nil` = no ato, na thread de quem chamou (os testes, que usam players de mentira).
    private let io: DispatchQueue?
    private var polling = false
    /// Conta os comandos (tocar, pausar…). Uma leitura que começou antes de um comando chega com o estado de antes e é descartada:
    /// sem isto, o play mostrava "tocando", a leitura velha voltava "pausado" e a do comando, "tocando" de novo (o pisca do botão).
    private var commandSeq = 0
    /// Depois do play/pause, o estado que a tela já mostra e até quando segurá-lo: o Spotify leva alguns instantes para refletir o comando e,
    /// nesse meio tempo, responde o estado antigo (o botão voltava e depois acertava). Leitura que concorda libera na hora; passado o prazo, vale o Spotify.
    private var expected: (state: PlaybackState, until: Date)?
    static let playPauseHold: TimeInterval = 2
    private var artworkURL: URL?
    private var cache: [URL: Artwork] = [:]

    init(provider: MusicProvider, defaults: UserDefaults = .standard, lyrics: LyricsStore? = nil,
         loadImage: @escaping (URL) async -> NSImage? = MusicStore.download, io: DispatchQueue? = nil) {
        self.provider = provider
        self.io = io
        self.defaults = defaults
        self.loadImage = loadImage
        self.lyrics = lyrics ?? LyricsStore(provider: LRCLibProvider(), cache: LyricsCache(dir: HookCommand.dir.appendingPathComponent("lyrics")))
        viewMode = defaults.string(forKey: Self.viewModeKey).flatMap(ViewMode.init(rawValue:)) ?? .claude
        self.lyrics.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &bag)   // a tela que observa a música também vê a letra chegar
    }

    /// As abas só existem quando há música para mostrar.
    var hasMusic: Bool { nowPlaying != nil }
    /// Abas que o usuário pode escolher agora.
    var availableModes: [ViewMode] { hasMusic ? ViewMode.allCases : [.claude] }
    /// Com música, o modo escolhido vale; sem ela, a interface volta a ser só Claude (sem apagar a escolha).
    var effectiveMode: ViewMode {
        if usesStripOnly() { return hasMusic ? .mesclado : .claude }          // notch novo: sem aba Música, a música é sempre a faixa sob as sessões
        return hasMusic && availableModes.contains(viewMode) ? viewMode : .claude
    }
    /// Notch novo (abas Agentes, Terminais e Repos): a música vira só a faixa fina. Injetável nos testes.
    var usesStripOnly: () -> Bool = { Preferences.shared.settings.notchTabs }
    /// A música aparece na pílula fechada e na lista? (só nos modos com música)
    var showsMusic: Bool { effectiveMode != .claude }
    var listExtras: ListExtras { listExtras(pending: 0) }
    /// `pending`: pedidos do Claude esperando resposta. Na aba Spotify eles ficam num aviso, para não passarem batido.
    func listExtras(pending: Int) -> ListExtras {
        ListExtras(tabs: hasMusic, strip: effectiveMode == .mesclado, player: effectiveMode == .spotify,
                   banner: effectiveMode == .spotify && pending > 0,
                   lyrics: effectiveMode == .spotify && lyricsEnabled)     // reserva o espaço mesmo antes de a letra chegar: trocar de faixa não pode encolher a pílula
    }
    /// Cor de cada elemento, conforme os Ajustes: a do álbum ou tons de branco. Pausado, as barras mantêm a cor (só param e baixam).
    func color(_ element: MusicElement, playing: Bool = true, settings: LayoutSettings) -> Color {
        let album: Bool
        switch element {
        case .bars: album = settings.musicBarsAlbumColor
        case .progress: album = settings.musicProgressAlbumColor
        case .volume: album = settings.musicVolumeAlbumColor
        }
        if album, let c = artwork?.dominant { return c.vivid.color }     // forte: a cor exata da capa some sobre o preto
        if element == .bars, !playing { return .white.opacity(0.6) }     // no branco, pausado fica mais apagado que tocando
        return .white.opacity(element == .volume ? 0.75 : 0.85)
    }
    /// Cor do destaque ao passar o mouse nos botões: a do álbum, se ela está ligada nos Ajustes; senão nil (fica no branco).
    func hoverAccent(settings: LayoutSettings) -> Color? {
        settings.musicBarsAlbumColor ? artwork?.dominant.vivid.color : nil
    }
    /// Capa desfocada para o cartão do player da aba Mesclado: ajuste próprio, separado do fundo da aba Spotify.
    func cardBackdrop(settings: LayoutSettings) -> Artwork? {
        settings.musicCardBackdrop && artwork?.blurred != nil ? artwork : nil
    }
    /// Capa para o fundo da janela do app: só com o ajuste ligado e a música tocando (em pausa, o fundo normal volta).
    func windowBackdrop(settings: LayoutSettings) -> Artwork? {
        settings.musicWindowBackdrop && (nowPlaying?.isPlaying ?? false) && artwork?.blurred != nil ? artwork : nil
    }
    /// Nos modos com música, a pílula fica de pé mesmo sem sessões ou atividade do Claude, enquanto há música.
    static func wantsPill(hasMusic: Bool, mode: ViewMode) -> Bool { hasMusic && mode != .claude }

    static func download(_ url: URL) async -> NSImage? {
        guard let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: data)
    }

    /// Consulta o player agora. Só publica se algo mudou, para não redesenhar a tela à toa.
    /// Com `io`, a leitura sai da thread principal e o resultado volta para ela; sem leituras sobrepostas.
    func refresh() {
        guard let io else { apply(provider.snapshot()); return }
        guard !polling else { return }
        polling = true
        let p = provider, seq = commandSeq
        io.async { [weak self] in
            let now = p.snapshot()
            DispatchQueue.main.async { MainActor.assumeIsolated {
                guard let self else { return }
                self.polling = false
                if self.commandSeq == seq { self.apply(now) }          // houve um comando no meio: esta leitura é de antes dele
            } }
        }
    }

    private func apply(_ read: NowPlaying?) {
        var now = read
        if let e = expected, var n = now {
            if n.state == e.state || Date() >= e.until { expected = nil }          // confirmou (ou o comando não pegou): vale a leitura
            else { n.state = e.state; now = n }                                   // ainda o estado antigo: segura o que a tela já mostra
        }
        if now != nil { readAt = Date() }
        if now != nowPlaying { nowPlaying = now }
        updateArtwork(for: now?.track.artworkURL)
        if lyricsEnabled { lyrics.load(for: now?.track) }
    }

    /// A capa só é baixada quando a faixa muda; capas já vistas voltam do cache.
    private func updateArtwork(for url: URL?) {
        guard url != artworkURL else { return }
        artworkURL = url
        guard let url else { artwork = nil; return }
        if let hit = cache[url] { artwork = hit; return }
        artwork = nil
        Task {
            guard let image = await loadImage(url), artworkURL == url else { return }   // a faixa mudou enquanto baixava
            let art = Artwork(url: url, image: image, dominant: DominantColor.of(image) ?? RGB(r: 1, g: 1, b: 1), blurred: ArtworkBlur.make(from: image))
            if cache.count >= 30 { cache.removeAll() }
            cache[url] = art
            artwork = art
        }
    }

    /// Liga a leitura periódica. Só deve ser chamado com a função ligada nos Ajustes.
    func start(every interval: TimeInterval = 1) {
        stop()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// Posição da música em `date`. O player só é lido a cada segundo; entre uma leitura e outra a posição anda sozinha
    /// (senão o verso da letra chegaria até 1 s atrasado).
    func position(at date: Date = .now) -> TimeInterval {
        guard let n = nowPlaying else { return 0 }
        guard n.isPlaying else { return n.position }
        return min(n.position + max(date.timeIntervalSince(readAt), 0), n.track.duration)
    }

    func stop() {
        lyrics.clear()
        timer?.invalidate()
        timer = nil
        nowPlaying = nil
        artwork = nil
        artworkURL = nil
    }

    // Comandos: mandam para o player e já releem, para a tela responder na hora.
    // Com `io`, o comando vai para a fila e a tela já mostra o resultado esperado (otimista); a leitura que vem depois confirma ou corrige.
    func playPause() {
        guard var n = nowPlaying else { return send { $0.playPause() } }
        n.state = n.isPlaying ? .paused : .playing
        if io != nil { expected = (n.state, Date().addingTimeInterval(Self.playPauseHold)) }
        optimistic(n); send { $0.playPause() }
    }
    func next() { send { $0.next() } }
    func previous() { send { $0.previous() } }
    func setVolume(_ percent: Int) { if var n = nowPlaying { n.volume = percent; optimistic(n) }; send { $0.setVolume(percent) } }
    func toggleShuffle() { guard var n = nowPlaying else { return }; n.shuffling.toggle(); let on = n.shuffling; optimistic(n); send { $0.setShuffling(on) } }
    func toggleRepeat() { guard var n = nowPlaying else { return }; n.repeating.toggle(); let on = n.repeating; optimistic(n); send { $0.setRepeating(on) } }
    func seek(toFraction f: Double) {
        guard var n = nowPlaying else { return }
        let target = n.track.duration * min(max(f, 0), 1)
        n.position = target; optimistic(n)
        send { $0.seek(to: target) }
    }

    /// Mostra já o que o comando deve causar, só quando há fila (sem ela a releitura é imediata e o resultado é o real).
    private func optimistic(_ n: NowPlaying) {
        guard io != nil else { return }
        readAt = Date(); nowPlaying = n
    }

    /// Manda o comando ao player e relê. Com `io`, tudo fora da thread principal e em ordem (comando, depois leitura).
    private func send(_ command: @escaping (MusicProvider) -> Void) {
        guard let io else { command(provider); refresh(); return }
        commandSeq += 1
        let p = provider, seq = commandSeq
        io.async { [weak self] in
            command(p)
            let now = p.snapshot()
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.commandSeq == seq { self?.apply(now) } } }          // vale a leitura do último comando
        }
    }
}
