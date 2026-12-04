import SwiftUI
import XCTest
@testable import Filchr

@MainActor
final class HoverAccentTests: XCTestCase {
    private func make() async -> MusicStore {
        let d = ScratchDefaults.make("filchr.hv.\(UUID().uuidString)")
        let p = PlayerStub2()
        p.current = NowPlaying(track: Track(id: "a", title: "A", artist: "B", album: "C", duration: 100, artworkURL: URL(string: "https://x/a.png")), state: .playing, position: 1, volume: 50, shuffling: false, repeating: false)
        let cache = LyricsCache(dir: FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString)"))
        let m = MusicStore(provider: p, defaults: d, lyrics: LyricsStore(provider: NoLyrics(), cache: cache), loadImage: { _ in
            let img = NSImage(size: NSSize(width: 40, height: 40)); img.lockFocus(); NSColor(srgbRed: 0.1, green: 0.7, blue: 0.3, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 40, height: 40).fill(); img.unlockFocus(); return img })
        m.refresh()
        for _ in 0..<100 where m.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        return m
    }

    func testAccentIsTheAlbumColorWhenEnabled() async {
        let m = await make()
        var s = LayoutSettings()
        XCTAssertEqual(m.hoverAccent(settings: s), m.artwork?.dominant.vivid.color)
        s.musicBarsAlbumColor = false
        XCTAssertNil(m.hoverAccent(settings: s), "cor do álbum desligada: o hover fica no branco")
    }
    func testNoAccentWithoutCover() {
        let m = MusicStore(provider: NoMusicProvider(), defaults: ScratchDefaults.make("filchr.hv.\(UUID().uuidString)"), loadImage: { _ in nil })
        XCTAssertNil(m.hoverAccent(settings: LayoutSettings()))
    }
}

private final class PlayerStub2: MusicProvider {
    var current: NowPlaying?
    func snapshot() -> NowPlaying? { current }
    func playPause() {}; func next() {}; func previous() {}
    func setVolume(_ p: Int) {}; func setShuffling(_ on: Bool) {}; func setRepeating(_ on: Bool) {}; func seek(to s: TimeInterval) {}
}
private struct NoLyrics: LyricsProvider { func fetch(for track: Track) async -> LyricsResult { .notFound } }

final class RowHoverTintTests: XCTestCase {
    func testEachStatusHasItsOwnTintMatchingTheListDot() {
        XCTAssertEqual(SessionRow.hoverTint(.working), Color.info)
        XCTAssertEqual(SessionRow.hoverTint(.waitingApproval), Color.claude)
        XCTAssertEqual(SessionRow.hoverTint(.done), Color.alertGreen)
        XCTAssertEqual(SessionRow.hoverTint(.error), Color.bad)
    }
}

final class BackgroundCursorTests: XCTestCase {
    func testTheSystemSymbolsThatEnableTheCursorExistOnThisMac() {
        let h = dlopen(nil, RTLD_NOW)
        XCTAssertNotNil(dlsym(h, "CGSMainConnectionID"), "sem isso a mãozinha não funciona com o app em segundo plano")
        XCTAssertNotNil(dlsym(h, "CGSSetConnectionProperty"))
        BackgroundCursor.enable()          // não pode quebrar
    }
}

@MainActor
final class HoverFieldMathTests: XCTestCase {
    func testScreenPointToPillPoint() {
        // painel no topo da tela: origem do macOS é embaixo; a da pílula é em cima
        let frame = CGRect(x: 500, y: 600, width: 400, height: 300)      // topo em y = 900
        let p = HoverField.contentPoint(screenMouse: CGPoint(x: 520, y: 880), panelFrame: frame)
        XCTAssertEqual(p, CGPoint(x: 20, y: 20))
        XCTAssertEqual(HoverField.contentPoint(screenMouse: CGPoint(x: 500, y: 900), panelFrame: frame), .zero)
        XCTAssertEqual(HoverField.contentPoint(screenMouse: CGPoint(x: 900, y: 600), panelFrame: frame), CGPoint(x: 400, y: 300))
    }
}

@MainActor
final class HoverFieldTests: XCTestCase {
    func testOverPointerFollowsTheRegisteredFrames() {
        let f = HoverField()
        let a = UUID(), b = UUID()
        f.setPointerFrame(a, CGRect(x: 10, y: 10, width: 50, height: 20))
        f.setPointerFrame(b, CGRect(x: 100, y: 10, width: 50, height: 20))
        XCTAssertFalse(f.overPointer, "sem mouse na pílula")
        f.update(mouse: CGPoint(x: 20, y: 15)); XCTAssertTrue(f.overPointer)
        f.update(mouse: CGPoint(x: 80, y: 15)); XCTAssertFalse(f.overPointer, "entre dois botões")
        f.update(mouse: CGPoint(x: 120, y: 15)); XCTAssertTrue(f.overPointer)
        f.setPointerFrame(b, nil); XCTAssertFalse(f.overPointer, "o botão saiu da tela")
        f.update(mouse: nil); XCTAssertFalse(f.overPointer)
    }

    /// Ponta a ponta: uma view real recebe a posição do mouse pelo campo e avisa que entrou e saiu.
    func testAViewHearsTheMouseThroughTheField() {
        struct Probe: View {
            var report: (Bool) -> Void
            var body: some View {
                Color.red.frame(width: 100, height: 40).hoverTracking(pointer: true, report)
                    .frame(width: 300, height: 200, alignment: .topLeading)
                    .coordinateSpace(name: HoverField.space)
            }
        }
        var log: [Bool] = []
        let host = NSHostingView(rootView: Probe { log.append($0) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        spin()
        HoverField.shared.update(mouse: CGPoint(x: 50, y: 20)); spin()
        XCTAssertEqual(log, [true], "o mouse entrou na área")
        HoverField.shared.update(mouse: CGPoint(x: 250, y: 150)); spin()
        XCTAssertEqual(log, [true, false], "e saiu")
        HoverField.shared.update(mouse: nil); spin()
        XCTAssertEqual(log, [true, false], "fora da pílula não repete o aviso")
        window.orderOut(nil)
    }
}

@MainActor
final class MinimumRowsTests: XCTestCase {
    func testTheListCanShrinkToOneRow() {
        XCTAssertEqual(LayoutSettings.maxRowsRange.lowerBound, 1)
        var s = LayoutSettings(); s.maxRows = 1
        XCTAssertEqual(s.clamped().maxRows, 1, "uma linha é permitida")
        s.maxRows = 0
        XCTAssertEqual(s.clamped().maxRows, 1, "abaixo do mínimo volta a 1")
    }
    func testOneRowListStillHasARoomForTheMoreLabel() {
        let layout = NotchLayout(LayoutSettings(maxRows: 1)), notch = NotchMetrics(width: 190, height: 32)
        let two = (1...2).map { AgentSession(id: "\($0)", project: "p", cwd: "/", status: .working, startedAt: .now, updatedAt: .now) }
        let one = layout.size(.expanded, notch: notch, sessions: [two[0]])
        let overflow = layout.size(.expanded, notch: notch, sessions: two)
        XCTAssertEqual(overflow.height - one.height, 8 + 16, "com sessões sobrando, entra a linha do mais N")
    }
    func testSavedFileWithOneRowSurvivesReload() {
        let name = "filchr.rows.\(UUID().uuidString)"
        let d = ScratchDefaults.make(name)
        addTeardownBlock { d.removePersistentDomain(forName: name) }
        Preferences(defaults: d).settings.maxRows = 1
        XCTAssertEqual(Preferences(defaults: d).settings.maxRows, 1)
    }
}

@MainActor
final class HoverClipTests: XCTestCase {
    /// Um item rolado para fora da área visível não pode sentir o mouse (senão, hover fantasma sobre o que está por cima).
    func testItemsOutsideTheScrollViewportDoNotHearTheMouse() {
        struct Probe: View {
            var report: (Bool) -> Void
            var body: some View {
                VStack(spacing: 0) {
                    Color.red.frame(width: 100, height: 40).hoverTracking(pointer: true, report)
                        .environment(\.hoverClip, CGRect(x: 0, y: 0, width: 100, height: 20))    // só os 20 pt de cima estão visíveis
                }
                .frame(width: 300, height: 200, alignment: .topLeading)
                .coordinateSpace(name: HoverField.space)
            }
        }
        var log: [Bool] = []
        let host = NSHostingView(rootView: Probe { log.append($0) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderBack(nil)
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        spin()
        HoverField.shared.update(mouse: CGPoint(x: 50, y: 30)); spin()
        XCTAssertEqual(log, [], "y = 30 está no item, mas fora da parte visível")
        XCTAssertFalse(HoverField.shared.overPointer, "e não vira mãozinha")
        HoverField.shared.update(mouse: CGPoint(x: 50, y: 10)); spin()
        XCTAssertEqual(log, [true])
        HoverField.shared.update(mouse: nil); spin()
        window.orderOut(nil)
    }
}

final class ScrollableListSizeTests: XCTestCase {
    func testListHeightIsTheFirstRowsEvenWithManySessions() {
        let layout = NotchLayout(LayoutSettings(maxRows: 3)), notch = NotchMetrics(width: 190, height: 32)
        func sessions(_ n: Int) -> [AgentSession] { (1...n).map { AgentSession(id: "\($0)", project: "p", cwd: "/", status: .working, startedAt: .now, updatedAt: .now) } }
        let five = layout.size(.expanded, notch: notch, sessions: sessions(5))
        let twenty = layout.size(.expanded, notch: notch, sessions: sessions(20))
        XCTAssertEqual(five, twenty, "com rolagem, mais sessões não crescem a pílula")
        let three = layout.size(.expanded, notch: notch, sessions: sessions(3))
        XCTAssertEqual(five.height - three.height, 8 + 16, "só entra a linha de aviso da rolagem")
    }
}

@MainActor
final class ScrollListSnapshotTests: XCTestCase {
    func testRenderScrollableList() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider())
        for i in 1...7 { store.apply(.upsert(AgentSession(id: "\(i)", project: "projeto-\(i)", cwd: "/", status: i == 1 ? .working : .done, toolName: "Bash", command: "swift build", message: "Concluído \(i)", startedAt: .now, updatedAt: .now.addingTimeInterval(Double(-i) * 60)))) }
        store.isExpanded = true
        let layout = NotchLayout(LayoutSettings(maxRows: 3))
        let size = layout.size(store.mode, notch: notch, sessions: store.ordered)
        let view = ZStack(alignment: .top) { Color(white: 0.16); NotchView(store: store, notch: notch).environment(\.layout, layout) }.frame(width: 560, height: size.height + 8)
        let r = ImageRenderer(content: view); r.scale = 2
        let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
        try png?.write(to: URL(fileURLWithPath: "\(dir)/scroll-list.png"))
    }
}

@MainActor
final class ShowAllSessionsTests: XCTestCase {
    private let notch = NotchMetrics(width: 190, height: 32)
    private func sessions(_ n: Int, risky: Bool = false) -> [AgentSession] {
        (1...n).map { AgentSession(id: "\($0)", project: "p\($0)", cwd: "/", status: risky ? .waitingApproval : .working, toolName: "Bash", command: risky ? "rm -rf x" : "ls", startedAt: .now, updatedAt: .now) }
    }
    override func setUp() { NotchLayout.maxListHeight = 620 }

    func testCompactShowsOnlyTheFirstRows() {
        let l = NotchLayout(LayoutSettings(maxRows: 2))
        XCTAssertEqual(l.listViewport(notch: notch, sessions: sessions(6), showAll: false), 44 * 2 + 8)
    }
    func testShowAllGrowsToFitEverySession() {
        let l = NotchLayout(LayoutSettings(maxRows: 2))
        XCTAssertEqual(l.listViewport(notch: notch, sessions: sessions(6), showAll: true), 44 * 6 + 8 * 5)
        let compact = l.size(.expanded, notch: notch, sessions: sessions(6))
        let all = l.size(.expanded, notch: notch, sessions: sessions(6), showAll: true)
        XCTAssertEqual(all.height - compact.height, 44 * 4 + 8 * 4)
    }
    func testShowAllStopsAtTheScreenLimitAndTheRestScrolls() {
        NotchLayout.maxListHeight = 400
        let l = NotchLayout(LayoutSettings(maxRows: 2))
        let s = sessions(30)
        XCTAssertEqual(l.size(.expanded, notch: notch, sessions: s, showAll: true).height, 400, accuracy: 0.001, "a pílula chega ao limite e para")
        XCTAssertLessThan(l.listViewport(notch: notch, sessions: s, showAll: true), 44 * 30)
    }
    func testShowAllNeverShrinksBelowCompact() {
        NotchLayout.maxListHeight = 100                               // limite absurdamente baixo
        let l = NotchLayout(LayoutSettings(maxRows: 3))
        XCTAssertGreaterThanOrEqual(l.listViewport(notch: notch, sessions: sessions(9), showAll: true), l.listViewport(notch: notch, sessions: sessions(9), showAll: false))
    }
    func testShowAllDoesNothingWhenEverythingAlreadyFits() {
        let l = NotchLayout(LayoutSettings(maxRows: 5))
        XCTAssertEqual(l.size(.expanded, notch: notch, sessions: sessions(3), showAll: true), l.size(.expanded, notch: notch, sessions: sessions(3)))
    }
    func testTallerApprovalRowsAreCountedInTheirRealHeight() {
        let l = NotchLayout(LayoutSettings(maxRows: 1))
        XCTAssertEqual(l.listViewport(notch: notch, sessions: sessions(3, risky: true), showAll: true), 58 * 3 + 16)
    }
    func testWindowIsTallEnoughForTheLimit() {
        let h = NotchLayout.windowSize(notch: notch).height
        XCTAssertGreaterThan(h, 300)
    }
    func testTheListGoesBackToCompactWhenThePillCollapses() {
        let s = SessionStore(provider: FakeProvider())
        s.isExpanded = true
        s.listShowsAll = true
        s.collapse()
        XCTAssertFalse(s.listShowsAll, "a próxima abertura começa compacta")
        XCTAssertFalse(s.isExpanded)
    }
}
