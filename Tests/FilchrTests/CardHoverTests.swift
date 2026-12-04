import XCTest
import AppKit
import SwiftUI
@testable import Filchr

/// Regressão do hover nos ícones (terminal e ×) de cada card da faixa: com o mouse parado em cima, as áreas de cursor não podem ficar sendo refeitas.
@MainActor
final class CardHoverTests: XCTestCase {
    /// Os cards moram no painel Agora da barra lateral (à esquerda, logo abaixo da faixa dos botões da janela e do título do painel).
    static func inCards(_ r: CGRect) -> Bool { r.minX < 340 && r.minY > 44 && r.minY < 150 }

    func testStationaryMouseOverACardIconDoesNotChurnThePointerAreas() async throws {
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "a", project: "Filchr", cwd: "/tmp", status: .working, startedAt: .now, updatedAt: .now); s.pid = 0
        store.apply(.upsert(s))
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("ch-\(UUID().uuidString)")))
        shell.loadSidebar = { true }; shell.saveSidebar = { _ in }
        shell.setFullscreen(true)
        let host = HoverHostingView(rootView: AppWindowRoot(store: store, music: .disabled, modules: nil, shell: shell).frame(width: 1100, height: 680).environment(\.colorScheme, .dark))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 680), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true; win.contentView = host; win.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(500))

        var changes = 0
        HoverField.shared.onPointerFramesChange = { changes += 1 }
        defer { HoverField.shared.onPointerFramesChange = nil; HoverField.shared.update(mouse: nil); win.contentView = nil; win.orderOut(nil); shell.setFullscreen(false) }
        let rects0 = HoverField.shared.pointerRects(host: 1)
        // o card ocupa a esquerda da faixa; o mouse vai para a direita dele (onde ficam o terminal e o ×)
        guard let card = rects0.map(\.frame).filter((Self.inCards)).max(by: { $0.maxX < $1.maxX }) else { return XCTFail("sem área do card") }
        let point = CGPoint(x: card.maxX + 10, y: card.midY)          // dentro da linha, perto do fim
        var kinds: [String] = []
        for _ in 0..<40 {
            HoverField.shared.update(mouse: point, host: 1)
            try? await Task.sleep(for: .milliseconds(50))
            kinds.append(HoverField.shared.pointerKind.map { "\($0)" } ?? "nil")
        }
        let hot = HoverField.shared.pointerRects(host: 1).map(\.frame).filter(Self.inCards)
        XCTAssertGreaterThan(hot.count, rects0.map(\.frame).filter(Self.inCards).count, "com o mouse no card os ícones (terminal e ×) ganham a área de clique")
        HoverField.shared.update(mouse: nil, host: 1)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(HoverField.shared.pointerRects(host: 1).map(\.frame).filter(Self.inCards).count, rects0.map(\.frame).filter(Self.inCards).count, "e perdem de volta quando o mouse sai: os escondidos não mostram a mãozinha")
        XCTAssertLessThanOrEqual(changes, 12, "as áreas de cursor foram refeitas \(changes) vezes com o mouse parado")
        XCTAssertEqual(Set(kinds.suffix(20)).count, 1, "o tipo de cursor oscila com o mouse parado: \(kinds)")
    }

    /// Regressão: o card de um terminal não tinha como fechá-lo. Com o mouse no card, o ✕ ganha a área de clique; fora, não.
    func testATerminalCardHasACloseButtonOnlyWhileHovered() async throws {
        let store = SessionStore(provider: FakeProvider())
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("cc-\(UUID().uuidString)")))
        shell.loadSidebar = { true }; shell.saveSidebar = { _ in }
        shell.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        shell.openTerminal(.shell, in: NSTemporaryDirectory())
        shell.setFullscreen(true)
        let host = HoverHostingView(rootView: AppWindowRoot(store: store, music: .disabled, modules: nil, shell: shell).frame(width: 1100, height: 680).environment(\.colorScheme, .dark))
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 680), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        win.titlebarAppearsTransparent = true; win.contentView = host; win.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        try? await Task.sleep(for: .milliseconds(500))
        defer { HoverField.shared.update(mouse: nil); win.contentView = nil; win.orderOut(nil); shell.endAll(); shell.setFullscreen(false) }
        func stripRects() -> [CGRect] { HoverField.shared.pointerRects(host: 1).map(\.frame).filter(Self.inCards) }
        let before = stripRects()
        guard let tap = before.max(by: { $0.width < $1.width }) else { return XCTFail("o card do terminal não tem área de clique") }
        HoverField.shared.update(mouse: CGPoint(x: tap.midX, y: tap.midY), host: 1)
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertGreaterThan(stripRects().count, before.count, "com o mouse no card, o ✕ de fechar o terminal ganha a área de clique")
        shell.requestEnd(try XCTUnwrap(shell.terminalList.first))          // um shell parado fecha direto, sem perguntar
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(shell.terminalList.isEmpty, "o ✕ fecha o terminal")
    }
}
