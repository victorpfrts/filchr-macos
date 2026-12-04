import XCTest
import SwiftUI
@testable import Filchr

/// O nome da conversa: título do Claude, depois a primeira mensagem limpa, depois o projeto.
final class SessionNamingTests: XCTestCase {
    private func jsonl(_ records: [[String: Any]]) -> Data {
        Data(records.map { String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }.joined(separator: "\n").utf8)
    }

    func testTheLastAITitleWins() {
        let data = jsonl([["type": "user"], ["type": "ai-title", "aiTitle": "Primeiro nome"], ["type": "assistant"], ["type": "ai-title", "aiTitle": "Ticket 7892 de Entregáveis"], ["type": "last-prompt"]])
        XCTAssertEqual(SessionNaming.aiTitle(inTail: data, partialFirst: false), "Ticket 7892 de Entregáveis")
    }

    func testACutFirstLineIsIgnoredAndMissingTitleIsNil() {
        let data = Data("ta\":\"cortada\"}\n".utf8) + jsonl([["type": "user"]])
        XCTAssertNil(SessionNaming.aiTitle(inTail: data))
        let withTitle = Data("lixo{{\n".utf8) + jsonl([["type": "ai-title", "aiTitle": "  Nome  "]])
        XCTAssertEqual(SessionNaming.aiTitle(inTail: withTitle), "Nome", "espaços saem, e a linha cortada do começo não atrapalha")
    }

    func testFirstMessageDropsPastedTextAndShortensLinks() {
        XCTAssertEqual(SessionNaming.cleanFirstMessage("Preciso corrigir esse zod.  enabler/1007-aplicacao-zod-maps    <pasted_content id=\"93be\"> muito texto\ncolado"), "Preciso corrigir esse zod. enabler/1007-aplicacao-zod-maps")
        XCTAssertEqual(SessionNaming.cleanFirstMessage("Faça o code review desse ticket https://dev.azure.com/acme-org/Acme/_boards/board/t/Eng/Backlog?workitem=7892"), "Faça o code review desse ticket dev.azure.com/…/7892")
        XCTAssertEqual(SessionNaming.cleanFirstMessage("<pasted_content id=\"c1\">a</pasted_content> Leia o handoff"), "Leia o handoff")
    }

    func testWhenNothingReadableIsLeftThereIsNoName() {
        XCTAssertNil(SessionNaming.cleanFirstMessage("<pasted_content id=\"x\">só texto colado"))
        XCTAssertNil(SessionNaming.cleanFirstMessage("https://dev.azure.com/acme-org/Acme/_boards/board/t/Eng/7892"), "só um link: não diz nada")
        XCTAssertNil(SessionNaming.cleanFirstMessage("   \n  "))
    }

    func testLongNamesAreCut() {
        let long = String(repeating: "palavra ", count: 30)
        XCTAssertLessThanOrEqual(SessionNaming.cleanFirstMessage(long)?.count ?? 0, SessionNaming.maxLength)
        XCTAssertTrue(SessionNaming.cleanFirstMessage(long)?.hasSuffix("…") ?? false)
    }

    func testTheClaudeTitleBeatsTheFirstMessageAndTheProjectIsTheLastResort() {
        XCTAssertEqual(SessionNaming.resolve(aiTitle: "Título", firstMessage: "Primeira"), "Título")
        XCTAssertEqual(SessionNaming.resolve(aiTitle: nil, firstMessage: "Primeira mensagem"), "Primeira mensagem")
        XCTAssertEqual(SessionNaming.resolve(aiTitle: "  ", firstMessage: "Primeira"), "Primeira")
        XCTAssertNil(SessionNaming.resolve(aiTitle: nil, firstMessage: "<pasted_content id=\"x\">só colado"))
    }

    func testReadingAFileOnlyInsideTheAllowedFolderAndOnlyWhenItChanged() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sn-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("s.jsonl")
        try jsonl([["type": "user", "message": ["role": "user", "content": "Preciso corrigir o menu"], "cwd": "/p"]]).write(to: file)
        let first = try XCTUnwrap(SessionTitleStore.read(path: file.path, allowedRoots: [root], known: nil))
        XCTAssertEqual(first.name, "Preciso corrigir o menu", "sem título do Claude: a primeira mensagem")
        XCTAssertNil(SessionTitleStore.read(path: file.path, allowedRoots: [root], known: first.key), "o arquivo não mudou: nada a ler")
        var more = try Data(contentsOf: file); more.append(Data("\n".utf8) + jsonl([["type": "ai-title", "aiTitle": "Correção do menu"]]))
        try more.write(to: file)
        XCTAssertEqual(SessionTitleStore.read(path: file.path, allowedRoots: [root], known: first.key)?.name, "Correção do menu", "agora há título do Claude")
        XCTAssertNil(SessionTitleStore.read(path: file.path, allowedRoots: [root.appendingPathComponent("outra")], known: nil), "fora da pasta permitida: não lê")
    }
}

@MainActor
final class TerminalConversationNameTests: XCTestCase {
    func testATerminalWithAClaudeConversationIsNamedByThatConversation() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("tn-\(UUID().uuidString)")))
        shell.terminalFactory = { kind, d in TerminalSession(kind: kind, directory: d, command: "cat") }
        shell.openTerminal(.claude, in: "/tmp/Acme")
        defer { shell.endAll() }
        let t = shell.terminalList[0]
        XCTAssertEqual(shell.displayName(t), "Acme · Claude", "sem sessão ainda: como sempre")
        var s = AgentSession(id: "s1", project: "Acme", cwd: "/tmp/Acme", status: .working, startedAt: .now, updatedAt: .now); s.pid = 4242
        shell.sessionsProvider = { [s] }
        XCTAssertEqual(shell.displayName(t), "Acme · Claude", "a sessão existe, mas ainda sem nome")
        XCTAssertNil(shell.conversationTitle(of: t, isInside: { $0 == 4242 && $1 == t.shellPid }))
        shell.sessionTitles.set("Ticket 7892 de Entregáveis", for: "s1")
        XCTAssertEqual(shell.conversationTitle(of: t, isInside: { $0 == 4242 && $1 == t.shellPid }), "Ticket 7892 de Entregáveis")
        XCTAssertNil(shell.conversationTitle(of: t, isInside: { _, _ in false }), "outro terminal: não é essa conversa")
    }
}
