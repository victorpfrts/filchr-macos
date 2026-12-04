import SwiftUI
import XCTest
@testable import Filchr

final class LRCTests: XCTestCase {
    func testParsesTimesAndText() {
        let l = LRC.parse("[00:38.08]Will you listen\n[01:04.64]Will you halt")
        XCTAssertEqual(l, [LyricLine(time: 38.08, text: "Will you listen"), LyricLine(time: 64.64, text: "Will you halt")])
    }
    func testFractionDigitsAreScaledByTheirLength() {
        let l = LRC.parse("[00:01.5]a\n[00:02.50]b\n[00:03.500]c\n[00:04]d")
        XCTAssertEqual(l.map(\.time), [1.5, 2.5, 3.5, 4])
    }
    func testSeveralStampsOnOneLineRepeatTheVerse() {
        let l = LRC.parse("[00:10.00][00:50.00]Refrão")
        XCTAssertEqual(l, [LyricLine(time: 10, text: "Refrão"), LyricLine(time: 50, text: "Refrão")])
    }
    func testOutputIsSortedAndStable() {
        let l = LRC.parse("[00:20.00]b\n[00:10.00]a\n[00:20.00]c")
        XCTAssertEqual(l.map(\.text), ["a", "b", "c"])
    }
    func testMetadataAndGarbageAreIgnored() {
        let l = LRC.parse("[ar:Sleep Token]\n[ti:Look To Windward]\nlixo sem tempo\n\n[00:05.00]ok")
        XCTAssertEqual(l, [LyricLine(time: 5, text: "ok")])
    }
    func testOffsetTagShiftsTimes() {
        XCTAssertEqual(LRC.parse("[offset:+500]\n[00:10.00]a").first?.time ?? 0, 9.5, accuracy: 0.001)
        XCTAssertEqual(LRC.parse("[offset:-500]\n[00:10.00]a").first?.time ?? 0, 10.5, accuracy: 0.001)
        XCTAssertEqual(LRC.parse("[offset:+5000]\n[00:01.00]a").first?.time, 0, "nunca negativo")
    }
    func testWordLevelTagsAreStripped() {
        XCTAssertEqual(LRC.parse("[00:10.00]<00:10.00>Hello <00:10.50>world").first?.text, "Hello world")
    }
    func testEmptyVerseIsKeptAsInstrumentalBreak() {
        let l = LRC.parse("[00:10.00]a\n[00:20.00]\n[00:30.00]b")
        XCTAssertEqual(l[1].text, "")
    }
    func testWindowsLineEndingsAndAccents() {
        let l = LRC.parse("[00:01.00]Coração\r\n[00:02.00]não\r\n")
        XCTAssertEqual(l.map(\.text), ["Coração", "não"])
    }
}

final class LyricsWindowTests: XCTestCase {
    private let lyrics = Lyrics(lines: [LyricLine(time: 10, text: "a"), LyricLine(time: 20, text: ""), LyricLine(time: 30, text: "c"), LyricLine(time: 40, text: "d")])

    func testIndex() {
        XCTAssertNil(lyrics.index(at: 0))
        XCTAssertNil(lyrics.index(at: 9.99))
        XCTAssertEqual(lyrics.index(at: 10), 0)
        XCTAssertEqual(lyrics.index(at: 29.9), 1)
        XCTAssertEqual(lyrics.index(at: 30), 2)
        XCTAssertEqual(lyrics.index(at: 9999), 3)
    }
    func testWindowAroundAVerse() {
        XCTAssertEqual(lyrics.window(at: 35), .init(index: 2, previous: nil, current: "c", next: "d"), "o verso vazio anterior vira nil")
        XCTAssertEqual(lyrics.window(at: 45), .init(index: 3, previous: "c", current: "d", next: nil))
    }
    func testWindowBeforeFirstVerseShowsNextOnly() {
        XCTAssertEqual(lyrics.window(at: 2), .init(index: nil, previous: nil, current: nil, next: "a"))
    }
    func testEmptyLyrics() {
        XCTAssertNil(Lyrics(lines: []).index(at: 5))
        XCTAssertEqual(Lyrics(lines: []).window(at: 5), .init(index: nil, previous: nil, current: nil, next: nil))
    }
}

final class LRCLibProviderTests: XCTestCase {
    private let track = Track(id: "t", title: "Look To Windward", artist: "Sleep Token", album: "Even In Arcadia", duration: 328.4, artworkURL: nil)
    private let lrc = "[00:38.08]Will you listen\n[00:41.38]Just as my form"

    private func entry(_ dur: Double, album: String = "X", synced: String? = "[00:01.00]a", instrumental: Bool = false) -> String {
        let s = synced.map { "\"\($0)\"" } ?? "null"
        return #"{"trackName":"T","artistName":"A","albumName":"\#(album)","duration":\#(dur),"instrumental":\#(instrumental),"syncedLyrics":\#(s)}"#
    }

    private func provider(_ routes: @escaping (URL) -> (String, Int)?, log: @escaping (URL) -> Void = { _ in }) -> LRCLibProvider {
        LRCLibProvider(fetch: { url in log(url); return routes(url).map { (Data($0.0.utf8), $0.1) } })
    }

    func testExactMatchViaGet() async {
        var urls: [URL] = []
        let p = provider({ _ in (self.entry(328, synced: "[00:38.08]Will you listen"), 200) }, log: { urls.append($0) })
        let r = await p.fetch(for: track)
        XCTAssertEqual(r, .found(Lyrics(lines: [LyricLine(time: 38.08, text: "Will you listen")])))
        XCTAssertEqual(urls.count, 1)
        XCTAssertTrue(urls[0].absoluteString.contains("/api/get?"))
        XCTAssertTrue(urls[0].absoluteString.contains("duration=328"))
    }
    func testFallsBackToSearchAndPicksClosestDuration() async {
        let search = "[\(entry(466, synced: "[00:01.00]longa")),\(entry(329.1, synced: "[00:01.00]certa")),\(entry(500, synced: "[00:01.00]outra"))]"
        let p = provider({ url in url.path.hasSuffix("/get") ? ("{}", 404) : (search, 200) })
        let r = await p.fetch(for: track)
        XCTAssertEqual(r, .found(Lyrics(lines: [LyricLine(time: 1, text: "certa")])))
    }
    func testSearchSkipsInstrumentalAndUnsyncedAndFarDurations() async {
        let search = "[\(entry(328, instrumental: true)),\(entry(328, synced: nil)),\(entry(340))]"
        let p = provider({ url in url.path.hasSuffix("/get") ? ("{}", 404) : (search, 200) })
        let r = await p.fetch(for: track)
        XCTAssertEqual(r, .notFound)
    }
    func testAlbumBreaksTies() {
        let a = LRCLibProvider.Entry(trackName: "T", artistName: "A", albumName: "Outro", duration: 328, instrumental: false, syncedLyrics: "[00:01.00]x")
        let b = LRCLibProvider.Entry(trackName: "T", artistName: "A", albumName: "Even In Arcadia", duration: 328, instrumental: false, syncedLyrics: "[00:01.00]y")
        XCTAssertEqual(LRCLibProvider.best([a, b], for: track)?.albumName, "Even In Arcadia")
    }
    func testInstrumentalOrEmptyOnGetFallsToSearch() async {
        var searched = false
        let p = provider({ url in
            if url.path.hasSuffix("/get") { return (self.entry(328, instrumental: true), 200) }
            searched = true; return ("[]", 200)
        })
        let r = await p.fetch(for: track)
        XCTAssertEqual(r, .notFound)
        XCTAssertTrue(searched)
    }
    func testNetworkFailureAndServerErrors() async {
        let down = LRCLibProvider(fetch: { _ in nil })
        let r1 = await down.fetch(for: track)
        XCTAssertEqual(r1, .failed)
        let r2 = await provider({ _ in ("oops", 503) }).fetch(for: track)
        XCTAssertEqual(r2, .failed)
        let r3 = await provider({ url in url.path.hasSuffix("/get") ? ("{}", 404) : ("oops", 500) }).fetch(for: track)
        XCTAssertEqual(r3, .failed)
    }
    func testGarbageJSONOnSearchIsAFailureNotACrash() async {
        let r = await provider({ url in url.path.hasSuffix("/get") ? ("{}", 404) : ("não é json", 200) }).fetch(for: track)
        XCTAssertEqual(r, .failed)
    }
    func testURLsEncodeSpacesAccentsAndAmpersands() throws {
        let t = Track(id: "x", title: "Rock & Roll ção", artist: "A/B", album: "C?", duration: 100, artworkURL: nil)
        let u = try XCTUnwrap(LRCLibProvider.getURL(for: t))
        let comps = try XCTUnwrap(URLComponents(url: u, resolvingAgainstBaseURL: false))
        XCTAssertEqual(comps.queryItems?.first { $0.name == "track_name" }?.value, "Rock & Roll ção")
        XCTAssertEqual(comps.queryItems?.first { $0.name == "artist_name" }?.value, "A/B")
        XCTAssertEqual(u.host, "lrclib.net")
    }
    func testEmptyTitleNeverHitsTheNetwork() async {
        var calls = 0
        let p = provider({ _ in calls += 1; return ("{}", 200) })
        let r = await p.fetch(for: Track(id: "x", title: "", artist: "a", album: "", duration: 1, artworkURL: nil))
        XCTAssertEqual(r, .notFound)
        XCTAssertEqual(calls, 0)
    }
}

final class LyricsCacheTests: XCTestCase {
    private func dir() -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return d
    }
    private let lyrics = Lyrics(lines: [LyricLine(time: 1, text: "a")])

    func testRoundTrip() {
        let c = LyricsCache(dir: dir())
        XCTAssertNil(c.get("spotify:track:abc"))
        c.put("spotify:track:abc", .found(lyrics))
        XCTAssertEqual(c.get("spotify:track:abc"), .found(lyrics))
    }
    func testNotFoundExpiresAfterAWeek() {
        var t = Date(timeIntervalSince1970: 1_000_000)
        let c = LyricsCache(dir: dir(), now: { t })
        c.put("x", .notFound)
        t = t.addingTimeInterval(6 * 24 * 3600)
        XCTAssertEqual(c.get("x"), .notFound)
        t = t.addingTimeInterval(2 * 24 * 3600)
        XCTAssertNil(c.get("x"), "passou de 7 dias: tenta de novo")
    }
    func testFoundNeverExpires() {
        var t = Date(timeIntervalSince1970: 1_000_000)
        let c = LyricsCache(dir: dir(), now: { t })
        c.put("x", .found(lyrics))
        t = t.addingTimeInterval(400 * 24 * 3600)
        XCTAssertEqual(c.get("x"), .found(lyrics))
    }
    func testFailureIsNotStored() {
        let c = LyricsCache(dir: dir())
        c.put("x", .failed)
        XCTAssertNil(c.get("x"))
    }
    func testCorruptedFileIsIgnored() throws {
        let d = dir(); let c = LyricsCache(dir: d)
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try "lixo".write(to: c.file("x"), atomically: true, encoding: .utf8)
        XCTAssertNil(c.get("x"))
    }
    func testTrackIDCannotEscapeTheFolder() {
        let d = dir(), c = LyricsCache(dir: d)
        let f = c.file("../../etc/passwd")
        XCTAssertEqual(f.deletingLastPathComponent().standardizedFileURL.path, d.standardizedFileURL.path)
        XCTAssertFalse(f.lastPathComponent.contains("/"))
    }
}

private final class FakeLyrics: LyricsProvider {
    var results: [LyricsResult] = []
    var delay: [UInt64] = []
    /// Por faixa, para testes com duas buscas ao mesmo tempo (a ordem em que as tarefas começam não é garantida).
    var resultByID: [String: LyricsResult] = [:]
    var delayByID: [String: UInt64] = [:]
    var calls: [String] = []
    func fetch(for track: Track) async -> LyricsResult {
        calls.append(track.id)
        if let r = resultByID[track.id] {
            if let d = delayByID[track.id], d > 0 { try? await Task.sleep(nanoseconds: d) }
            return r
        }
        let i = calls.count - 1
        if i < delay.count, delay[i] > 0 { try? await Task.sleep(nanoseconds: delay[i]) }
        return i < results.count ? results[i] : .notFound
    }
}

@MainActor
final class LyricsStoreTests: XCTestCase {
    private let lyrics = Lyrics(lines: [LyricLine(time: 1, text: "a")])
    private func track(_ id: String) -> Track { Track(id: id, title: id, artist: "x", album: "y", duration: 100, artworkURL: nil) }
    private func cache() -> LyricsCache {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: d) }
        return LyricsCache(dir: d)
    }
    private func wait(_ cond: @autoclosure () -> Bool) async {
        for _ in 0..<200 where !cond() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testFetchesOnceThenServesFromCache() async {
        let fake = FakeLyrics(); fake.results = [.found(lyrics)]
        let c = cache()
        let s = LyricsStore(provider: fake, cache: c)
        s.load(for: track("a"))
        XCTAssertEqual(s.state, .loading)
        await wait(s.lyrics != nil)
        XCTAssertEqual(s.lyrics, lyrics)
        s.load(for: track("a")); s.load(for: track("a"))
        XCTAssertEqual(fake.calls.count, 1, "mesma faixa: nenhuma busca nova")
        let s2 = LyricsStore(provider: fake, cache: c)            // outra execução do app
        s2.load(for: track("a"))
        XCTAssertEqual(s2.lyrics, lyrics, "vem do disco na hora")
        XCTAssertEqual(fake.calls.count, 1)
    }
    func testNotFoundIsRememberedToo() async {
        let fake = FakeLyrics(); fake.results = [.notFound]
        let c = cache()
        let s = LyricsStore(provider: fake, cache: c)
        s.load(for: track("a")); await wait(s.state == .unavailable)
        let s2 = LyricsStore(provider: fake, cache: c)
        s2.load(for: track("a"))
        XCTAssertEqual(s2.state, .unavailable)
        XCTAssertEqual(fake.calls.count, 1)
    }
    func testStaleAnswerIsDiscarded() async {
        let fake = FakeLyrics()
        fake.resultByID = ["a": .found(Lyrics(lines: [LyricLine(time: 0, text: "velha")])), "b": .found(lyrics)]
        fake.delayByID = ["a": 150_000_000]
        let s = LyricsStore(provider: fake, cache: cache())
        s.load(for: track("a"))
        s.load(for: track("b"))
        await wait(s.lyrics != nil)
        try? await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(s.lyrics, lyrics, "a resposta da faixa anterior não pode sobrescrever a atual")
    }
    func testFailureIsNotCachedAndRetriesAfterAMinute() async {
        var t = Date(timeIntervalSince1970: 5_000)
        let fake = FakeLyrics(); fake.results = [.failed, .found(lyrics)]
        let s = LyricsStore(provider: fake, cache: cache(), now: { t })
        s.load(for: track("a")); await wait(s.state == .unavailable)
        s.load(for: track("a"))
        XCTAssertEqual(fake.calls.count, 1, "antes de 60 s não insiste")
        t = t.addingTimeInterval(LyricsStore.retryDelay + 1)
        s.load(for: track("a")); await wait(s.lyrics != nil)
        XCTAssertEqual(fake.calls.count, 2)
        XCTAssertEqual(s.lyrics, lyrics)
    }
    func testNoTrackOrClearGoesIdle() async {
        let fake = FakeLyrics(); fake.results = [.found(lyrics)]
        let s = LyricsStore(provider: fake, cache: cache())
        s.load(for: track("a")); await wait(s.lyrics != nil)
        s.load(for: nil)
        XCTAssertEqual(s.state, .idle)
        s.load(for: track("a"))                                   // volta: já está no disco
        XCTAssertEqual(s.lyrics, lyrics)
        s.clear()
        XCTAssertEqual(s.state, .idle)
    }
}

private final class PlayerStub: MusicProvider {
    var current: NowPlaying?
    func snapshot() -> NowPlaying? { current }
    func playPause() {}; func next() {}; func previous() {}
    func setVolume(_ p: Int) {}; func setShuffling(_ on: Bool) {}; func setRepeating(_ on: Bool) {}; func seek(to s: TimeInterval) {}
}

@MainActor
final class MusicLyricsIntegrationTests: XCTestCase {
    private let lyrics = Lyrics(lines: [LyricLine(time: 10, text: "a"), LyricLine(time: 20, text: "b")])
    private func now(_ pos: Double, playing: Bool = true, id: String = "a") -> NowPlaying {
        NowPlaying(track: Track(id: id, title: id, artist: "x", album: "y", duration: 100, artworkURL: nil), state: playing ? .playing : .paused, position: pos, volume: 50, shuffling: false, repeating: false)
    }
    private func make() -> (MusicStore, PlayerStub, FakeLyrics) {
        let d = ScratchDefaults.make("filchr.lyr.\(UUID().uuidString)")
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: cacheDir) }
        let fake = FakeLyrics(); fake.results = [.found(lyrics)]
        let player = PlayerStub(); player.current = now(15)
        let m = MusicStore(provider: player, defaults: d, lyrics: LyricsStore(provider: fake, cache: LyricsCache(dir: cacheDir)), loadImage: { _ in nil })
        return (m, player, fake)
    }

    func testNothingIsFetchedWhileLyricsAreOff() {
        let (m, _, fake) = make()
        m.refresh(); m.refresh()
        XCTAssertTrue(fake.calls.isEmpty, "nenhum dado sai do Mac sem o usuário ligar a letra")
        XCTAssertEqual(m.lyrics.state, .idle)
    }
    func testTurningOnLoadsTheCurrentTrackAndTurningOffClears() async {
        let (m, _, fake) = make()
        m.refresh()
        m.lyricsEnabled = true
        for _ in 0..<100 where m.lyrics.lyrics == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(m.lyrics.lyrics, lyrics)
        XCTAssertEqual(fake.calls, ["a"])
        m.lyricsEnabled = false
        XCTAssertEqual(m.lyrics.state, .idle)
    }
    func testLyricsSpaceIsReservedInSpotifyTabWhenEnabled() async {
        let (m, _, _) = make()
        m.refresh(); m.viewMode = .spotify; m.lyricsEnabled = true
        XCTAssertTrue(m.listExtras(pending: 0).lyrics, "o espaço já está reservado enquanto a letra carrega")
        let loading = NotchLayout().size(.expanded, notch: NotchMetrics(width: 190, height: 32), sessions: [], extras: m.listExtras(pending: 0))
        for _ in 0..<100 where m.lyrics.lyrics == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(m.listExtras(pending: 0).lyrics)
        let ready = NotchLayout().size(.expanded, notch: NotchMetrics(width: 190, height: 32), sessions: [], extras: m.listExtras(pending: 0))
        XCTAssertEqual(loading, ready, "a letra chegar não muda o tamanho da pílula")
        m.viewMode = .mesclado
        XCTAssertFalse(m.listExtras(pending: 0).lyrics, "no Mesclado a letra é só uma linha, sem altura extra")
    }
    func testPositionAdvancesBetweenReadsOnlyWhilePlaying() {
        let (m, player, _) = make()
        m.refresh()
        let t0 = Date()
        XCTAssertEqual(m.position(at: t0.addingTimeInterval(0.5)), 15.5, accuracy: 0.2)
        XCTAssertEqual(m.position(at: t0.addingTimeInterval(500)), 100, "nunca passa da duração")
        player.current = now(15, playing: false); m.refresh()
        XCTAssertEqual(m.position(at: Date().addingTimeInterval(5)), 15, accuracy: 0.001)
    }
    func testNoMusicMeansPositionZero() {
        let (m, _, _) = make()
        XCTAssertEqual(m.position(), 0)
    }
}

final class LyricsLayoutTests: XCTestCase {
    func testPlayerGrowsWithLyricsAndStillFitsTheWindow() {
        let layout = NotchLayout(), notch = NotchMetrics(width: 190, height: 32)
        let base = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, player: true))
        let lyr = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, player: true, lyrics: true))
        XCTAssertEqual(lyr.height - base.height, NotchLayout.lyricsBlock + 8)
        let all = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, player: true, banner: true, lyrics: true))
        XCTAssertLessThanOrEqual(all.height, NotchLayout.windowSize(notch: notch).height)
    }
    func testSettingDefaultsOffAndSurvivesOldFiles() throws {
        XCTAssertFalse(LayoutSettings().musicLyricsEnabled, "a letra nasce desligada: ligar envia dados ao LRCLIB")
        let s = try JSONDecoder().decode(LayoutSettings.self, from: #"{"musicEnabled": true}"#.data(using: .utf8)!)
        XCTAssertTrue(s.musicEnabled); XCTAssertFalse(s.musicLyricsEnabled)
    }
}

private struct StaticLyrics: LyricsProvider {
    let l: Lyrics
    func fetch(for track: Track) async -> LyricsResult { .found(l) }
}

@MainActor
final class LyricsSnapshotTests: XCTestCase {
    /// SNAPSHOT_DIR gera a aba Spotify com o trecho de letra e a faixa do Mesclado com o verso atual (cantiga de domínio público).
    func testRenderLyrics() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let verses = ["Ciranda, cirandinha", "Vamos todos cirandar", "Vamos dar a meia volta", "Volta e meia vamos dar", "O anel que tu me destes", "Era vidro e se quebrou"]
        let lyrics = Lyrics(lines: verses.enumerated().map { LyricLine(time: Double($0.offset) * 10, text: $0.element) })
        let cover = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.75, green: 0.09, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.3, green: 0.11, blue: 0.58, alpha: 1)])?.draw(in: r, angle: -45)
            return true
        }
        let d = ScratchDefaults.make("filchr.snap3"); d.removePersistentDomain(forName: "filchr.snap3")
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-snap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cacheDir) }
        let player = PlayerStub()
        player.current = NowPlaying(track: Track(id: "c", title: "Ciranda, Cirandinha", artist: "Domínio público", album: "Cantigas de roda", duration: 120, artworkURL: URL(string: "https://x/c.png")),
                                    state: .paused, position: 22, volume: 65, shuffling: false, repeating: true)
        let music = MusicStore(provider: player, defaults: d, lyrics: LyricsStore(provider: StaticLyrics(l: lyrics), cache: LyricsCache(dir: cacheDir)), loadImage: { _ in cover })
        music.lyricsEnabled = true
        music.refresh()
        for _ in 0..<100 where music.artwork == nil || music.lyrics.lyrics == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider()); store.musicPill = true
        store.apply(.upsert(AgentSession(id: "1", project: "Filchr", cwd: "/tmp", status: .working, toolName: "Bash", command: "swift build", startedAt: .now, updatedAt: .now)))
        store.isExpanded = true
        for (name, mode) in [("lyrics-spotify", ViewMode.spotify), ("lyrics-mesclado", .mesclado)] {
            music.viewMode = mode
            let size = NotchLayout().size(store.mode, notch: notch, sessions: store.ordered, extras: music.listExtras(pending: store.pending.count))
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music)
            }.frame(width: 560, height: size.height + 10)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        d.removePersistentDomain(forName: "filchr.snap3")
    }
}

@MainActor
final class TrackChangeKeepsSizeTests: XCTestCase {
    func testSizeIsTheSameWhateverTheLyricsState() {
        let d = ScratchDefaults.make("filchr.size.\(UUID().uuidString)")
        let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("lyrics-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: cacheDir) }
        let player = PlayerStub()
        player.current = NowPlaying(track: Track(id: "a", title: "A", artist: "B", album: "C", duration: 100, artworkURL: nil), state: .playing, position: 1, volume: 50, shuffling: false, repeating: false)
        let m = MusicStore(provider: player, defaults: d, lyrics: LyricsStore(provider: FakeLyrics(), cache: LyricsCache(dir: cacheDir)), loadImage: { _ in nil })
        m.viewMode = .spotify; m.lyricsEnabled = true; m.refresh()
        let notch = NotchMetrics(width: 190, height: 32)
        let sizes = ["a", "b", "c"].map { id -> CGSize in
            player.current?.track.id = id; m.refresh()                 // troca de faixa: a letra volta a "carregando"
            return NotchLayout().size(.expanded, notch: notch, sessions: [], extras: m.listExtras(pending: 0))
        }
        XCTAssertEqual(Set(sizes.map(\.height)).count, 1, "trocar de música não pode encolher a pílula sob o mouse")
    }
}

private func flat(_ c: NSColor, side: CGFloat = 200) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side))
    img.lockFocus(); c.setFill(); NSRect(x: 0, y: 0, width: side, height: side).fill(); img.unlockFocus()
    return img
}

final class BackdropTests: XCTestCase {
    func testBlurIsSmallAndKeepsTheColor() throws {
        let blurred = try XCTUnwrap(ArtworkBlur.make(from: flat(NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1))))
        XCTAssertLessThanOrEqual(max(blurred.size.width, blurred.size.height), ArtworkBlur.side)
        let c = try XCTUnwrap(DominantColor.of(blurred))
        XCTAssertGreaterThan(c.r, 0.7); XCTAssertLessThan(c.g, 0.4)
    }
    func testBlurSmoothsSharpEdges() throws {
        let img = NSImage(size: NSSize(width: 200, height: 200))
        img.lockFocus()
        NSColor.black.setFill(); NSRect(x: 0, y: 0, width: 200, height: 200).fill()
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 100, height: 200).fill()
        img.unlockFocus()
        let blurred = try XCTUnwrap(ArtworkBlur.make(from: img))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(blurred.tiffRepresentation)))
        let mid = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(mid.redComponent, 0.1); XCTAssertLessThan(mid.redComponent, 0.9, "a borda dura virou degradê")
    }
    func testNonSquareAndTinyImagesDoNotCrash() {
        XCTAssertNotNil(ArtworkBlur.make(from: NSImage(size: NSSize(width: 300, height: 80), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }))
        XCTAssertNotNil(ArtworkBlur.make(from: flat(.blue, side: 4)))
    }
    func testSettingDefaultsOnAndSurvivesOldFiles() throws {
        XCTAssertTrue(LayoutSettings().musicCoverBackdrop)
        let s = try JSONDecoder().decode(LayoutSettings.self, from: #"{"musicEnabled": true}"#.data(using: .utf8)!)
        XCTAssertTrue(s.musicCoverBackdrop)
        let off = try JSONDecoder().decode(LayoutSettings.self, from: #"{"musicCoverBackdrop": false}"#.data(using: .utf8)!)
        XCTAssertFalse(off.musicCoverBackdrop)
    }
}

@MainActor
final class BackdropStoreTests: XCTestCase {
    private func make() async -> MusicStore {
        let d = ScratchDefaults.make("filchr.bd.\(UUID().uuidString)")
        let player = PlayerStub()
        player.current = NowPlaying(track: Track(id: "a", title: "A", artist: "B", album: "C", duration: 100, artworkURL: URL(string: "https://x/a.png")), state: .playing, position: 1, volume: 50, shuffling: false, repeating: false)
        let m = MusicStore(provider: player, defaults: d, lyrics: LyricsStore(provider: FakeLyrics(), cache: LyricsCache(dir: FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString)"))), loadImage: { _ in flat(.systemPink) })
        m.refresh()
        for _ in 0..<100 where m.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        return m
    }

    func testCardBackdropHasItsOwnSetting() async {
        let m = await make()
        var s = LayoutSettings()
        m.viewMode = .mesclado
        XCTAssertNotNil(m.cardBackdrop(settings: s), "o cartão do Mesclado usa a capa")
        s.musicCardBackdrop = false
        XCTAssertNil(m.cardBackdrop(settings: s), "desligar o cartão tira a capa dele")
        s.musicCardBackdrop = true
        XCTAssertNotNil(m.cardBackdrop(settings: s))
    }
    func testCardSettingDefaultsOnAndSurvivesOldFiles() throws {
        XCTAssertTrue(LayoutSettings().musicCardBackdrop)
        let old = try JSONDecoder().decode(LayoutSettings.self, from: #"{"musicCoverBackdrop": false}"#.data(using: .utf8)!)
        XCTAssertTrue(old.musicCardBackdrop, "arquivo antigo, sem o campo novo: usa o padrão")
        XCTAssertFalse(old.musicCoverBackdrop)
    }
    func testArtworkCarriesBlurredVersion() async {
        let m = await make()
        XCTAssertNotNil(m.artwork?.blurred)
        XCTAssertEqual(m.artwork?.url.absoluteString, "https://x/a.png")
    }
}

@MainActor
final class BackdropSnapshotTests: XCTestCase {
    func testRenderBackdrops() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let lyrics = Lyrics(lines: ["Ciranda, cirandinha", "Vamos todos cirandar", "Vamos dar a meia volta", "Volta e meia vamos dar"].enumerated().map { LyricLine(time: Double($0.offset) * 10, text: $0.element) })
        let covers: [(String, NSImage)] = [
            ("pink", NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
                NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.75, green: 0.09, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.3, green: 0.11, blue: 0.58, alpha: 1)])?.draw(in: r, angle: -45); return true }),
            ("white", NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in   // capa clara: o pior caso para o texto branco
                NSColor(white: 0.96, alpha: 1).setFill(); r.fill()
                NSColor(white: 0.15, alpha: 1).setFill(); NSRect(x: 60, y: 30, width: 80, height: 140).fill(); return true }),
            ("green", NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
                NSGradient(colors: [NSColor(srgbRed: 0.53, green: 0.94, blue: 0.67, alpha: 1), NSColor(srgbRed: 0.09, green: 0.64, blue: 0.29, alpha: 1)])?.draw(in: r, angle: 90); return true }),
        ]
        for (name, cover) in covers {
            let d = ScratchDefaults.make("filchr.snap4"); d.removePersistentDomain(forName: "filchr.snap4")
            let cacheDir = FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: cacheDir) }
            let player = PlayerStub()
            player.current = NowPlaying(track: Track(id: name, title: "Ciranda, Cirandinha", artist: "Domínio público", album: "Cantigas", duration: 120, artworkURL: URL(string: "https://x/\(name).png")), state: .playing, position: 22, volume: 65, shuffling: false, repeating: false)
            let music = MusicStore(provider: player, defaults: d, lyrics: LyricsStore(provider: StaticLyrics(l: lyrics), cache: LyricsCache(dir: cacheDir)), loadImage: { _ in cover })
            music.lyricsEnabled = true; music.refresh(); music.viewMode = .spotify
            for _ in 0..<100 where music.artwork == nil || music.lyrics.lyrics == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
            let notch = NotchMetrics(width: 190, height: 32)
            let store = SessionStore(provider: FakeProvider()); store.musicPill = true; store.isExpanded = true
            let size = NotchLayout().size(store.mode, notch: notch, sessions: [], extras: music.listExtras(pending: 0))
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music)
            }.frame(width: 560, height: size.height + 10)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/backdrop-\(name).png"))
            // pílula fechada
            store.isExpanded = false
            let closed = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music)
            }.frame(width: 400, height: 50)
            let rc = ImageRenderer(content: closed); rc.scale = 4
            let pngc = rc.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try pngc?.write(to: URL(fileURLWithPath: "\(dir)/backdrop-closed-\(name).png"))
            d.removePersistentDomain(forName: "filchr.snap4")
        }
    }
}

private struct NeverLyrics: LyricsProvider {
    func fetch(for track: Track) async -> LyricsResult { try? await Task.sleep(nanoseconds: 60_000_000_000); return .notFound }
}

@MainActor
final class StripCenteringTests: XCTestCase {
    /// Mede, no PNG renderizado, o centro dos botões (o círculo branco do play) e compara com o centro do cartão.
    private func playCenterOffset(_ music: MusicStore) throws -> Double {
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "1", project: "x", cwd: "/tmp", status: .working, startedAt: .now, updatedAt: .now)))
        store.isExpanded = true
        let size = NotchLayout().size(store.mode, notch: notch, sessions: store.ordered, extras: music.listExtras(pending: 0))
        let view = ZStack(alignment: .top) { Color(white: 0.16); NotchView(store: store, notch: notch, music: music) }.frame(width: 560, height: size.height + 4)
        let r = ImageRenderer(content: view); r.scale = 1
        let rep = try XCTUnwrap(r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!) })
        // linha do play: procura a faixa horizontal, perto do fim da pílula, onde há pixels quase brancos em grande área
        var best: (count: Int, minX: Int, maxX: Int, y: Int) = (0, 0, 0, 0)
        for y in Int(size.height) - 60 ..< Int(size.height) - 20 {
            var xs: [Int] = []
            for x in 0..<rep.pixelsWide { if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.redComponent > 0.95, c.greenComponent > 0.95, c.blueComponent > 0.95 { xs.append(x) } }
            if xs.count > best.count, let a = xs.first, let b = xs.last, b - a < 40 { best = (xs.count, a, b, y) }
        }
        XCTAssertGreaterThan(best.count, 5, "não achou o botão de play")
        let playCenter = Double(best.minX + best.maxX) / 2
        return playCenter - Double(rep.pixelsWide) / 2          // a pílula é centrada na imagem
    }

    private func store(provider: LyricsProvider, cache: LyricsCache) -> MusicStore {
        let d = ScratchDefaults.make("filchr.center.\(UUID().uuidString)")
        let player = PlayerStub()
        player.current = NowPlaying(track: Track(id: "c", title: "Uma música com um título bem comprido mesmo", artist: "Artista", album: "x", duration: 120, artworkURL: nil), state: .playing, position: 22, volume: 50, shuffling: false, repeating: false)
        let m = MusicStore(provider: player, defaults: d, lyrics: LyricsStore(provider: provider, cache: cache), loadImage: { _ in nil })
        m.viewMode = .mesclado; m.lyricsEnabled = true; m.refresh()
        return m
    }

    func testControlsStayCenteredWhileLyricsLoad() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let loading = store(provider: NeverLyrics(), cache: LyricsCache(dir: dir))
        XCTAssertEqual(loading.lyrics.state, .loading)
        let off = try playCenterOffset(loading)
        XCTAssertEqual(off, 0, accuracy: 3, "com a letra carregando, o play deve ficar no centro da pílula (desvio \(off) px)")
    }
    func testControlsStayCenteredWithLyricsOff() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let m = store(provider: NeverLyrics(), cache: LyricsCache(dir: dir))
        m.lyricsEnabled = false
        XCTAssertEqual(try playCenterOffset(m), 0, accuracy: 3)
    }
}
