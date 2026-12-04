import XCTest
@testable import Filchr

final class NoteSendTests: XCTestCase {
    private func session(tool: String = "Claude Code", status: AgentStatus = .working) -> AgentSession {
        AgentSession(id: "s", tool: tool, project: "p", status: status, startedAt: .now, updatedAt: .now)
    }

    func testChannelReceivesEvenWhileAwaitingApproval() {
        XCTAssertEqual(NoteSend.availability(for: session(status: .waitingApproval), route: .channel), .ready, "o canal vai para a fila do Claude, não para o diálogo")
    }

    func testTerminalKeysAreOffWhileAPermissionDialogIsOpen() {
        XCTAssertEqual(NoteSend.availability(for: session(status: .waitingApproval), route: .orca), .unavailable("aguardando aprovação"))
        XCTAssertEqual(NoteSend.availability(for: session(status: .working), route: .orca), .ready)
    }

    func testNoRouteExplainsWhy() {
        XCTAssertEqual(NoteSend.availability(for: session(), route: nil), .unavailable("aberta sem o canal"))
        XCTAssertEqual(NoteSend.availability(for: session(tool: "Codex CLI"), route: nil), .unavailable("só leitura"))
        XCTAssertFalse(NoteSend.availability(for: session(tool: "Gemini CLI"), route: nil).isReady)
    }

    func testMessageSaysWhereItCameFromAndKeepsTheWholeText() {
        let n = Note(id: "1", text: "  Ligar para o contador\nPedir a segunda via  \n", createdAt: .now, updatedAt: .now)
        XCTAssertEqual(NoteSend.message(for: n), "Nota do Filchr:\n\nLigar para o contador\nPedir a segunda via")
    }
}
