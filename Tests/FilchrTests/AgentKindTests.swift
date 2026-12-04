import XCTest
@testable import Filchr

final class AgentKindTests: XCTestCase {
    func testRecognizesTheKnownAgentsByName() {
        XCTAssertEqual(AgentKind(tool: "Claude Code"), .claude)
        XCTAssertEqual(AgentKind(tool: "codex-cli"), .codex)
        XCTAssertEqual(AgentKind(tool: "Gemini CLI"), .gemini)
        XCTAssertEqual(AgentKind(tool: "aider"), .other("aider"))
    }
    func testShortNames() {
        XCTAssertEqual(AgentKind.claude.shortName, "Claude")
        XCTAssertEqual(AgentKind.other("aider").shortName, "aider")
    }
    func testRelativeTimeIsTheSameForRunningAndFinishedRows() {
        XCTAssertEqual(SessionRow.ago(10), "agora")
        XCTAssertEqual(SessionRow.ago(31 * 60), "há 31 min")
        XCTAssertEqual(SessionRow.ago(2 * 3600 + 5), "há 2 h")
    }
}
