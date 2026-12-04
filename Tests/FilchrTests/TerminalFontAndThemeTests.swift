import XCTest
@testable import Filchr

@MainActor
final class TerminalFontAndThemeTests: XCTestCase {
    func testEveryThemeHasASixteenColorPaletteAndAUniqueId() {
        XCTAssertEqual(Set(TerminalTheme.all.map(\.id)).count, TerminalTheme.all.count)
        for t in TerminalTheme.all where t.ansi != nil { XCTAssertEqual(t.ansi?.count, 16, t.name) }
        XCTAssertEqual(TerminalTheme.named("solarized-claro").background, 0xFDF6E3)
        XCTAssertEqual(TerminalTheme.named("nao-existe").id, "preto", "tema desconhecido volta ao padrão")
    }

    func testFontSizeIsClampedAndSurvivesTheSavedSettings() throws {
        XCTAssertEqual(TerminalAppearance.clampFontSize(3), 9); XCTAssertEqual(TerminalAppearance.clampFontSize(99), 28)
        var s = LayoutSettings(); s.terminalFontSize = 40
        XCTAssertEqual(s.clamped().terminalFontSize, 28)
        s.terminalFontSize = 16
        let back = try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back.terminalFontSize, 16)
        let old = try JSONDecoder().decode(LayoutSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(old.terminalFontSize, 12, "ajustes salvos antes deste campo usam o padrão")
    }

    func testChangingTheFontSizeUpdatesThePreferenceTheToastAndTheTerminal() {
        let name = "filchr.tests.\(UUID().uuidString)"
        let prefs = Preferences(defaults: ScratchDefaults.make(name))
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("fz-\(UUID().uuidString)")), settings: prefs.$settings.eraseToAnyPublisher())
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        defer { s.endAll(); UserDefaults.standard.removePersistentDomain(forName: name) }
        s.openTerminal(.shell, in: "/tmp")
        s.changeFontSize(by: 1, prefs: prefs)
        XCTAssertEqual(prefs.settings.terminalFontSize, 13); XCTAssertEqual(s.fontToast, "13 pt")
        XCTAssertEqual(s.terminal?.view.font.pointSize, 13, "o terminal aberto muda na hora")
        s.changeFontSize(by: -20, prefs: prefs); XCTAssertEqual(prefs.settings.terminalFontSize, 9)
        s.resetFontSize(prefs: prefs); XCTAssertEqual(prefs.settings.terminalFontSize, 12)
    }
}

@MainActor
final class TabHoverIntentTests: XCTestCase {
    override func tearDown() { TabHoverIntent.reset() }

    func testAfterAnAutomaticSwitchTheNextOneNeedsRealMouseMovement() {
        TabHoverIntent.reset()
        XCTAssertTrue(TabHoverIntent.canFire(now: CGPoint(x: 100, y: 100)), "a primeira sempre vale")
        TabHoverIntent.fired(at: CGPoint(x: 100, y: 100))
        XCTAssertFalse(TabHoverIntent.canFire(now: CGPoint(x: 100, y: 100)), "mouse parado: a aba que andou para baixo dele não vale")
        XCTAssertFalse(TabHoverIntent.canFire(now: CGPoint(x: 102, y: 101)), "tremida pequena também não")
        XCTAssertTrue(TabHoverIntent.canFire(now: CGPoint(x: 120, y: 100)), "moveu de verdade: vale")
    }

    func testHoverSwitchIsOnByDefaultAndOldSettingsKeepItOn() throws {
        XCTAssertTrue(LayoutSettings().switchTabsOnHover)
        XCTAssertTrue(try JSONDecoder().decode(LayoutSettings.self, from: Data("{}".utf8)).switchTabsOnHover)
        var s = LayoutSettings(); s.switchTabsOnHover = false
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).switchTabsOnHover)
    }
}
