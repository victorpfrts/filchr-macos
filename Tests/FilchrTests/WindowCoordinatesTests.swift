import XCTest
import AppKit
import SwiftUI
@testable import Filchr

/// O hover usa a posição do mouse na janela; as áreas clicáveis são medidas no espaço de coordenadas da raiz. Se a raiz começar abaixo da barra de título,
/// toda área fica deslocada e o hover "pega fora do botão". Este teste mede onde uma view no canto da janela realmente cai.
@MainActor
final class WindowCoordinatesTests: XCTestCase {
    /// Uma view de 40×40 no canto superior esquerdo; guarda onde o espaço "pill" a vê.
    private struct Probe: View {
        let report: (CGRect) -> Void
        var body: some View {
            ZStack(alignment: .topLeading) {
                Color.black
                Color.red.frame(width: 40, height: 40)
                    .background(GeometryReader { g in Color.clear.onAppear { report(g.frame(in: .named(HoverField.space))) } })
            }
            .hoverSpaceFillingWindow()          // o mesmo arranjo da janela de verdade (AppWindowRoot)
        }
    }

    func testTheRootCoordinateSpaceStartsAtTheTopOfTheWindowNotBelowTheTitleBar() {
        var frame: CGRect?
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 300),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.contentView = HoverHostingView(rootView: Probe { frame = $0 })
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let f = try! XCTUnwrap(frame)
        XCTAssertEqual(f.minY, 0, accuracy: 0.5, "a view do canto de cima aparece em y = \(f.minY) no espaço do hover: as áreas estão deslocadas")
        XCTAssertEqual(f.minX, 0, accuracy: 0.5)
        window.contentView = nil; window.orderOut(nil)
    }
}
