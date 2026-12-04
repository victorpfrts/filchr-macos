import XCTest
import SwiftUI
@testable import Filchr

final class TranscriptParserTests: XCTestCase {
    private func rec(_ json: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any] }

    func testUserPromptAndAssistantAndTools() {
        let user = TranscriptParser.parse(rec(#"{"type":"user","uuid":"u1","message":{"role":"user","content":"Faça o build"}}"#), fallbackID: "x")
        XCTAssertEqual(user.map(\.kind), [.user]); XCTAssertEqual(user[0].text, "Faça o build")

        let asst = TranscriptParser.parse(rec(#"{"type":"assistant","uuid":"a1","message":{"role":"assistant","content":[{"type":"thinking","thinking":""},{"type":"text","text":"Vou compilar."},{"type":"tool_use","name":"Bash","input":{"command":"swift build"}}]}}"#), fallbackID: "x")
        XCTAssertEqual(asst.map(\.kind), [.assistant, .tool])
        XCTAssertEqual(asst[1].name, "Bash"); XCTAssertEqual(asst[1].text, "swift build")

        let res = TranscriptParser.parse(rec(#"{"type":"user","uuid":"r1","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":"Build complete!\nsegunda linha","is_error":false}]}}"#), fallbackID: "x")
        XCTAssertEqual(res.map(\.kind), [.result]); XCTAssertEqual(res[0].text, "Build complete!")
    }

    func testIgnoresNoiseAndSubagents() {
        XCTAssertTrue(TranscriptParser.parse(rec(#"{"type":"user","message":{"role":"user","content":"<system-reminder>x</system-reminder>"}}"#), fallbackID: "x").isEmpty)
        XCTAssertTrue(TranscriptParser.parse(rec(#"{"type":"user","isMeta":true,"message":{"role":"user","content":"oi"}}"#), fallbackID: "x").isEmpty)
        XCTAssertTrue(TranscriptParser.parse(rec(#"{"type":"assistant","isSidechain":true,"message":{"role":"assistant","content":[{"type":"text","text":"sub"}]}}"#), fallbackID: "x").isEmpty)
        XCTAssertTrue(TranscriptParser.parse(rec(#"{"type":"attachment"}"#), fallbackID: "x").isEmpty)
        XCTAssertTrue(TranscriptParser.parse(rec(#"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"boom","is_error":true}]}}"#), fallbackID: "x")[0].text.hasPrefix("✗"))
    }

    func testTailDropsPartialFirstLineAndKeepsLast() {
        var s = "PARTIAL-LINE-CUT\n"
        for i in 0..<200 { s += #"{"type":"user","uuid":"u\#(i)","message":{"role":"user","content":"msg \#(i)"}}"# + "\n" }
        let lines = TranscriptTail.parseTail(Data(s.utf8), partialFirst: true)
        XCTAssertEqual(lines.count, TranscriptTail.maxLines)
        XCTAssertEqual(lines.last?.text, "msg 199")
    }

    @MainActor func testRefusesFilesOutsideClaudeFolder() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("x.jsonl")
        try? #"{"type":"user","uuid":"u","message":{"role":"user","content":"segredo"}}"#.write(to: tmp, atomically: true, encoding: .utf8)
        XCTAssertTrue(TranscriptTail(path: tmp.path).lines.isEmpty, "fora de ~/.claude não lê")
        XCTAssertEqual(TranscriptTail(path: tmp.path, allowedRoots: [FileManager.default.temporaryDirectory]).lines.count, 1)
        XCTAssertTrue(TranscriptTail(path: "/etc/passwd").lines.isEmpty)
    }
}

@MainActor
final class ConversationStoreTests: XCTestCase {
    func testOpenBackCollapse() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(AgentSession(id: "1", project: "p", status: .working, startedAt: .now, updatedAt: .now)))
        s.open("1"); XCTAssertEqual(s.mode, .conversation)
        s.back(); XCTAssertEqual(s.mode, .expanded)
        s.open("1"); s.collapse(); XCTAssertEqual(s.mode, .extended); XCTAssertNil(s.openedID)
        s.open("1"); s.apply(.remove(id: "1")); XCTAssertEqual(s.mode, .hidden)
    }
    func testHandleSafety() {
        XCTAssertTrue(TerminalOpener.isSafeToken("term_368c8e60-1461-48c0-896f-5a3c5faf58db"))
        XCTAssertFalse(TerminalOpener.isSafeToken("x; rm -rf ~")); XCTAssertFalse(TerminalOpener.isSafeToken(""))
    }
}

private func failure(_ r: Result<Void, TerminalSender.Failure>) -> TerminalSender.Failure? {
    if case .failure(let f) = r { return f }
    return nil
}

final class TerminalSenderTests: XCTestCase {
    func testSanitizeKeepsOneLineAndDropsControlChars() {
        XCTAssertEqual(TerminalSender.sanitize("  olá  "), "olá")
        XCTAssertEqual(TerminalSender.sanitize("linha1\nrm -rf ~\rlinha3"), "linha1 rm -rf ~ linha3")
        XCTAssertEqual(TerminalSender.sanitize("a\u{1B}[31mb"), "a [31mb", "ESC vira espaço: não injeta teclas")
        XCTAssertNil(TerminalSender.sanitize("   \n\t "))
        XCTAssertEqual(TerminalSender.sanitize(String(repeating: "x", count: 5000))?.count, TerminalSender.maxLength)
    }

    func testCannotTypeDuringPermissionDialog() {
        var s = AgentSession(id: "1", project: "p", status: .waitingApproval, startedAt: .now, updatedAt: .now)
        XCTAssertFalse(s.canTypeNow, "teclas iriam para o diálogo de permissão")
        s.status = .working; XCTAssertTrue(s.canTypeNow)
        s.status = .done; XCTAssertTrue(s.canTypeNow)
    }

    func testOnlyTerminalsWithHandleCanReceiveText() {
        var s = AgentSession(id: "1", project: "p", status: .working, startedAt: .now, updatedAt: .now)
        XCTAssertFalse(TerminalSender.canSend(s), "sem handle (outro terminal)")
        s.orcaHandle = "x; rm -rf ~"; XCTAssertFalse(TerminalSender.canSend(s), "handle inseguro")
    }

    func testRejectsWhenUnavailableOrEmpty() async {
        let s = AgentSession(id: "1", project: "p", status: .working, startedAt: .now, updatedAt: .now)
        let r1 = await TerminalSender.send("oi", to: s); XCTAssertEqual(failure(r1), .unavailable)
        let r2 = await TerminalSender.interrupt(s); XCTAssertEqual(failure(r2), .unavailable)
    }

    /// Integração real com o Orca (ORCA_INTEGRATION=1): cria uma aba `cat -v`, envia texto e Esc, confere a tela e fecha.
    func testOrcaRoundTrip() async throws {
        guard ProcessInfo.processInfo.environment["ORCA_INTEGRATION"] != nil,
              FileManager.default.isExecutableFile(atPath: TerminalOpener.orcaCLI) else { throw XCTSkip("ORCA_INTEGRATION não definido") }
        func orca(_ args: [String]) -> [String: Any] {
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: TerminalOpener.orcaCLI); p.arguments = args; p.standardOutput = out
            try? p.run(); let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
            return (try? JSONSerialization.jsonObject(with: d) as? [String: Any]) ?? [:]
        }
        let created = orca(["terminal", "create", "--worktree", "path:\(NSHomeDirectory())/Documents/Development", "--title", "filchr-it", "--command", "cat -v", "--json"])
        let handle = ((created["result"] as? [String: Any])?["terminal"] as? [String: Any])?["handle"] as? String
        let h = try XCTUnwrap(handle)
        defer { _ = orca(["terminal", "close", "--terminal", h, "--tab", "--json"]) }
        try await Task.sleep(for: .seconds(2))

        var s = AgentSession(id: "1", project: "p", status: .working, startedAt: .now, updatedAt: .now)
        s.orcaHandle = h
        XCTAssertTrue(TerminalSender.canSend(s))
        let title = await TerminalSender.title(of: s); XCTAssertEqual(title, "filchr-it")
        let sent = await TerminalSender.send("mensagem do notch\nsegunda linha", to: s); XCTAssertNil(failure(sent))
        let esc = await TerminalSender.interrupt(s); XCTAssertNil(failure(esc))
        try await Task.sleep(for: .seconds(1.5))
        let screen = orca(["terminal", "read", "--terminal", h, "--screen", "--json"])
        let tail = (((screen["result"] as? [String: Any])?["terminal"] as? [String: Any])?["tail"] as? [String] ?? []).joined(separator: "\n")
        XCTAssertTrue(tail.contains("mensagem do notch segunda linha"), "chegou numa linha só: \(tail)")
        XCTAssertTrue(tail.contains("^["), "Esc chegou")
    }
}

final class AnsiAndTypingTests: XCTestCase {
    func testStripsTerminalColorCodes() {
        XCTAssertEqual(TranscriptParser.stripANSI("\u{1B}[0;36m106 |\u{1B}[0;0m texto \u{1B}[1;31merro\u{1B}[0m"), "106 | texto erro")
    }

    @MainActor func testTypingNeedsBothFieldFocusAndKeyboard() {
        let s = SessionStore(provider: FakeProvider())
        s.setFieldFocused(true); XCTAssertFalse(s.isTyping, "foco automático do SwiftUI, sem o teclado da janela")
        s.setPanelKey(true); XCTAssertTrue(s.isTyping)
        s.setFieldFocused(false); XCTAssertFalse(s.isTyping, "Esc")
        s.setFieldFocused(true); s.setPanelKey(false); XCTAssertFalse(s.isTyping, "clicou fora")
    }
}

final class LongTextTests: XCTestCase {
    func testLongAssistantTextIsNotCutAt700() {
        let long = String(repeating: "palavra ", count: 400)   // 3200 caracteres
        let rec = try! JSONSerialization.jsonObject(with: Data(#"{"type":"assistant","uuid":"a","message":{"role":"assistant","content":[{"type":"text","text":"\#(long)"}]}}"#.utf8)) as! [String: Any]
        let lines = TranscriptParser.parse(rec, fallbackID: "x")
        XCTAssertEqual(lines.first?.text.count, long.trimmingCharacters(in: .whitespaces).count)
        XCTAssertFalse(lines.first?.text.hasSuffix("…") ?? true)
    }

    func testMarkdownIsRenderedNotShownRaw() {
        let out = String(LineView.styled("## Título\nUm **negrito** e `código`").characters)
        XCTAssertFalse(out.contains("**")); XCTAssertFalse(out.contains("##")); XCTAssertFalse(out.contains("`"))
        XCTAssertTrue(out.contains("Título") && out.contains("negrito") && out.contains("código"))
    }
}

final class UsageLevelTests: XCTestCase {
    func testNeutralUntilTheWarningThresholdThenRed() {
        XCTAssertEqual(Color.level(0.0), Color.usageNeutral); XCTAssertEqual(Color.level(0.62), Color.usageNeutral, "62% é uso normal: sem cor de alarme")
        XCTAssertEqual(Color.level(0.84), Color.usageNeutral)
        XCTAssertEqual(Color.level(0.85), .bad, "vermelho a partir de 85%"); XCTAssertEqual(Color.level(1.0), .bad)
    }
}

@MainActor
final class TailCostProbe: XCTestCase {
    /// Medição (TAIL_PROBE=<arquivo de transcript>): quanto custa reler o fim de uma conversa grande, hoje, na thread principal.
    func testReloadCostOnALargeTranscript() throws {
        guard let path = ProcessInfo.processInfo.environment["TAIL_PROBE"] else { throw XCTSkip("TAIL_PROBE não definido") }
        let size = (try FileManager.default.attributesOfItem(atPath: path)[.size] as? UInt64) ?? 0
        var times: [Double] = []
        for _ in 0..<5 {
            let t = Date(); let tail = TranscriptTail(path: path); _ = tail.lines.count
            times.append(Date().timeIntervalSince(t) * 1000)
        }
        print("TAIL_PROBE arquivo=\(size / 1_000_000) MB, custo de cada releitura (ms): \(times.map { Int($0) })")
    }
}

@MainActor
final class TranscriptMissingFileTests: XCTestCase {
    func testMissingFileIsReportedAndClearsWhenItAppears() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("s.jsonl")
        XCTAssertTrue(TranscriptTail(path: file.path, allowedRoots: [root]).fileMissing)
        try "{}\n".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertFalse(TranscriptTail(path: file.path, allowedRoots: [root]).fileMissing)
        XCTAssertTrue(TranscriptTail(path: "/etc/passwd", allowedRoots: [root]).fileMissing, "fora das pastas permitidas também não há o que mostrar")
    }
}
