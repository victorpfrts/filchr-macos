import XCTest
import AppKit
import SwiftUI
@testable import Filchr

@MainActor
final class CardStripTests: XCTestCase {
    func testCardsShrinkToFitDownToTheMinimumThenScroll() {
        XCTAssertEqual(FullscreenAgents.cardWidth(count: 3, available: 1400), 340, "folgados: a largura de sempre")
        XCTAssertFalse(FullscreenAgents.cardsOverflow(count: 3, available: 1400))
        // 4 cards em 1200 pt: (1200 − 28 − 24) / 4 = 287
        XCTAssertEqual(FullscreenAgents.cardWidth(count: 4, available: 1200), 287)
        XCTAssertFalse(FullscreenAgents.cardsOverflow(count: 4, available: 1200), "encolhendo, cabem")
        // 5 cards em 1200 pt: 228 < 280 → mínimo de 280 e já passa da borda
        XCTAssertEqual(FullscreenAgents.cardWidth(count: 5, available: 1200), 280)
        XCTAssertTrue(FullscreenAgents.cardsOverflow(count: 5, available: 1200))
        XCTAssertEqual(FullscreenAgents.cardWidth(count: 12, available: 600), 280, "nunca abaixo do mínimo")
    }

    func testWidthNeverGrowsPastTheMaxOrShrinksPastTheMin() {
        for count in 1...14 { for avail in stride(from: 300.0, through: 2000.0, by: 100.0) {
            let w = FullscreenAgents.cardWidth(count: count, available: CGFloat(avail))
            XCTAssertTrue((280...340).contains(w), "\(count) cards em \(avail): \(w)")
            let used = CGFloat(count) * w + 8 * CGFloat(count - 1) + 28
            if used <= CGFloat(avail) + 0.5 { XCTAssertFalse(FullscreenAgents.cardsOverflow(count: count, available: CGFloat(avail))) }
            else { XCTAssertTrue(FullscreenAgents.cardsOverflow(count: count, available: CGFloat(avail))) }
        } }
        XCTAssertFalse(FullscreenAgents.cardsOverflow(count: 0, available: 100))
        XCTAssertEqual(FullscreenAgents.cardWidth(count: 0, available: 100), 340)
    }
}

final class CardStripLayoutTests: XCTestCase {
    func testReposCardsFitDownTo220ThenScroll() {
        // faixa de Repos: 220…290 pt, sem recuo próprio (o recuo é do pai)
        func w(_ n: Int, _ avail: CGFloat) -> CGFloat { CardStripLayout.width(count: n, available: avail, min: 220, max: 290) }
        func o(_ n: Int, _ avail: CGFloat) -> Bool { CardStripLayout.overflows(count: n, available: avail, min: 220, max: 290) }
        XCTAssertEqual(w(3, 1200), 290); XCTAssertFalse(o(3, 1200))
        XCTAssertEqual(w(4, 950), 231, "(950 − 3×8) / 4"); XCTAssertFalse(o(4, 950), "como na imagem: o 4º card agora cabe")
        XCTAssertEqual(w(5, 950), 220); XCTAssertTrue(o(5, 950))
        XCTAssertEqual(w(1, 100), 220, "nunca abaixo do mínimo")
        XCTAssertFalse(o(0, 100))
    }

    func testAgentsStripStillUsesTheSameMath() {
        XCTAssertEqual(CardStripLayout.width(count: 4, available: 1200, min: 230, max: 340, spacing: 8, padding: 14), 287)
    }
}

/// A tag do agente ("✻ Claude") nunca quebra em duas linhas: quem encolhe, num card estreito, é o nome do projeto.
@MainActor
final class AgentChipLayoutTests: XCTestCase {
    private struct Row: View {
        let width: CGFloat
        let report: (CGSize) -> Void
        var body: some View {
            HStack(spacing: 6) {
                Text("Nome de projeto bem comprido que não cabe").lineLimit(1)
                AgentChip(tool: "claude").background(GeometryReader { g in Color.clear.onAppear { report(g.size) } })
            }
            .frame(width: width)
        }
    }

    private func chipSize(in width: CGFloat) -> CGSize {
        var size = CGSize.zero
        let host = NSHostingView(rootView: Row(width: width) { size = $0 })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host; window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        window.contentView = nil; window.orderOut(nil)
        return size
    }

    func testTheChipKeepsOneLineAndItsWidthWhenTheRowIsNarrow() {
        let wide = chipSize(in: 360), narrow = chipSize(in: 120)
        XCTAssertGreaterThan(wide.width, 30)
        XCTAssertLessThan(wide.height, 22, "folgado: uma linha")
        XCTAssertLessThan(narrow.height, 22, "apertado: continua numa linha só (não vira \"Claud / e\")")
        XCTAssertEqual(narrow.width, wide.width, accuracy: 0.5, "e não encolhe: quem cede é o nome do projeto")
    }
}
