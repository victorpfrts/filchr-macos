import AppKit
import SwiftUI
import XCTest
@testable import Filchr

/// Reproduz o defeito "a aba Notas só abre quando a música muda": a escolha da aba mudava, mas a tela que lia essa escolha
/// (por Environment, que não observa) só se redesenhava quando outra coisa (a música) publicava.
@MainActor
final class TabSwitchRenderTests: XCTestCase {
    private struct Player: MusicProvider {
        var now: NowPlaying?
        func snapshot() -> NowPlaying? { now }
        func playPause() {}; func next() {}; func previous() {}
        func setVolume(_ percent: Int) {}; func setShuffling(_ on: Bool) {}; func setRepeating(_ on: Bool) {}; func seek(to seconds: TimeInterval) {}
    }

    /// O botão "+ Nova" das Notas é um bloco sólido branco (um retângulo cheio de pelo menos 30 x 10 pixels). Texto tem traços finos,
    /// então não forma esse bloco.
    private func hasSolidWhiteBlock(_ view: NSView) -> Bool {
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return false }
        view.cacheDisplay(in: view.bounds, to: rep)
        let w = rep.pixelsWide, h = rep.pixelsHigh
        func white(_ x: Int, _ y: Int) -> Bool {
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return c.redComponent > 0.97 && c.greenComponent > 0.97 && c.blueComponent > 0.97
        }
        var run = [Int](repeating: 0, count: h)          // linhas consecutivas com 30 pixels brancos seguidos
        for y in 0..<h {
            var streak = 0, hit = false
            for x in 0..<w { streak = white(x, y) ? streak + 1 : 0; if streak >= 30 { hit = true; break } }
            run[y] = hit ? (y > 0 ? run[y - 1] + 1 : 1) : 0
            if run[y] >= 10 { return true }
        }
        return false
    }

    func testChoosingNotesRedrawsEvenIfNothingElsePublishes() throws {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "s", project: "proj", status: .working, startedAt: .now, updatedAt: .now)))
        let np = NowPlaying(track: Track(id: "1", title: "Pausada", artist: "A", album: "x", duration: 200, artworkURL: nil), state: .paused, position: 10, volume: 50, shuffling: false, repeating: false)
        let music = MusicStore(provider: Player(now: np), defaults: ScratchDefaults.make("tsr"), loadImage: { _ in nil })
        music.refresh()                                      // pausada: depois disto, nada mais publica
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tsr-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let shell = ShellState(notes: NoteStore(dir: dir))
        let registry = ModuleRegistry.standard(store: store, music: music, defaults: ScratchDefaults.make("tsr2"), notes: true)
        store.hasTabModules = true; store.isExpanded = true
        let host = NSHostingView(rootView: NotchRoot(store: store, notch: NotchMetrics(width: 190, height: 32), music: music, modules: registry, shell: shell))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        win.contentView = host; win.makeKeyAndOrderFront(nil)
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        XCTAssertFalse(hasSolidWhiteBlock(host), "ainda na aba de agentes: sem o botão branco \"+ Nova\"")

        shell.choice = .notes                                // só a escolha muda: a música continua pausada, sem publicar nada
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        XCTAssertTrue(hasSolidWhiteBlock(host), "a aba Notas (com o botão \"+ Nova\") deveria aparecer logo, sem esperar a música publicar")
    }
}
