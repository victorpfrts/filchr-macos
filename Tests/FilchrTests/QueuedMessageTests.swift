import XCTest
@testable import Filchr

final class QueuedMessageTests: XCTestCase {
    private func rec(_ json: String) -> [String: Any] { try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any] }
    private func lines(_ records: [String]) -> [ConvLine] {
        TranscriptTail.dropDeliveredQueued(records.enumerated().flatMap { TranscriptParser.parse(rec($1), fallbackID: "f\($0)") })
    }
    private func queued(_ text: String, id: String? = nil) -> String {
        let content = id.map { "<channel source=\\\"filchr\\\" sender=\\\"notch\\\" message_id=\\\"\($0)\\\">\\n\(text)\\n</channel>" } ?? text
        return #"{"type":"queue-operation","operation":"enqueue","timestamp":"2026-09-29T00:29:27.509Z","content":"\#(content)"}"#
    }
    private func processed(_ text: String, id: String? = nil) -> String {
        let content = id.map { "<channel source=\\\"filchr\\\" sender=\\\"notch\\\" message_id=\\\"\($0)\\\">\\n\(text)\\n</channel>" } ?? text
        return #"{"type":"user","isMeta":\#(id != nil),"uuid":"u","message":{"role":"user","content":"\#(content)"}\#(id != nil ? #","origin":{"kind":"channel"}"# : "")}"#
    }

    func testQueuedChannelMessageShowsRightAway() {
        let l = lines([queued("Responda só: ok.", id: "ABC")])
        XCTAssertEqual(l.count, 1); XCTAssertTrue(l[0].queued); XCTAssertEqual(l[0].text, "Responda só: ok."); XCTAssertEqual(l[0].messageID, "ABC")
    }

    func testProcessedMessageReplacesTheQueuedOne() {
        let l = lines([queued("oi", id: "ABC"), processed("oi", id: "ABC")])
        XCTAssertEqual(l.count, 1); XCTAssertFalse(l[0].queued, "só a real fica")
    }

    func testTypedMessagesAreMatchedByText() {
        XCTAssertEqual(lines([queued("faça o build"), processed("faça o build")]).map(\.queued), [false])
        XCTAssertEqual(lines([queued("faça o build")]).map(\.queued), [true], "ainda na fila")
    }

    func testTheSameTextTwiceIsNotMergedIntoOne() {
        let l = lines([queued("ok"), processed("ok"), queued("ok")])          // 2ª ainda na fila
        XCTAssertEqual(l.map(\.queued), [false, true], "cada mensagem consome uma só")
    }

    func testOtherSourcesAndSystemTagsInTheQueueAreIgnored() {
        XCTAssertTrue(lines([queued("<system-reminder>x</system-reminder>")]).isEmpty)
        XCTAssertTrue(lines([#"{"type":"queue-operation","operation":"dequeue","content":"oi"}"#]).isEmpty, "só 'enqueue' interessa")
    }

    func testNormalizationIgnoresWhitespaceDifferences() {
        XCTAssertEqual(TranscriptTail.normalized("a  b\n\nc"), TranscriptTail.normalized("a b c"))
        XCTAssertNotEqual(TranscriptTail.normalized("a b"), TranscriptTail.normalized("a c"))
    }

    /// Verificação contra uma conversa real (REAL_QUEUE=<arquivo>): nenhuma mensagem do notch aparece duas vezes.
    @MainActor func testRealTranscriptHasNoDuplicatedNotchMessages() throws {
        guard let path = ProcessInfo.processInfo.environment["REAL_QUEUE"] else { throw XCTSkip("REAL_QUEUE não definido") }
        let all = TranscriptTail(path: path).lines
        let users = all.filter { $0.kind == .user }
        let dup = Dictionary(grouping: users.filter { $0.messageID != nil }, by: { $0.messageID! }).filter { $0.value.count > 1 }
        XCTAssertTrue(dup.isEmpty, "mensagens duplicadas: \(dup.keys)")
        print("REAL_QUEUE mensagens do usuário: \(users.count), ainda na fila: \(users.filter(\.queued).count)")
    }
}
