import XCTest
@testable import Filchr

/// O AppleScript do Spotify leva centenas de milissegundos: não pode rodar na thread principal (travava cliques e digitação).
@MainActor
final class MusicThreadingTests: XCTestCase {
    private final class SlowPlayer: MusicProvider, @unchecked Sendable {
        let lock = NSLock()
        private(set) var calls: [String] = []
        private(set) var ranOnMain: [Bool] = []
        var current: NowPlaying?
        let delay: TimeInterval
        init(delay: TimeInterval, current: NowPlaying?) { self.delay = delay; self.current = current }
        private func note(_ c: String) { lock.lock(); calls.append(c); ranOnMain.append(Thread.isMainThread); lock.unlock() }
        func snapshot() -> NowPlaying? { note("snapshot"); Thread.sleep(forTimeInterval: delay); return current }
        func playPause() { note("playPause"); Thread.sleep(forTimeInterval: delay); lock.lock(); if var n = current { n.state = n.isPlaying ? .paused : .playing; current = n }; lock.unlock() }
        func next() { note("next") }; func previous() { note("previous") }
        func setVolume(_ percent: Int) { note("volume") }; func setShuffling(_ on: Bool) { note("shuffle") }
        func setRepeating(_ on: Bool) { note("repeat") }; func seek(to seconds: TimeInterval) { note("seek") }
    }
    private func playing() -> NowPlaying {
        NowPlaying(track: Track(id: "1", title: "T", artist: "A", album: "x", duration: 200, artworkURL: nil), state: .playing, position: 10, volume: 50, shuffling: false, repeating: false)
    }
    private func store(_ p: SlowPlayer, io: DispatchQueue?) -> MusicStore {
        MusicStore(provider: p, defaults: ScratchDefaults.make("thr"), loadImage: { _ in nil }, io: io)
    }
    private func spin(_ s: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(s)) }

    func testRefreshReturnsImmediatelyAndPublishesLaterWithoutBlockingTheMainThread() {
        let p = SlowPlayer(delay: 0.4, current: playing())
        let m = store(p, io: DispatchQueue(label: "test.io"))
        let t0 = Date()
        m.refresh()
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.1, "a leitura lenta não pode segurar a thread principal")
        XCTAssertNil(m.nowPlaying, "ainda não chegou")
        spin(0.8)
        XCTAssertNotNil(m.nowPlaying, "chegou depois, na thread principal")
        XCTAssertEqual(p.ranOnMain, [false], "o player foi lido fora da thread principal")
    }

    func testOverlappingReadsAreSkippedInsteadOfPilingUp() {
        let p = SlowPlayer(delay: 0.3, current: playing())
        let m = store(p, io: DispatchQueue(label: "test.io2"))
        for _ in 0..<10 { m.refresh() }       // o timer dispara a cada segundo, mas o Spotify demorou
        spin(0.7)
        XCTAssertEqual(p.calls.filter { $0 == "snapshot" }.count, 1, "uma leitura por vez")
    }

    func testAReadingThatStartedBeforeTheClickDoesNotFlipTheButtonBack() {
        let p = SlowPlayer(delay: 0.3, current: playing())
        let m = store(p, io: DispatchQueue(label: "test.io4"))
        m.refresh(); spin(0.5)
        var shown: [PlaybackState] = []
        let sub = m.$nowPlaying.compactMap { $0?.state }.removeDuplicates().sink { shown.append($0) }
        m.refresh()                    // a leitura periódica começa (vai devolver "tocando", o estado de antes)
        m.playPause()                  // o clique, com a leitura ainda em andamento
        spin(1.4)
        XCTAssertEqual(shown, [.playing, .paused], "tocando → pausado, sem voltar a \"tocando\" com a leitura velha (o pisca)")
        XCTAssertEqual(m.nowPlaying?.state, .paused)
        sub.cancel()
    }

    /// O Spotify demora a refletir o play/pause: logo depois do comando ele ainda responde o estado antigo.
    private final class LaggyPlayer: MusicProvider, @unchecked Sendable {
        let lock = NSLock()
        var current: NowPlaying?
        private var flipAt: Date?
        init(current: NowPlaying?) { self.current = current }
        func snapshot() -> NowPlaying? {
            lock.lock(); defer { lock.unlock() }
            if let at = flipAt, Date() >= at, var n = current { n.state = n.isPlaying ? .paused : .playing; current = n; flipAt = nil }
            return current
        }
        func playPause() { lock.lock(); flipAt = Date().addingTimeInterval(0.5); lock.unlock() }
        func next() {}; func previous() {}; func setVolume(_ percent: Int) {}; func setShuffling(_ on: Bool) {}; func setRepeating(_ on: Bool) {}; func seek(to seconds: TimeInterval) {}
    }

    func testTheSpotifyLagAfterTheClickDoesNotFlipTheButtonBack() {
        let p = LaggyPlayer(current: playing())
        let m = MusicStore(provider: p, defaults: ScratchDefaults.make("lag"), loadImage: { _ in nil }, io: DispatchQueue(label: "test.lag"))
        m.refresh(); spin(0.3)
        var shown: [PlaybackState] = []
        let sub = m.$nowPlaying.compactMap { $0?.state }.removeDuplicates().sink { shown.append($0) }
        m.playPause()
        for _ in 0..<12 { m.refresh(); spin(0.1) }          // a leitura de cada segundo, mais apertada
        XCTAssertEqual(shown, [.playing, .paused], "o Spotify ainda dizia \"tocando\" logo depois do clique: o botão não pode voltar")
        XCTAssertEqual(m.nowPlaying?.state, .paused)
        sub.cancel()
    }

    /// Um Spotify que ignora o play/pause (o comando não pegou).
    private final class DeafPlayer: MusicProvider, @unchecked Sendable {
        let current: NowPlaying?
        init(current: NowPlaying?) { self.current = current }
        func snapshot() -> NowPlaying? { current }
        func playPause() {}; func next() {}; func previous() {}; func setVolume(_ percent: Int) {}; func setShuffling(_ on: Bool) {}; func setRepeating(_ on: Bool) {}; func seek(to seconds: TimeInterval) {}
    }

    func testIfTheCommandDidNotTakeTheRealStateWinsAfterTheHold() {
        let m = MusicStore(provider: DeafPlayer(current: playing()), defaults: ScratchDefaults.make("deaf"), loadImage: { _ in nil }, io: DispatchQueue(label: "test.deaf"))
        m.refresh(); spin(0.2)
        m.playPause(); spin(0.2); m.refresh(); spin(0.2)
        XCTAssertEqual(m.nowPlaying?.state, .paused, "dentro do prazo a tela segura o que mostrou")
        spin(MusicStore.playPauseHold); m.refresh(); spin(0.2)
        XCTAssertEqual(m.nowPlaying?.state, .playing, "passado o prazo sem confirmação, vale o Spotify")
    }

    func testPlayPauseShowsTheResultAtOnceAndThenTheRealReadingConfirmsIt() {
        let p = SlowPlayer(delay: 0.2, current: playing())
        let m = store(p, io: DispatchQueue(label: "test.io3"))
        m.refresh(); spin(0.5)
        XCTAssertEqual(m.nowPlaying?.state, .playing)
        let t0 = Date()
        m.playPause()
        XCTAssertLessThan(Date().timeIntervalSince(t0), 0.1, "o clique responde na hora")
        XCTAssertEqual(m.nowPlaying?.state, .paused, "otimista: a tela já mostra pausado")
        spin(0.9)
        XCTAssertEqual(m.nowPlaying?.state, .paused, "a leitura confirmou")
        XCTAssertTrue(p.calls.contains("playPause"))
        XCTAssertFalse(p.ranOnMain.contains(true))
    }

    func testWithoutAQueueEverythingStaysImmediateAsInTheOtherTests() {
        let p = SlowPlayer(delay: 0, current: playing())
        let m = store(p, io: nil)
        m.refresh()
        XCTAssertNotNil(m.nowPlaying, "sem fila: no ato")
    }
}
