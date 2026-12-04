import AppKit
import SwiftUI
import XCTest
@testable import Filchr

/// Notch novo (ADR 2026-11-16, fatia 1): abas Agentes, Terminais e Repos, "＋ Novo" no cabeçalho, música como faixa fina.
@MainActor
final class NewNotchTests: XCTestCase {
    private func shell(newNotch: Bool = true) -> ShellState {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("nn-\(UUID().uuidString)")))
        s.newNotch = { newNotch }
        return s
    }

    func testTheNewNotchHasAgentsAndTerminalsAndReposOnlyWhenTheModuleIsOn() {
        let agents = TabItem(target: .view(.claude), title: "Agentes", tab: nil)
        let music = TabItem(target: .view(.spotify), title: "Música", tab: nil)
        let notes = TabItem(target: .notes, title: "Notas", tab: nil)
        let projects = TabItem(target: .projects, title: "Projetos", tab: nil)
        let ci = TabItem(target: .ci, title: "PRs e CI", tab: nil)
        let without = NotchTabs.newNotchItems(fromRegistry: [agents, music, notes, projects], music: .disabled)
        XCTAssertEqual(without.map(\.target), [.view(.claude), .terminals], "Música, Notas e Projetos saem das abas")
        let with = NotchTabs.newNotchItems(fromRegistry: [agents, ci], music: .disabled)
        XCTAssertEqual(with.map(\.target), [.view(.claude), .terminals, .ci])
        XCTAssertEqual(with.map(\.title), ["Agentes", "Terminais", "Repos"], "a aba de CI se chama Repos")
    }

    func testTheOldNotchKeepsItsTabs() {
        let items = NotchTabs.items(modules: nil, music: .disabled, newNotch: false)
        XCTAssertFalse(items.contains { $0.target == .terminals })
    }

    func testTheTerminalsTabTakesTheListPlaceWithItsOwnHeight() {
        let s = shell()
        s.selectTab(.terminals, music: .disabled)
        XCTAssertTrue(s.showsTerminals())
        XCTAssertTrue(s.isTabSelected(.terminals, sessionsEmpty: true, hasMusic: false, effectiveMode: .claude))
        XCTAssertFalse(s.isTabSelected(.view(.claude), sessionsEmpty: true, hasMusic: false, effectiveMode: .claude), "uma aba ativa por vez")
        // A altura da aba deixou de valer: com o notch novo ligado a tela é a única (ver UnifiedNotchTests).
    }

    func testTheTerminalsTabLeavesClaudeTerminalsToAgents() {
        let s = shell()
        s.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        s.openTerminal(.claude, in: NSTemporaryDirectory(), forceNew: true)
        s.openTerminal(.shell, in: NSTemporaryDirectory(), forceNew: true)
        XCTAssertEqual(s.terminalList.count, 2)
        XCTAssertEqual(s.plainTerminals.map(\.kind), [.shell], "o terminal do Claude aparece só em Agentes")
        s.terminalList.forEach { s.end($0) }
    }

    func testTerminalsHeightGrowsUpToFiveCardsAndTheClearLine() {
        XCTAssertEqual(PanelHeights.terminals(count: 0, exited: 0), 64, "vazio: o convite")
        XCTAssertEqual(PanelHeights.terminals(count: 2, exited: 0), 2 * 44 + 6)
        XCTAssertEqual(PanelHeights.terminals(count: 9, exited: 0), 5 * 44 + 4 * 6, "depois de cinco, rola")
        XCTAssertEqual(PanelHeights.terminals(count: 2, exited: 1), 2 * 44 + 6 + 28, "a linha \"Limpar\"")
    }

    func testNewIsTheProjectsPanelWithoutTheTerminalChips() {
        let s = shell()
        s.selectTab(.projects, music: .disabled)
        s.validateChoice(available: [.view(.claude), .terminals])
        XCTAssertEqual(s.choice, .projects, "no notch novo, Projetos é o \"＋ Novo\" e vale mesmo sem aba")
        s.validateChoice(available: [.view(.claude)])
        XCTAssertEqual(s.choice, .auto, "notch antigo sem a aba Projetos: volta ao automático")
    }

    func testNoNotesTabWithoutSessionsInTheNewNotch() {
        XCTAssertFalse(shell().showsNotes(sessionsEmpty: true, hasMusic: false), "no notch novo não há aba Notas")
        XCTAssertTrue(shell(newNotch: false).showsNotes(sessionsEmpty: true, hasMusic: false), "o antigo continua abrindo Notas sem sessões")
    }

    func testMusicIsAlwaysTheThinStripInTheNewNotch() {
        let music = MusicStore(provider: StubMusic(playing: true), defaults: ScratchDefaults.make("nn-music"), loadImage: { _ in nil })
        music.refresh()
        music.viewMode = .spotify
        music.usesStripOnly = { true }
        XCTAssertEqual(music.effectiveMode, .mesclado, "sem aba Música: a faixa sob as sessões, mesmo com a aba Música guardada")
        let s = shell()
        s.selectTab(.view(.mesclado), music: music)
        XCTAssertEqual(music.viewMode, .spotify, "escolher Agentes não apaga a escolha guardada do notch antigo")
        XCTAssertTrue(music.listExtras.strip, "a faixa fina aparece na tela única")
        music.usesStripOnly = { false }
        XCTAssertEqual(music.effectiveMode, .spotify, "desligado, tudo como antes")
    }
}

@MainActor
final class NewNotchSnapshotTests: XCTestCase {
    func testRenderNewNotch() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("nns-\(UUID().uuidString)")))
        shell.newNotch = { true }
        let music = MusicStore(provider: StubMusic(playing: true), defaults: ScratchDefaults.make("nn-snap"), loadImage: { _ in StubMusic.cover() })
        music.usesStripOnly = { true }
        music.refresh()
        for _ in 0..<50 where music.artwork == nil { try? await Task.sleep(nanoseconds: 10_000_000) }
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "w", project: "acme-backend", cwd: "/tmp", status: .waitingApproval, toolName: "Bash", command: "git push --force", startedAt: .now, updatedAt: .now)))
        var run = AgentSession(id: "r", project: "Filchr", cwd: "/tmp", status: .working, toolName: "Bash", command: "swift test", startedAt: .now.addingTimeInterval(-252), updatedAt: .now); run.phase = .tool
        store.apply(.upsert(run))
        store.apply(.upsert(AgentSession(id: "d", project: "api-v2-hoodie-plus", cwd: "/tmp", status: .done, message: "Concluído · 14 testes", startedAt: .now, updatedAt: .now.addingTimeInterval(-360))))
        store.isExpanded = true

        func render(_ name: String) throws {
            let extras = NotchTabs.extras(music: music, pending: store.pending.count, modules: nil, shell: shell, sessionsEmpty: false, sessions: store.ordered)
            let size = NotchLayout().size(.expanded, notch: notch, sessions: store.ordered, extras: extras)
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch, music: music, shell: shell)
            }.frame(width: 560, height: size.height + 10).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: 560, height: size.height + 10)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        try render("new-notch-agents")
        shell.selectTab(.terminals, music: music)
        try render("new-notch-terminals-empty")
    }
}

/// Um Spotify de mentira: uma faixa, tocando ou não.
final class StubMusic: MusicProvider {
    var current: NowPlaying?
    init(playing: Bool) {
        current = NowPlaying(track: Track(id: "a", title: "Stop Playing With Me", artist: "Tyler, The Creator", album: "x", duration: 133, artworkURL: URL(string: "https://x/a.png")),
                             state: playing ? .playing : .paused, position: 84, volume: 65, shuffling: false, repeating: false)
    }
    func snapshot() -> NowPlaying? { current }
    func playPause() {}
    func next() {}
    func previous() {}
    func setVolume(_ p: Int) {}
    func setShuffling(_ on: Bool) {}
    func setRepeating(_ on: Bool) {}
    func seek(to s: TimeInterval) {}

    static func cover() -> NSImage {
        let img = NSImage(size: NSSize(width: 64, height: 64))
        img.lockFocus()
        NSGradient(colors: [.systemOrange, .systemPink, .systemPurple])?.draw(in: NSRect(x: 0, y: 0, width: 64, height: 64), angle: -45)
        img.unlockFocus()
        return img
    }
}
