import XCTest
@testable import Filchr

final class SupportTests: XCTestCase {
    private func tmp() -> URL { let u = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); return u }

    func testLogWritesAndRotates() {
        let d = tmp(); let log = AppLog(directory: d, maxBytes: 200, keep: 2)
        for i in 0..<30 { log.info("linha \(i) com algum texto para encher") }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []
        XCTAssertTrue(files.contains("filchr.log.1")); XCTAssertFalse(files.contains("filchr.log.3"))
        XCTAssertTrue(log.tail(1).first?.contains("linha 29") ?? false)
    }

    func testRunMarkerDetectsUncleanExit() {
        let url = tmp().appendingPathComponent("running")
        var m = RunMarker(url: url); m.pid = { 111 }; m.isAlive = { _ in false }
        XCTAssertNil(m.begin())                               // primeira vez
        var m2 = RunMarker(url: url); m2.pid = { 222 }; m2.isAlive = { _ in false }
        XCTAssertEqual(m2.begin()?.pid, 111)                  // 111 não terminou direito
        m2.end()
        var m3 = RunMarker(url: url); m3.pid = { 333 }
        XCTAssertNil(m3.begin())                              // terminou bem
    }

    func testRunMarkerIgnoresLiveProcess() {
        let url = tmp().appendingPathComponent("running")
        var a = RunMarker(url: url); a.pid = { 111 }; a.begin()
        var b = RunMarker(url: url); b.pid = { 222 }; b.isAlive = { _ in true }
        XCTAssertNil(b.begin())
    }

    private func sample(_ mb: Double, _ cpu: Double = 1) -> HealthSample { HealthSample(at: Date(), residentMB: mb, cpuPercent: cpu, threads: 10) }

    func testTrendFlagsGrowingMemory() {
        let s = (0..<12).map { sample(200 + Double($0) * 20) }
        if case .growingMemory = HealthTrend.assess(s) {} else { XCTFail() }
        XCTAssertEqual(HealthTrend.assess((0..<12).map { _ in sample(120) }), .ok)
        XCTAssertEqual(HealthTrend.assess(Array(s.prefix(5))), .ok)
    }

    func testTrendFlagsSustainedCPU() {
        XCTAssertEqual(HealthTrend.assess((0..<12).map { _ in sample(100, 35) }), .busy(35))
    }

    final class FakeLogin: LoginItemService {
        var isEnabled = false, needsApproval = false, calls = 0
        func register() throws { isEnabled = true; calls += 1 }
        func unregister() throws { isEnabled = false }
    }

    func testLoginItemEnablesOnlyOnce() {
        let d = UserDefaults(suiteName: "t-\(UUID().uuidString)")!; let f = FakeLogin()
        let setup = LoginItemSetup(service: f, defaults: d, log: AppLog(directory: tmp()), isBundledApp: true)
        setup.enableOnFirstRun(); setup.set(false); setup.enableOnFirstRun()
        XCTAssertEqual(f.calls, 1); XCTAssertFalse(f.isEnabled)         // o usuário desligou: não religa sozinho
    }

    func testLoginItemSkipsLooseBinary() {
        let f = FakeLogin()
        LoginItemSetup(service: f, defaults: UserDefaults(suiteName: "t-\(UUID().uuidString)")!, log: AppLog(directory: tmp()), isBundledApp: false).enableOnFirstRun()
        XCTAssertEqual(f.calls, 0)
    }
}

@MainActor
final class TerminalRestoreTests: XCTestCase {
    private func defaults() -> UserDefaults { UserDefaults(suiteName: "tr-\(UUID().uuidString)")! }

    func testRoundTrip() {
        let d = defaults(); let e = [TerminalRestore.Entry(kind: .claude, directory: "/tmp"), .init(kind: .shell, directory: "/usr")]
        TerminalRestore.save(e, to: d)
        XCTAssertEqual(TerminalRestore.load(from: d), e)
        XCTAssertEqual(TerminalRestore.load(from: defaults()), [])
    }

    func testClaudeTerminalRestoresItsOwnConversation() {
        XCTAssertEqual(ShellState.restoreCommand(sessionID: nil), "claude --continue || exec claude")
        XCTAssertTrue(ShellState.restoreCommand(sessionID: "abc-1").hasPrefix("claude --resume "))
        let d = defaults(); let e = [TerminalRestore.Entry(kind: .claude, directory: "/tmp", sessionID: "abc-1")]
        TerminalRestore.save(e, to: d)
        XCTAssertEqual(TerminalRestore.load(from: d), e)
        let old = try! JSONEncoder().encode(["x": 1]); _ = old
        d.set(Data(#"[{"kind":"claude","directory":"/tmp"}]"#.utf8), forKey: TerminalRestore.key)
        XCTAssertEqual(TerminalRestore.load(from: d).first?.sessionID, nil, "lista salva antes deste ajuste ainda carrega")
    }

    func testRestoreSkipsMissingFoldersAndHonorsSetting() {
        let d = defaults()
        TerminalRestore.save([.init(kind: .shell, directory: "/tmp"), .init(kind: .claude, directory: "/nao/existe/mais")], to: d)
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        shell.restoreStore = d
        var made: [TerminalRestore.Entry] = []
        shell.restoreFactory = { made.append($0); return TerminalSession(kind: $0.kind, directory: $0.directory, command: "true") }
        shell.restoreEnabled = { false }
        XCTAssertEqual(shell.restoreTerminals(), 0)
        shell.restoreEnabled = { true }
        XCTAssertEqual(shell.restoreTerminals(), 1)
        XCTAssertEqual(made.map(\.directory), ["/tmp"])
        XCTAssertNil(shell.terminal)                                  // restaurado, mas não aparece na tela
        XCTAssertEqual(shell.terminalList.count, 1)
    }
}

final class DiagnosticsTests: XCTestCase {
    func testSummaryShowsLatestHealthAndProblems() {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("d-\(UUID().uuidString)")
        let log = AppLog(directory: d)
        XCTAssertEqual(SettingsView.readDiagnostics(log: log), ["Sem registro ainda."])
        log.write(.health, "memória 90 MB"); log.error("falhou X"); log.write(.health, "memória 95 MB")
        let r = SettingsView.readDiagnostics(log: log)
        XCTAssertTrue(r[0].hasPrefix("Última medida: [SAUDE] memória 95")); XCTAssertEqual(r[1], "1 aviso(s)/erro(s) no registro recente"); XCTAssertTrue(r[2].contains("falhou X"))
    }
}

final class WingRotationTests: XCTestCase {
    private func alert(_ id: String, _ glyph: String, state: UIState? = .error) -> Alert {
        Alert(id: id, module: .ci, type: .error, state: state, source: "x", title: id, detail: "", wing: WingSummary(glyph: glyph), since: Date())
    }
    @MainActor func testRotationHasOneEntryPerGlyphAndMusicWaitsForAnIdleNotch() {
        let sel = AlertArbiter.select([alert("a", "xmark"), alert("b", "xmark"), alert("c", "plus.circle"),
                                       Alert(id: "m", module: .music, type: .music, state: nil, source: "s", title: "t", detail: "", wing: WingSummary(glyph: "music"), since: Date())])
        let wing = AlertWing(selection: sel, usage: nil, music: .disabled)
        XCTAssertEqual(Set(wing.rotation.map(\.wing.glyph)), ["xmark", "plus.circle"]); XCTAssertEqual(wing.rotation.count, 2, "só as pendências revezam: a música fica de fora")
        let onlyMusic = AlertArbiter.select([Alert(id: "m", module: .music, type: .music, state: nil, source: "s", title: "t", detail: "", wing: WingSummary(glyph: "music"), since: Date())])
        let idle = AlertWing(selection: onlyMusic, usage: nil, music: .disabled)
        XCTAssertTrue(idle.rotation.isEmpty, "sem pendência: nada reveza")
        XCTAssertEqual(onlyMusic.primary?.type, .music, "e a asa mostra a música (o alerta principal)")
    }
    @MainActor func testOnePendingAlertNeverSharesTheWingWithMusic() {
        let music = Alert(id: "m", module: .music, type: .music, state: nil, source: "s", title: "t", detail: "", wing: WingSummary(glyph: "music"), since: Date())
        let sel = AlertArbiter.select([alert("a", "xmark"), music])
        XCTAssertEqual(sel.primary?.id, "a", "a pendência é a principal")
        XCTAssertEqual(AlertWing(selection: sel, usage: nil, music: .disabled).rotation.map(\.id), ["a"], "e a música não reveza com ela")
        let urgent = Alert(id: "u", module: .agents, type: .usage, state: nil, source: "s", title: "t", detail: "", wing: WingSummary(glyph: "usage"), since: Date(), urgent: true)
        let both = AlertArbiter.select([alert("a", "xmark"), urgent, music])
        XCTAssertEqual(AlertWing(selection: both, usage: nil, music: .disabled).rotation.map(\.id), ["u", "a"], "o limite urgente é pendência e vem antes do erro (tabela); a música fica de fora")
        let calm = Alert(id: "c", module: .agents, type: .usage, state: nil, source: "s", title: "t", detail: "", wing: WingSummary(glyph: "usage"), since: Date())
        XCTAssertTrue(AlertWing(selection: AlertArbiter.select([calm, music]), usage: nil, music: .disabled).rotation.isEmpty, "uso normal não é pendência")
    }
    @MainActor func testNoRotationWithoutNotifications() {
        let sel = AlertArbiter.select([])
        XCTAssertTrue(AlertWing(selection: sel, usage: nil, music: .disabled).rotation.isEmpty)
    }
}

@MainActor
final class TerminalContainerTests: XCTestCase {
    /// Regressão da queda de 2026-10-06: o contêiner não pode mexer no frame do terminal dentro do layout.
    func testLayoutNeverChangesTheTerminalFrame() {
        let container = TerminalContainerView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        let inner = NSView(frame: NSRect(x: 5, y: 6, width: 100, height: 50)); container.addSubview(inner)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(inner.frame, NSRect(x: 5, y: 6, width: 100, height: 50))
    }
}

@MainActor
final class TerminalClaimTests: XCTestCase {
    func testNewestLiveContainerKeepsTheTerminal() {
        let old = TerminalContainerView(frame: .zero), new = TerminalContainerView(frame: .zero)
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        win.contentView?.addSubview(old); win.contentView?.addSubview(new)
        XCTAssertGreaterThan(new.generation, old.generation)
        XCTAssertFalse(TerminalContainerView.shouldClaim(owner: new, candidate: old), "o antigo não toma de volta do novo (era isso que deixava a pílula preta)")
        XCTAssertTrue(TerminalContainerView.shouldClaim(owner: old, candidate: new), "o novo toma do antigo")
        XCTAssertTrue(TerminalContainerView.shouldClaim(owner: nil, candidate: old), "sem dono, qualquer um toma")
        XCTAssertFalse(TerminalContainerView.shouldClaim(owner: old, candidate: old))
        new.dismantled = true
        XCTAssertTrue(TerminalContainerView.shouldClaim(owner: new, candidate: old), "dono desmontado: pode tomar")
        let orphan = TerminalContainerView(frame: .zero)      // fora de qualquer janela
        XCTAssertTrue(TerminalContainerView.shouldClaim(owner: orphan, candidate: old), "dono sem janela: pode tomar")
        XCTAssertTrue(TerminalContainerView.shouldClaim(owner: NSView(), candidate: old), "dono que não é contêiner nosso: pode tomar")
    }
}

final class InstanceLockTests: XCTestCase {
    func testOnlyAFilchrExecutableCountsAsARunningCopy() {
        XCTAssertTrue(InstanceLock.isFilchrExecutable("/Users/x/Documents/Development/Filchr/dist/Filchr.app/Contents/MacOS/Filchr"))
        XCTAssertTrue(InstanceLock.isFilchrExecutable("/Users/x/Documents/Development/Filchr/.build/release/Filchr"))
        XCTAssertFalse(InstanceLock.isFilchrExecutable("/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd"), "o pid reaproveitado por outro processo")
        XCTAssertFalse(InstanceLock.isFilchrExecutable(nil), "processo que não existe mais")
    }

    func testStalePidReusedByAnotherProcessIsNotAnInstance() {
        XCTAssertFalse(InstanceLock.isFilchrAlive(852, pathOf: { _ in "/System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd" }))
        XCTAssertTrue(InstanceLock.isFilchrAlive(852, pathOf: { _ in "/Applications/Filchr.app/Contents/MacOS/Filchr" }))
        XCTAssertFalse(InstanceLock.isFilchrAlive(1, pathOf: { _ in "/sbin/Filchr" }), "pid 1 nunca é uma cópia")
    }

    func testTheRealPathOfThisProcessIsReadable() {
        XCTAssertNotNil(InstanceLock.executablePath(of: getpid()))
        XCTAssertNil(InstanceLock.executablePath(of: 2_000_000))
    }
}

@MainActor
final class TabCycleTests: XCTestCase {
    func testNextWrapsBothWaysAndNeedsTwoTabs() {
        XCTAssertEqual(TabCycle.next(count: 3, current: 0, step: 1), 1)
        XCTAssertEqual(TabCycle.next(count: 3, current: 2, step: 1), 0, "dá a volta")
        XCTAssertEqual(TabCycle.next(count: 3, current: 0, step: -1), 2)
        XCTAssertEqual(TabCycle.next(count: 4, current: nil, step: 1), 0); XCTAssertEqual(TabCycle.next(count: 4, current: nil, step: -1), 3)
        XCTAssertNil(TabCycle.next(count: 1, current: 0, step: 1)); XCTAssertNil(TabCycle.next(count: 0, current: nil, step: 1))
    }

    func testOptionTabIsTheTabShortcutAndLeavesControlTabForTerminals() {
        func act(_ mods: NSEvent.ModifierFlags) -> FullscreenAction { FullscreenKeys.action(keyCode: 48, mods: mods, chars: "\t", terminalFocused: true) }
        XCTAssertEqual(act(.option), .cycleTab(1)); XCTAssertEqual(act([.option, .shift]), .cycleTab(-1))
        XCTAssertEqual(act(.control), .cycle(1), "⌃Tab continua trocando de terminal")
    }

    func testCycleTabWalksTheSectionsInFullscreenAndTheTabsInThePill() {
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        let music = MusicStore.disabled
        shell.setFullscreen(true)
        let sections: [TabTarget] = [.view(.claude), .projects, .ci]
        shell.cycleTab(1, among: sections, music: music, sessionsEmpty: false); XCTAssertEqual(shell.choice, .projects, "de Agentes para Projetos")
        shell.cycleTab(1, among: sections, music: music, sessionsEmpty: false); XCTAssertEqual(shell.choice, .ci)
        shell.cycleTab(1, among: sections, music: music, sessionsEmpty: false); XCTAssertEqual(shell.choice, .views, "volta a Agentes")
        shell.cycleTab(-1, among: sections, music: music, sessionsEmpty: false); XCTAssertEqual(shell.choice, .ci, "para trás")
        shell.setFullscreen(false)
        shell.choice = .projects
        let pill: [TabTarget] = [.view(.claude), .projects, .ci]
        shell.cycleTab(1, among: pill, music: music, sessionsEmpty: false); XCTAssertEqual(shell.choice, .ci)
    }
}
