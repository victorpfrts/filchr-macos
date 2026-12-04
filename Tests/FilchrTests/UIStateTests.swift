import AppKit
import SwiftUI
import XCTest
@testable import Filchr

@MainActor
final class UIStateTests: XCTestCase {
    func testEveryStateHasItsOwnShapeAndLabel() {
        XCTAssertEqual(Set(UIState.allCases.map(\.shape)).count, 4, "formas distintas: legível sem cor")
        XCTAssertEqual(Set(UIState.allCases.map(\.label)).count, 4)
    }

    func testAgentStatusMapsToTheFourStates() {
        XCTAssertEqual(AgentStatus.working.uiState, .working)
        XCTAssertEqual(AgentStatus.waitingApproval.uiState, .needsYou)
        XCTAssertEqual(AgentStatus.done.uiState, .done)
        XCTAssertEqual(AgentStatus.error.uiState, .error)
    }

    /// O laranja ("precisa de você") e o vermelho ("erro") são os mais próximos (distância ~0,25): por isso a forma também
    /// diferencia os estados. Se alguém aproximar mais as cores, este teste avisa.
    func testColorsAreDistinctPerState() {
        let colors = UIState.allCases.map { NSColor($0.color).usingColorSpace(.sRGB)! }
        for i in colors.indices { for j in colors.indices where i < j {
            let d = abs(colors[i].redComponent - colors[j].redComponent) + abs(colors[i].greenComponent - colors[j].greenComponent) + abs(colors[i].blueComponent - colors[j].blueComponent)
            XCTAssertGreaterThan(d, 0.2, "\(UIState.allCases[i]) e \(UIState.allCases[j]) parecidos demais")
        } }
    }

    /// Com SNAPSHOT_DIR, grava os quatro ícones (em cor e em cinza) para conferir à vista.
    func testRenderIcons() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("sem SNAPSHOT_DIR") }
        func row(gray: Bool) -> some View {
            HStack(spacing: 24) { ForEach(UIState.allCases, id: \.self) { StateIcon(state: $0, size: 48) } }
                .padding(24).background(Color.black)
                .saturation(gray ? 0 : 1)
        }
        for (name, gray) in [("state-icons", false), ("state-icons-gray", true)] {
            let r = ImageRenderer(content: row(gray: gray)); r.scale = 2
            let image = try XCTUnwrap(r.nsImage)
            let rep = NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))
            try XCTUnwrap(rep?.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }
}
