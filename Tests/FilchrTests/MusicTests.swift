import SwiftUI
import XCTest
@testable import Filchr

private let sep = SpotifyProvider.separator

/// Resposta real do Spotify em pt_BR (decimal com vírgula, duração em ms).
private func raw(state: String = "playing", duration: String = "133000", position: String = "96,190002441406",
                 volume: String = "100", shuffling: String = "false", repeating: String = "true") -> String {
    [state, "spotify:track:1IF3hx", "Stop Playing With Me", "Tyler, The Creator", "DON'T TAP THE GLASS",
     duration, position, volume, shuffling, repeating, "https://i.scdn.co/image/ab67616d0000b273"].joined(separator: sep)
}

final class SpotifyParseTests: XCTestCase {
    func testParsesPlayingTrack() throws {
        let n = try XCTUnwrap(SpotifyProvider.parse(raw()))
        XCTAssertEqual(n.track.title, "Stop Playing With Me")
        XCTAssertEqual(n.track.artist, "Tyler, The Creator")
        XCTAssertEqual(n.track.album, "DON'T TAP THE GLASS")
        XCTAssertEqual(n.track.id, "spotify:track:1IF3hx")
        XCTAssertEqual(n.track.artworkURL?.host, "i.scdn.co")
        XCTAssertTrue(n.isPlaying)
        XCTAssertTrue(n.repeating)
        XCTAssertFalse(n.shuffling)
        XCTAssertEqual(n.volume, 100)
    }
    func testDurationInMillisecondsBecomesSeconds() throws {
        XCTAssertEqual(try XCTUnwrap(SpotifyProvider.parse(raw())).track.duration, 133, accuracy: 0.001)
    }
    func testDurationAlreadyInSecondsIsKept() throws {
        XCTAssertEqual(try XCTUnwrap(SpotifyProvider.parse(raw(duration: "200"))).track.duration, 200, accuracy: 0.001)
    }
    func testDecimalCommaAndDot() throws {
        XCTAssertEqual(try XCTUnwrap(SpotifyProvider.parse(raw(position: "96,19"))).position, 96.19, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(SpotifyProvider.parse(raw(position: "96.19"))).position, 96.19, accuracy: 0.001)
    }
    func testPausedAndProgress() throws {
        let n = try XCTUnwrap(SpotifyProvider.parse(raw(state: "paused", position: "66,5")))
        XCTAssertEqual(n.state, .paused)
        XCTAssertEqual(n.progress, 0.5, accuracy: 0.001)
    }
    func testVolumeIsClamped() throws {
        XCTAssertEqual(try XCTUnwrap(SpotifyProvider.parse(raw(volume: "250"))).volume, 100)
        XCTAssertEqual(try XCTUnwrap(SpotifyProvider.parse(raw(volume: "-4"))).volume, 0)
    }
    func testStoppedAndGarbageGiveNil() {
        XCTAssertNil(SpotifyProvider.parse("stopped"))
        XCTAssertNil(SpotifyProvider.parse(""))
        XCTAssertNil(SpotifyProvider.parse("a\(sep)b"))
        XCTAssertNil(SpotifyProvider.parse(raw(duration: "abc")))
    }
    func testProgressWithoutDurationIsZero() {
        let t = Track(id: "x", title: "", artist: "", album: "", duration: 0, artworkURL: nil)
        XCTAssertEqual(NowPlaying(track: t, state: .playing, position: 5, volume: 50, shuffling: false, repeating: false).progress, 0)
    }
}

final class SpotifyProviderTests: XCTestCase {
    private func make(running: Bool, log: @escaping (String) -> Void = { _ in }, reply: String? = nil) -> SpotifyProvider {
        SpotifyProvider(isRunning: { running }, run: { log($0); return reply })
    }

    func testNeverRunsScriptWhenSpotifyIsClosed() {
        var calls = 0
        let p = make(running: false, log: { _ in calls += 1 })
        XCTAssertNil(p.snapshot())
        p.playPause(); p.next(); p.previous(); p.setVolume(10); p.setShuffling(true); p.setRepeating(true); p.seek(to: 3)
        XCTAssertEqual(calls, 0, "abrir o Spotify escondido seria uma surpresa")
    }
    func testSnapshotReadsAndParses() {
        XCTAssertEqual(make(running: true, reply: raw()).snapshot()?.track.title, "Stop Playing With Me")
    }
    func testSnapshotNilWhenScriptFails() {
        XCTAssertNil(make(running: true, reply: nil).snapshot())
    }
    func testCommandsBuildTheExpectedScripts() {
        var sent: [String] = []
        let p = make(running: true, log: { sent.append($0) })
        p.playPause(); p.next(); p.previous(); p.setVolume(150); p.setShuffling(true); p.setRepeating(false); p.seek(to: 12.34)
        XCTAssertEqual(sent, [
            "tell application \"Spotify\" to playpause",
            "tell application \"Spotify\" to next track",
            "tell application \"Spotify\" to previous track",
            "tell application \"Spotify\" to set sound volume to 100",
            "tell application \"Spotify\" to set shuffling to true",
            "tell application \"Spotify\" to set repeating to false",
            "tell application \"Spotify\" to set player position to 12.3",
        ])
    }
}

private final class FakeMusic: MusicProvider {
    var current: NowPlaying?
    var log: [String] = []
    func snapshot() -> NowPlaying? { current }
    func playPause() {
        log.append("playpause")
        guard let c = current else { return }
        current?.state = c.state == .playing ? .paused : .playing
    }
    func next() { log.append("next") }
    func previous() { log.append("previous") }
    func setVolume(_ p: Int) { log.append("volume \(p)"); current?.volume = p }
    func setShuffling(_ on: Bool) { log.append("shuffle \(on)"); current?.shuffling = on }
    func setRepeating(_ on: Bool) { log.append("repeat \(on)"); current?.repeating = on }
    func seek(to s: TimeInterval) { log.append("seek \(Int(s))"); current?.position = s }
}

@MainActor
final class MusicStoreTests: XCTestCase {
    private func track() -> NowPlaying {
        NowPlaying(track: Track(id: "t1", title: "A", artist: "B", album: "C", duration: 200, artworkURL: nil),
                   state: .playing, position: 10, volume: 50, shuffling: false, repeating: false)
    }

    func testRefreshPublishesAndClears() {
        let fake = FakeMusic(); fake.current = track()
        let store = MusicStore(provider: fake)
        XCTAssertNil(store.nowPlaying)
        store.refresh()
        XCTAssertEqual(store.nowPlaying?.track.title, "A")
        fake.current = nil
        store.refresh()
        XCTAssertNil(store.nowPlaying)
    }
    func testCommandsGoToProviderAndRefresh() {
        let fake = FakeMusic(); fake.current = track()
        let store = MusicStore(provider: fake)
        store.refresh()
        store.playPause()
        XCTAssertEqual(store.nowPlaying?.state, .paused)
        store.setVolume(20)
        XCTAssertEqual(store.nowPlaying?.volume, 20)
        store.toggleShuffle(); store.toggleRepeat()
        XCTAssertEqual(store.nowPlaying?.shuffling, true)
        XCTAssertEqual(store.nowPlaying?.repeating, true)
        store.seek(toFraction: 0.5)
        XCTAssertEqual(store.nowPlaying?.position ?? 0, 100, accuracy: 0.01)
        XCTAssertEqual(fake.log, ["playpause", "volume 20", "shuffle true", "repeat true", "seek 100"])
    }
    func testTogglesDoNothingWithoutMusic() {
        let fake = FakeMusic()
        let store = MusicStore(provider: fake)
        store.toggleShuffle(); store.toggleRepeat(); store.seek(toFraction: 0.5)
        XCTAssertTrue(fake.log.isEmpty)
    }
    func testStopClearsState() {
        let fake = FakeMusic(); fake.current = track()
        let store = MusicStore(provider: fake)
        store.start(every: 60)
        XCTAssertNotNil(store.nowPlaying)
        store.stop()
        XCTAssertNil(store.nowPlaying)
    }
}

private func solid(_ c: NSColor, side: CGFloat = 40) -> NSImage {
    let img = NSImage(size: NSSize(width: side, height: side))
    img.lockFocus(); c.setFill(); NSRect(x: 0, y: 0, width: side, height: side).fill(); img.unlockFocus()
    return img
}

final class DominantColorTests: XCTestCase {
    private func px(_ r: Double, _ g: Double, _ b: Double, _ n: Int) -> [RGB] { Array(repeating: RGB(r: r, g: g, b: b), count: n) }

    func testSolidRedStaysRed() throws {
        let c = try XCTUnwrap(DominantColor.pick(from: px(0.9, 0.1, 0.1, 50)))
        XCTAssertEqual(c.r, 0.9, accuracy: 0.01); XCTAssertEqual(c.g, 0.1, accuracy: 0.01)
    }
    func testMostFrequentHueWins() throws {
        let c = try XCTUnwrap(DominantColor.pick(from: px(0.1, 0.3, 0.9, 70) + px(0.95, 0.5, 0.1, 30)))
        XCTAssertGreaterThan(c.b, c.r, "azul (70%) deve ganhar do laranja (30%)")
    }
    func testGraysAndBlacksAreIgnoredWhenThereIsColor() throws {
        let c = try XCTUnwrap(DominantColor.pick(from: px(0, 0, 0, 80) + px(1, 1, 1, 60) + px(0.2, 0.8, 0.3, 10)))
        XCTAssertGreaterThan(c.g, c.r); XCTAssertGreaterThan(c.g, c.b)
    }
    func testColorlessCoverGivesLightGray() throws {
        let c = try XCTUnwrap(DominantColor.pick(from: px(0.1, 0.1, 0.1, 40) + px(0.4, 0.4, 0.4, 40)))
        XCTAssertEqual(c.r, c.g, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(c.r, 0.7)
    }
    func testTooDarkColorIsLiftedKeepingItsHue() throws {
        let c = try XCTUnwrap(DominantColor.pick(from: px(0.05, 0.05, 0.3, 50)))
        XCTAssertEqual(c.hsv.v, DominantColor.floorBrightness, accuracy: 0.01)
        XCTAssertGreaterThan(c.b, c.r)
    }
    func testBrightColorIsNotTouched() throws {
        let c = try XCTUnwrap(DominantColor.pick(from: px(0.2, 0.8, 0.3, 50)))
        XCTAssertEqual(c.g, 0.8, accuracy: 0.01)
    }
    func testEmptyGivesNil() { XCTAssertNil(DominantColor.pick(from: [])) }

    func testFromRealImage() throws {
        let c = try XCTUnwrap(DominantColor.of(solid(NSColor(srgbRed: 0.1, green: 0.8, blue: 0.3, alpha: 1))))
        XCTAssertGreaterThan(c.g, 0.6); XCTAssertLessThan(c.r, 0.3)
    }
    func testVividStrengthensDullColorsKeepingHue() {
        let dull = RGB(r: 0.55, g: 0.35, b: 0.45)                 // rosa apagado, como o de uma capa escura
        let v = dull.vivid
        XCTAssertGreaterThanOrEqual(v.hsv.v, RGB.vividBrightness - 0.001)
        XCTAssertGreaterThanOrEqual(v.hsv.s, RGB.vividSaturation - 0.001)
        XCTAssertEqual(v.hsv.h, dull.hsv.h, accuracy: 0.01, "o tom não muda")
    }
    func testVividKeepsAlreadyStrongColorsAndGrays() {
        let strong = RGB(r: 0.1, g: 0.9, b: 0.3)
        XCTAssertEqual(strong.vivid.hsv.v, strong.hsv.v, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(strong.vivid.hsv.s, strong.hsv.s)
        let gray = RGB(r: 0.5, g: 0.5, b: 0.5).vivid
        XCTAssertEqual(gray.r, gray.g, accuracy: 0.001); XCTAssertEqual(gray.g, gray.b, accuracy: 0.001)
    }
    func testHsvRoundTrip() {
        let c = RGB(r: 0.9, g: 0.4, b: 0.2), h = c.hsv, back = RGB(h: h.h, s: h.s, v: h.v)
        XCTAssertEqual(back.r, c.r, accuracy: 0.001); XCTAssertEqual(back.g, c.g, accuracy: 0.001); XCTAssertEqual(back.b, c.b, accuracy: 0.001)
    }
}

@MainActor
final class MusicArtworkTests: XCTestCase {
    private func playing(_ id: String, art: String) -> NowPlaying {
        NowPlaying(track: Track(id: id, title: id, artist: "x", album: "y", duration: 100, artworkURL: URL(string: art)),
                   state: .playing, position: 1, volume: 50, shuffling: false, repeating: false)
    }
    private func wait(_ cond: @autoclosure () -> Bool) async {
        for _ in 0..<100 where !cond() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testDownloadsOncePerCoverAndComputesColor() async {
        var downloads = 0
        let fake = FakeMusic(); fake.current = playing("a", art: "https://x/a.png")
        let store = MusicStore(provider: fake, loadImage: { _ in downloads += 1; return solid(NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)) })
        store.refresh()
        await wait(store.artwork != nil)
        XCTAssertNotNil(store.artwork)
        XCTAssertGreaterThan(store.artwork?.dominant.r ?? 0, 0.7)
        store.refresh(); store.refresh()                       // mesma faixa: nada de novo
        XCTAssertEqual(downloads, 1)
        fake.current = playing("b", art: "https://x/b.png"); store.refresh()
        await wait(downloads == 2)
        fake.current = playing("a", art: "https://x/a.png"); store.refresh()   // voltou: vem do cache
        XCTAssertNotNil(store.artwork)
        XCTAssertEqual(downloads, 2)
    }
    func testStaleDownloadIsDiscarded() async {
        let fake = FakeMusic(); fake.current = playing("a", art: "https://x/slow.png")
        let store = MusicStore(provider: fake, loadImage: { url in
            if url.lastPathComponent == "slow.png" { try? await Task.sleep(nanoseconds: 150_000_000) }
            return solid(NSColor(srgbRed: 0.1, green: 0.1, blue: 0.9, alpha: 1))
        })
        store.refresh()
        fake.current = playing("b", art: "https://x/fast.png"); store.refresh()
        await wait(store.artwork != nil)
        try? await Task.sleep(nanoseconds: 250_000_000)         // deixa a lenta terminar
        XCTAssertEqual(store.artwork.map { $0.dominant.b > 0.5 }, true)
        XCTAssertEqual(store.nowPlaying?.track.id, "b")
    }
    func testNoMusicClearsArtwork() async {
        let fake = FakeMusic(); fake.current = playing("a", art: "https://x/a.png")
        let store = MusicStore(provider: fake, loadImage: { _ in solid(.red) })
        store.refresh(); await wait(store.artwork != nil)
        fake.current = nil; store.refresh()
        XCTAssertNil(store.artwork)
    }
}

@MainActor
final class MusicSnapshotTests: XCTestCase {
    /// SNAPSHOT_DIR gera a pílula fechada com a capa e as barras (tocando e pausado).
    func testRenderClosedPill() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let cover = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.75, green: 0.09, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.3, green: 0.11, blue: 0.58, alpha: 1)])?.draw(in: r, angle: -45)
            return true
        }
        for (name, state) in [("music-playing", PlaybackState.playing), ("music-paused", .paused)] {
            let fake = FakeMusic()
            fake.current = NowPlaying(track: Track(id: "a", title: "Stop Playing With Me", artist: "Tyler, The Creator", album: "x", duration: 133, artworkURL: URL(string: "https://x/a.png")),
                                      state: state, position: 40, volume: 100, shuffling: false, repeating: false)
            let music = MusicStore(provider: fake, loadImage: { _ in cover })
            music.refresh()
            for _ in 0..<50 where music.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
            let store = SessionStore(provider: FakeProvider())
            store.apply(.upsert(AgentSession(id: "1", project: "agent-notch", cwd: "/tmp", status: .working, toolName: "Bash", command: "swift build", startedAt: .now, updatedAt: .now)))
            store.apply(.upsert(AgentSession(id: "2", project: "api", cwd: "/tmp", status: .working, toolName: "Bash", command: "x", startedAt: .now, updatedAt: .now)))
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: NotchMetrics(width: 190, height: 32), music: music)
            }.frame(width: 400, height: 60)
            let r = ImageRenderer(content: view); r.scale = 4
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}

@MainActor
final class ViewModeTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "filchr.tests.\(UUID().uuidString)"
        let d = ScratchDefaults.make(name)
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }
    private func music(_ d: UserDefaults, playing: Bool = true) -> (MusicStore, FakeMusic) {
        let fake = FakeMusic()
        if playing {
            fake.current = NowPlaying(track: Track(id: "a", title: "A", artist: "B", album: "C", duration: 200, artworkURL: nil),
                                      state: .playing, position: 10, volume: 50, shuffling: false, repeating: false)
        }
        let m = MusicStore(provider: fake, defaults: d, loadImage: { _ in nil })
        m.refresh()
        return (m, fake)
    }

    func testDefaultIsClaudeOnly() {
        let (m, _) = music(defaults())
        XCTAssertEqual(m.viewMode, .claude)
        XCTAssertEqual(m.effectiveMode, .claude)
        XCTAssertFalse(m.showsMusic)
        XCTAssertEqual(m.listExtras, ListExtras(tabs: true, strip: false), "há música: a barra de abas aparece, mas a lista segue só Claude")
    }
    func testMesclado() {
        let (m, _) = music(defaults())
        m.viewMode = .mesclado
        XCTAssertTrue(m.showsMusic)
        XCTAssertEqual(m.listExtras, ListExtras(tabs: true, strip: true))
    }
    func testChoiceIsRememberedAcrossLaunches() {
        let d = defaults()
        let (a, _) = music(d)
        a.viewMode = .mesclado
        let (b, _) = music(d)
        XCTAssertEqual(b.viewMode, .mesclado)
    }
    func testWithoutMusicEverythingIsClaudeButChoiceIsKept() {
        let d = defaults()
        let (m, fake) = music(d)
        m.viewMode = .mesclado
        fake.current = nil; m.refresh()
        XCTAssertEqual(m.effectiveMode, .claude)
        XCTAssertFalse(m.showsMusic)
        XCTAssertEqual(m.listExtras, .none)
        XCTAssertEqual(m.availableModes, [.claude])
        XCTAssertEqual(m.viewMode, .mesclado, "a escolha volta quando a música volta")
        fake.current = NowPlaying(track: Track(id: "b", title: "", artist: "", album: "", duration: 1, artworkURL: nil), state: .paused, position: 0, volume: 1, shuffling: false, repeating: false)
        m.refresh()
        XCTAssertEqual(m.effectiveMode, .mesclado)
    }
    func testInvalidStoredValueFallsBack() {
        let d = defaults(); d.set("lixo", forKey: MusicStore.viewModeKey)
        XCTAssertEqual(music(d).0.viewMode, .claude)
    }
}

final class MusicLayoutTests: XCTestCase {
    func testListGrowsWithTabsAndStrip() {
        let layout = NotchLayout(), notch = NotchMetrics(width: 190, height: 32)
        let s = (1...3).map { AgentSession(id: "\($0)", project: "p", cwd: "/", status: .working, startedAt: .now, updatedAt: .now) }
        let base = layout.size(.expanded, notch: notch, sessions: s)
        let tabs = layout.size(.expanded, notch: notch, sessions: s, extras: ListExtras(tabs: true))
        let both = layout.size(.expanded, notch: notch, sessions: s, extras: ListExtras(tabs: true, strip: true))
        XCTAssertEqual(tabs.height - base.height, NotchLayout.tabBar + NotchLayout.listGap)
        XCTAssertEqual(both.height - tabs.height, 8 + NotchLayout.musicStrip)
        XCTAssertEqual(both.width, base.width)
    }
    func testWindowIsAlwaysBigEnoughForTheBiggestList() {
        let notch = NotchMetrics(width: 190, height: 32), m = NotchLayout(.maximum)
        let s = (1...m.maxRows + 2).map { AgentSession(id: "\($0)", project: "p", cwd: "/", status: .waitingApproval, toolName: "Bash", command: "rm -rf x", startedAt: .now, updatedAt: .now) }
        let biggest = m.size(.expanded, notch: notch, sessions: s, extras: ListExtras(tabs: true, strip: true))
        XCTAssertLessThanOrEqual(biggest.height, NotchLayout.windowSize(notch: notch).height)
    }
    func testTimeFormat() {
        XCTAssertEqual(ProgressLine.format(0), "0:00")
        XCTAssertEqual(ProgressLine.format(84.9), "1:24")
        XCTAssertEqual(ProgressLine.format(200), "3:20")
        XCTAssertEqual(ProgressLine.format(3725), "62:05")
        XCTAssertEqual(ProgressLine.format(-3), "0:00")
    }
}

@MainActor
final class MusicListSnapshotTests: XCTestCase {
    func testRenderMesclado() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let cover = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.75, green: 0.09, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.3, green: 0.11, blue: 0.58, alpha: 1)])?.draw(in: r, angle: -45)
            return true
        }
        let d = ScratchDefaults.make("filchr.snap"); d.removePersistentDomain(forName: "filchr.snap")
        let fake = FakeMusic()
        fake.current = NowPlaying(track: Track(id: "a", title: "Stop Playing With Me", artist: "Tyler, The Creator", album: "x", duration: 133, artworkURL: URL(string: "https://x/a.png")),
                                  state: .playing, position: 84, volume: 100, shuffling: false, repeating: false)
        let music = MusicStore(provider: fake, defaults: d, loadImage: { _ in cover })
        music.refresh()
        for _ in 0..<50 where music.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let store = SessionStore(provider: FakeProvider())
        for (i, n) in ["Filchr", "api-pedidos", "Acme"].enumerated() {
            store.apply(.upsert(AgentSession(id: "\(i)", project: n, cwd: "/tmp", status: i == 0 ? .working : .done, toolName: "Bash", command: "swift build", message: "Concluído: testes passando", startedAt: .now.addingTimeInterval(-600), updatedAt: .now.addingTimeInterval(-90))))
        }
        store.apply(.usage(UsageInfo(fiveHour: 0.62, fiveHourResetsAt: .now.addingTimeInterval(8280), sevenDay: 0.43, sevenDayResetsAt: .now.addingTimeInterval(90000))))
        store.isExpanded = true
        for (name, mode) in [("music-list-claude", ViewMode.claude), ("music-list-mesclado", .mesclado)] {
            music.viewMode = mode
            let notch = NotchMetrics(width: 190, height: 32)
            let size = NotchLayout().size(store.mode, notch: notch, sessions: store.ordered, extras: music.listExtras)
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music)
            }.frame(width: 560, height: size.height + 10)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        d.removePersistentDomain(forName: "filchr.snap")
    }
}

@MainActor
final class SpotifyModeTests: XCTestCase {
    private func sess(_ id: String, _ st: AgentStatus = .working, idle: Bool = false) -> AgentSession {
        var s = AgentSession(id: id, project: "p", cwd: "/", status: st, toolName: "Bash", command: "x", startedAt: .now, updatedAt: .now)
        s.idleHidden = idle
        return s
    }

    func testPillModeWithMusicPill() {
        let s = SessionStore(provider: FakeProvider())
        XCTAssertEqual(s.mode, .hidden)
        s.musicPill = true
        XCTAssertEqual(s.mode, .extended, "só Spotify: a pílula existe sem sessões")
        s.isExpanded = true
        XCTAssertEqual(s.mode, .expanded)
        s.isExpanded = false
        s.apply(.upsert(sess("1", .waitingApproval)))
        XCTAssertEqual(s.mode, .mini, "pedido do Claude passa por cima")
    }
    func testIdleSessionsDoNotHidePillWhileMusicIsShown() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(sess("1", .done, idle: true)))
        XCTAssertEqual(s.mode, .hidden)
        s.musicPill = true
        XCTAssertEqual(s.mode, .extended)
    }
    func testHasContent() {
        let s = SessionStore(provider: FakeProvider())
        XCTAssertFalse(s.hasContent)
        s.musicPill = true
        XCTAssertTrue(s.hasContent)
    }
    func testWantsPillOnlyInMusicModesWithMusic() {
        XCTAssertTrue(MusicStore.wantsPill(hasMusic: true, mode: .spotify))
        XCTAssertFalse(MusicStore.wantsPill(hasMusic: false, mode: .spotify))
        XCTAssertTrue(MusicStore.wantsPill(hasMusic: true, mode: .mesclado), "Mesclado também mantém a pílula com música")
        XCTAssertFalse(MusicStore.wantsPill(hasMusic: false, mode: .mesclado))
        XCTAssertFalse(MusicStore.wantsPill(hasMusic: true, mode: .claude))
    }
    func testAllThreeTabsWhenThereIsMusic() {
        let d = ScratchDefaults.make("filchr.t3"); d.removePersistentDomain(forName: "filchr.t3")
        let fake = FakeMusic()
        fake.current = NowPlaying(track: Track(id: "a", title: "A", artist: "B", album: "C", duration: 200, artworkURL: nil), state: .playing, position: 1, volume: 50, shuffling: true, repeating: false)
        let m = MusicStore(provider: fake, defaults: d, loadImage: { _ in nil })
        m.refresh()
        XCTAssertEqual(m.availableModes, [.claude, .mesclado, .spotify])
        m.viewMode = .spotify
        XCTAssertEqual(m.listExtras(pending: 0), ListExtras(tabs: true, strip: false, player: true, banner: false))
        XCTAssertEqual(m.listExtras(pending: 2), ListExtras(tabs: true, strip: false, player: true, banner: true))
        m.viewMode = .mesclado
        XCTAssertFalse(m.listExtras(pending: 2).banner, "o aviso só existe na aba Spotify")
        d.removePersistentDomain(forName: "filchr.t3")
    }
    func testPlayerSizeIgnoresSessions() {
        let layout = NotchLayout(), notch = NotchMetrics(width: 190, height: 32)
        let none = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, player: true))
        let many = layout.size(.expanded, notch: notch, sessions: (1...4).map { _ in sess("x") }, extras: ListExtras(tabs: true, player: true))
        XCTAssertEqual(none, many)
        let banner = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(tabs: true, player: true, banner: true))
        XCTAssertEqual(banner.height - none.height, NotchLayout.banner + 8)
        XCTAssertLessThanOrEqual(banner.height, NotchLayout.windowSize(notch: notch).height)
    }
    func testVolumePercentIsClamped() {
        XCTAssertEqual(VolumeSlider.percent(x: 32, width: 64), 50)
        XCTAssertEqual(VolumeSlider.percent(x: -10, width: 64), 0)
        XCTAssertEqual(VolumeSlider.percent(x: 999, width: 64), 100)
        XCTAssertEqual(VolumeSlider.percent(x: 5, width: 0), 100, "largura zero não pode dividir por zero")
    }
}

@MainActor
final class SpotifySnapshotTests: XCTestCase {
    func testRenderSpotifyMode() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let cover = NSImage(size: NSSize(width: 200, height: 200), flipped: false) { r in
            NSGradient(colors: [NSColor(srgbRed: 0.96, green: 0.62, blue: 0.04, alpha: 1), NSColor(srgbRed: 0.75, green: 0.09, blue: 0.36, alpha: 1), NSColor(srgbRed: 0.3, green: 0.11, blue: 0.58, alpha: 1)])?.draw(in: r, angle: -45)
            return true
        }
        let d = ScratchDefaults.make("filchr.snap2"); d.removePersistentDomain(forName: "filchr.snap2")
        let fake = FakeMusic()
        fake.current = NowPlaying(track: Track(id: "a", title: "Stop Playing With Me", artist: "Tyler, The Creator", album: "x", duration: 133, artworkURL: URL(string: "https://x/a.png")),
                                  state: .playing, position: 84, volume: 65, shuffling: true, repeating: false)
        let music = MusicStore(provider: fake, defaults: d, loadImage: { _ in cover })
        music.refresh()
        for _ in 0..<50 where music.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        music.viewMode = .spotify
        let notch = NotchMetrics(width: 190, height: 32)
        do {      // a música no topo da tela cheia
            let view = FullscreenPlayer(music: music).padding(14).frame(width: 640).background(Color(white: 0.04)).environment(\.colorScheme, .dark)
            let r = ImageRenderer(content: view); r.scale = 2
            try r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }?.write(to: URL(fileURLWithPath: "\(dir)/fullscreen-player.png"))
        }

        func musicRegistry(_ store: SessionStore) -> ModuleRegistry {      // música ligada sem mexer nas preferências reais
            let r = ModuleRegistry(defaults: d)
            r.register(ModuleInfo(id: .agents, title: "Agentes", symbol: "agents"), source: AgentsAlertSource(store: store))
            r.register(ModuleInfo(id: .music, title: "Música", symbol: "music"), source: MusicAlertSource(music: music))
            return r
        }
        func render(_ name: String, _ store: SessionStore, width: CGFloat = 560, extra: CGFloat = 10) throws {
            let size = NotchLayout().size(store.mode, notch: notch, sessions: store.ordered, extras: music.listExtras(pending: store.pending.count))
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music)
            }.environment(\.modules, musicRegistry(store)).frame(width: width, height: size.height + extra)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        // sem sessões: só música
        let alone = SessionStore(provider: FakeProvider()); alone.musicPill = true
        try render("spotify-closed", alone, width: 400, extra: 6)
        alone.isExpanded = true
        try render("spotify-open", alone)
        // com pedido do Claude esperando
        let busy = SessionStore(provider: FakeProvider()); busy.musicPill = true
        busy.apply(.upsert(AgentSession(id: "1", project: "agent-notch", cwd: "/tmp", status: .waitingApproval, toolName: "Bash", command: "swift build", startedAt: .now, updatedAt: .now)))
        busy.isExpanded = true
        try render("spotify-banner", busy)
        d.removePersistentDomain(forName: "filchr.snap2")
    }
}

@MainActor
final class MusicSettingsTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "filchr.tests.\(UUID().uuidString)"
        let d = ScratchDefaults.make(name)
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        return d
    }

    func testDefaults() {
        let s = LayoutSettings()
        XCTAssertFalse(s.musicEnabled, "a função nasce desligada: nada de pedir permissão sem o usuário querer")
        XCTAssertTrue(s.musicBarsAlbumColor)
        XCTAssertFalse(s.musicProgressAlbumColor)
        XCTAssertFalse(s.musicVolumeAlbumColor)
    }
    func testSavedAndReloaded() {
        let d = defaults()
        let a = Preferences(defaults: d)
        a.settings.musicEnabled = true; a.settings.musicBarsAlbumColor = false; a.settings.musicVolumeAlbumColor = true
        let b = Preferences(defaults: d)
        XCTAssertTrue(b.settings.musicEnabled)
        XCTAssertFalse(b.settings.musicBarsAlbumColor)
        XCTAssertTrue(b.settings.musicVolumeAlbumColor)
    }
    func testOldSettingsFileKeepsWhatItHasAndDefaultsTheRest() throws {
        let old = #"{"listWidth": 500, "soundOn": false}"#.data(using: .utf8)!
        let s = try JSONDecoder().decode(LayoutSettings.self, from: old)
        XCTAssertEqual(s.listWidth, 500)
        XCTAssertFalse(s.soundOn)
        XCTAssertFalse(s.musicEnabled)
        XCTAssertTrue(s.musicBarsAlbumColor)
    }
    func testResetMusicGroupOnly() {
        let p = Preferences(defaults: defaults())
        p.settings.musicEnabled = true; p.settings.musicBarsAlbumColor = false; p.settings.maxRows = 7
        p.reset(.music)
        XCTAssertFalse(p.settings.musicEnabled)
        XCTAssertTrue(p.settings.musicBarsAlbumColor)
        XCTAssertEqual(p.settings.maxRows, 7, "outros grupos ficam como estão")
    }
    func testColorsFollowSettings() async {
        let fake = FakeMusic()
        fake.current = NowPlaying(track: Track(id: "a", title: "", artist: "", album: "", duration: 100, artworkURL: URL(string: "https://x/a.png")),
                                  state: .playing, position: 1, volume: 50, shuffling: false, repeating: false)
        let store = MusicStore(provider: fake, defaults: defaults(), loadImage: { _ in solid(NSColor(srgbRed: 0.1, green: 0.7, blue: 0.2, alpha: 1)) })
        store.refresh()
        for _ in 0..<100 where store.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let album = store.artwork!.dominant.vivid.color
        var s = LayoutSettings()
        s.musicBarsAlbumColor = true; s.musicProgressAlbumColor = false; s.musicVolumeAlbumColor = true
        XCTAssertEqual(store.color(.bars, settings: s), album)
        XCTAssertEqual(store.color(.progress, settings: s), Color.white.opacity(0.85))
        XCTAssertEqual(store.color(.volume, settings: s), album)
        XCTAssertEqual(store.color(.bars, playing: false, settings: s), album, "pausado também usa a cor do álbum")
        s.musicBarsAlbumColor = false
        XCTAssertEqual(store.color(.bars, settings: s), Color.white.opacity(0.85))
        XCTAssertEqual(store.color(.bars, playing: false, settings: s), Color.white.opacity(0.6), "no branco, pausado é mais apagado")
    }
    func testColorFallsBackToWhiteWhileCoverLoads() {
        let store = MusicStore(provider: NoMusicProvider(), defaults: defaults(), loadImage: { _ in nil })
        var s = LayoutSettings(); s.musicProgressAlbumColor = true
        XCTAssertEqual(store.color(.progress, settings: s), Color.white.opacity(0.85))
    }
}
