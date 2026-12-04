import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class HoverHostTests: XCTestCase {
    func testPointerAreasOnlyCountForTheHostThatOwnsTheMouse() {
        let field = HoverField.shared
        let pill = UUID(), window = UUID()
        field.setPointerFrame(pill, CGRect(x: 0, y: 0, width: 100, height: 40), kind: .hand, host: 0)
        field.setPointerFrame(window, CGRect(x: 200, y: 200, width: 100, height: 40), kind: .resizeLeftRight, host: 1)
        defer { field.setPointerFrame(pill, nil); field.setPointerFrame(window, nil); field.update(mouse: nil) }

        field.update(mouse: CGPoint(x: 50, y: 20), host: 0)
        XCTAssertEqual(field.pointerKind, .hand, "mouse da pílula sobre a área da pílula")
        field.update(mouse: CGPoint(x: 50, y: 20), host: 1)
        XCTAssertNil(field.pointerKind, "o mesmo ponto na janela não é a área da pílula: as coordenadas são outras")
        field.update(mouse: CGPoint(x: 250, y: 220), host: 1)
        XCTAssertEqual(field.pointerKind, .resizeLeftRight)
        field.update(mouse: CGPoint(x: 250, y: 220), host: 0)
        XCTAssertNil(field.pointerKind, "e a área da janela não vale para o mouse da pílula")
        XCTAssertEqual(field.pointerRects(host: 1).map(\.frame), [CGRect(x: 200, y: 200, width: 100, height: 40)])
        XCTAssertEqual(field.pointerRects(host: 0).count, 1)
    }

    func testChangingAreasNotifiesTheWindowSoItRebuildsItsCursorRects() {
        let field = HoverField.shared
        var calls = 0
        field.onPointerFramesChange = { calls += 1 }
        defer { field.onPointerFramesChange = nil }
        let id = UUID()
        field.setPointerFrame(id, CGRect(x: 1, y: 1, width: 5, height: 5), host: 1)
        field.setPointerFrame(id, nil)
        XCTAssertEqual(calls, 2)
    }

    func testAnAreaStopsHearingTheMouseWhenTheOtherHostTakesIt() {
        struct Probe: View {
            var report: (Bool) -> Void
            var body: some View {
                Color.red.frame(width: 100, height: 40).hoverTracking(pointer: true, report)
                    .frame(width: 300, height: 200, alignment: .topLeading)
                    .environment(\.hoverHost, 1)
                    .coordinateSpace(name: HoverField.space)
            }
        }
        var log: [Bool] = []
        let host = NSHostingView(rootView: Probe { log.append($0) })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderBack(nil)
        func spin() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
        spin()
        HoverField.shared.update(mouse: CGPoint(x: 50, y: 20), host: 0); spin()
        XCTAssertEqual(log, [], "o mouse é da pílula: a área da janela não o sente")
        HoverField.shared.update(mouse: CGPoint(x: 50, y: 20), host: 1); spin()
        XCTAssertEqual(log, [true])
        HoverField.shared.update(mouse: CGPoint(x: 50, y: 20), host: 0); spin()
        XCTAssertEqual(log, [true, false], "quando o mouse passa a ser da pílula, a área da janela solta")
        HoverField.shared.update(mouse: nil); spin()
        window.contentView = nil; spin(); window.orderOut(nil)
    }
}

@MainActor
final class CursorRectTests: XCTestCase {
    private typealias H = HoverHostingView<EmptyView>
    private let bounds = CGRect(x: 0, y: 0, width: 400, height: 300)

    func testOnlyValidRectanglesReachTheSystem() {
        XCTAssertEqual(H.cursorRect(for: CGRect(x: 10, y: 20, width: 100, height: 30), in: bounds, flipped: true), CGRect(x: 10, y: 20, width: 100, height: 30))
        XCTAssertEqual(H.cursorRect(for: CGRect(x: 10, y: 20, width: 100, height: 30), in: bounds, flipped: false), CGRect(x: 10, y: 250, width: 100, height: 30), "sem inversão de y, o canto de cima vira o de baixo")
        XCTAssertEqual(H.cursorRect(for: CGRect(x: 350, y: 10, width: 200, height: 20), in: bounds, flipped: true), CGRect(x: 350, y: 10, width: 50, height: 20), "o que passa da borda é cortado")
        XCTAssertNil(H.cursorRect(for: .null, in: bounds, flipped: true))
        XCTAssertNil(H.cursorRect(for: .infinite, in: bounds, flipped: true))
        XCTAssertNil(H.cursorRect(for: CGRect(x: 10, y: 10, width: 0, height: 20), in: bounds, flipped: true), "área vazia (o layout a esvaziou)")
        XCTAssertNil(H.cursorRect(for: CGRect(x: 10, y: 10, width: 50, height: 0.4), in: bounds, flipped: true))
        XCTAssertNil(H.cursorRect(for: CGRect(x: 500, y: 10, width: 50, height: 20), in: bounds, flipped: true), "fora da janela")
        XCTAssertNil(H.cursorRect(for: CGRect(x: -80, y: 10, width: 50, height: 20), in: bounds, flipped: true))
        XCTAssertNil(H.cursorRect(for: CGRect(x: CGFloat.nan, y: 10, width: 50, height: 20), in: bounds, flipped: true))
        XCTAssertNil(H.cursorRect(for: CGRect(x: 10, y: 10, width: CGFloat.infinity, height: 20), in: bounds, flipped: true))
    }

    /// A queda real: um projeto clicado muda o layout e deixa uma área vazia ou fora da janela. Antes do filtro, o AppKit lançava a exceção aqui.
    func testResettingCursorRectsWithBrokenAreasDoesNotThrow() {
        let field = HoverField.shared
        let ids = (0..<6).map { _ in UUID() }
        let frames = [CGRect(x: 10, y: 10, width: 0, height: 20), CGRect(x: 900, y: 900, width: 50, height: 20), CGRect(x: -50, y: -50, width: 10, height: 10),
                      CGRect(x: 10, y: 10, width: 80, height: 0), CGRect(x: CGFloat.nan, y: 0, width: 5, height: 5), CGRect(x: 20, y: 20, width: 60, height: 24)]
        for (id, f) in zip(ids, frames) { field.setPointerFrame(id, f, kind: .hand, host: 1) }
        defer { ids.forEach { field.setPointerFrame($0, nil) } }
        let view = HoverHostingView(rootView: Color.clear)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view; window.orderBack(nil)
        view.resetCursorRects()          // sem o filtro, isto derruba o app com uma exceção do AppKit
        window.invalidateCursorRects(for: view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        window.contentView = nil; window.orderOut(nil)
    }
}
