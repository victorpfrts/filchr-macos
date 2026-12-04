import XCTest
import SwiftUI
@testable import Filchr

@MainActor
final class FloatingPillTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    func testMetricsFlutuantesGuardamAFolgaDeCima() {
        let m = NotchMetrics.floating(menuBarHeight: 24)
        XCTAssertTrue(m.isFloating); XCTAssertEqual(m.topInset, 30); XCTAssertEqual(m.width, 24); XCTAssertEqual(m.height, 30)
        XCTAssertEqual(NotchMetrics.floating(menuBarHeight: 500).topInset, 66)                    // leitura absurda é limitada a 60
        XCTAssertFalse(NotchMetrics(width: 190, height: 32).isFloating)
        XCTAssertEqual(NotchMetrics(width: 190, height: 32).topInset, 0)
    }

    func testAlturaDaBarraDeMenusVemDaAreaVisivel() {
        XCTAssertEqual(FloatingPlacement.menuBarHeight(frame: screen, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 876)), 24)
        XCTAssertEqual(FloatingPlacement.menuBarHeight(frame: screen, visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 863)), 37)
        XCTAssertEqual(FloatingPlacement.menuBarHeight(frame: screen, visibleFrame: screen), 24)      // barra escondida na hora de ler: usa o padrão
    }

    func testRetanguloDaPilulaComENenhumaFolga() {
        let size = CGSize(width: 136, height: 30)
        let floating = FloatingPlacement.pillRect(screen: screen, size: size, notch: .floating(menuBarHeight: 24), mode: .extended, closedWidth: 136)
        XCTAssertEqual(floating, CGRect(x: 652, y: 900 - 30 - 30, width: 136, height: 30))          // 30 pt abaixo do topo (barra + folga)
        let hardware = FloatingPlacement.pillRect(screen: screen, size: CGSize(width: 246, height: 32), notch: NotchMetrics(width: 190, height: 32), mode: .extended, closedWidth: 246)
        XCTAssertEqual(hardware.maxY, 900)                                                          // com notch, colada ao topo como sempre
    }

    func testEscondidaFlutuanteViraFaixaFinaNoTopoNaLarguraDaPilulaFechada() {
        let r = FloatingPlacement.pillRect(screen: screen, size: CGSize(width: 24, height: 30), notch: .floating(menuBarHeight: 24), mode: .hidden, closedWidth: 136)
        XCTAssertEqual(r, CGRect(x: 652, y: 896, width: 136, height: 4))
        let hardwareHidden = FloatingPlacement.pillRect(screen: screen, size: CGSize(width: 190, height: 32), notch: NotchMetrics(width: 190, height: 32), mode: .hidden, closedWidth: 246)
        XCTAssertEqual(hardwareHidden.size, CGSize(width: 190, height: 32))                         // o notch físico não muda
    }

    func testJanelaGanhaAFolgaDeCima() {
        let plain = NotchLayout.windowSize(notch: NotchMetrics(width: 24, height: 30))
        let floating = NotchLayout.windowSize(notch: .floating(menuBarHeight: 24))
        XCTAssertEqual(floating.height - plain.height, 30); XCTAssertEqual(floating.width, plain.width)
    }

    func testFormaFlutuanteArredondaOsCantosDeCimaEANotchNao() {
        let r = CGRect(x: 0, y: 0, width: 100, height: 30)
        XCTAssertFalse(PillShape(radius: 14, floating: true).path(in: r).contains(CGPoint(x: 1, y: 1)))
        XCTAssertTrue(PillShape(radius: 14, floating: false).path(in: r).contains(CGPoint(x: 1, y: 1)))
        XCTAssertTrue(PillShape(radius: 14, floating: true).path(in: r).contains(CGPoint(x: 50, y: 15)))
        XCTAssertEqual(PillShape(radius: 40, floating: true).path(in: r).boundingRect, r)            // raio maior que a metade da altura não estoura a forma
    }

    func testPadraoNaoForcaOModo() {
        XCTAssertFalse(LayoutSettings().forceNotchless)
    }

    /// PNGs da pílula flutuante em cada estado, sobre um "papel de parede" com barra de menus (só com SNAPSHOT_DIR).
    func testRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics.floating(menuBarHeight: 24)
        func store(_ build: (SessionStore) -> Void) -> SessionStore { let s = SessionStore(provider: FakeProvider()); build(s); return s }
        func sess(_ id: String, _ st: AgentStatus, tool: String = "", cmd: String = "") -> AgentSession {
            AgentSession(id: id, project: "filchr", cwd: "/tmp", status: st, toolName: tool, command: cmd, startedAt: .now.addingTimeInterval(-400), updatedAt: .now)
        }
        let usage = UsageInfo(fiveHour: 0.62, fiveHourResetsAt: .now.addingTimeInterval(8280))
        let cases: [(String, SessionStore)] = [
            ("float-extended", store { $0.apply(.upsert(sess("1", .working, tool: "Bash", cmd: "swift build"))); $0.apply(.usage(usage)) }),
            ("float-mini", store { $0.apply(.upsert(sess("1", .waitingApproval, tool: "Bash", cmd: "npm test"))); $0.apply(.usage(usage)) }),
            ("float-expanded", { let s = store { s in s.apply(.upsert(sess("1", .working, tool: "Edit", cmd: "A.cs"))); s.apply(.upsert(sess("2", .done))); s.apply(.usage(usage)) }; s.isExpanded = true; return s }()),
            ("float-hidden", store { _ in }),
        ]
        for (name, st) in cases {
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.88, green: 0.90, blue: 0.95), Color(red: 0.62, green: 0.70, blue: 0.85)], startPoint: .topLeading, endPoint: .bottomTrailing)
                VStack(spacing: 0) {
                    HStack(spacing: 14) { Text("Finder").bold(); Text("Arquivo"); Text("Editar"); Spacer(); Text("Qui 14:20") }
                        .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 24).background(Color.white.opacity(0.55))
                    Spacer()
                }
                NotchView(store: st, notch: notch)
            }.frame(width: 560, height: 300)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}
