import XCTest
@testable import Filchr

/// Ferramenta do MCP -> fila em arquivo -> app -> resposta, com as notas de verdade.
@MainActor
final class ToolRoundTripTests: XCTestCase {
    private func tempRoot() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }
    private func notes(_ root: URL) -> NoteStore { NoteStore(dir: root.appendingPathComponent("notes")) }
    private func request(_ texto: String, id: String = UUID().uuidString, tool: String = NoteTools.createName) -> ToolRequest {
        ToolRequest(id: id, tool: tool, args: ["texto": texto], pid: 1, at: 0)
    }

    // MARK: protocolo

    func testToolsAreListedOnlyWhenOffered() throws {
        let plain = MCPChannelHandler()
        let r0 = try XCTUnwrap(plain.reply(to: ["jsonrpc": "2.0", "id": 1, "method": "tools/list"]))
        XCTAssertEqual(((r0["result"] as? [String: Any])?["tools"] as? [Any])?.count, 0, "sem ferramentas, continua canal de mão única")

        var h = MCPChannelHandler()
        h.tools = NoteTools.definitions
        let r = try XCTUnwrap(h.reply(to: ["jsonrpc": "2.0", "id": 2, "method": "tools/list"]))
        let names = ((r["result"] as? [String: Any])?["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
        XCTAssertEqual(names, ["criar_nota", "listar_notas"])
        let init0 = try XCTUnwrap(h.reply(to: ["jsonrpc": "2.0", "id": 3, "method": "initialize", "params": [:]]))
        let caps = try XCTUnwrap((init0["result"] as? [String: Any])?["capabilities"] as? [String: Any])
        XCTAssertNotNil(caps["tools"], "com ferramentas, o servidor declara a capacidade")
        XCTAssertNotNil(caps["experimental"], "e continua sendo um canal")
    }

    func testToolCallReturnsTheInjectedResult() throws {
        var h = MCPChannelHandler()
        h.callTool = { name, args in ("ok \(name) \(args["texto"] as? String ?? "")", false) }
        let r = try XCTUnwrap(h.reply(to: ["jsonrpc": "2.0", "id": 9, "method": "tools/call", "params": ["name": "criar_nota", "arguments": ["texto": "oi"]]]))
        let res = try XCTUnwrap(r["result"] as? [String: Any])
        XCTAssertEqual((res["content"] as? [[String: Any]])?.first?["text"] as? String, "ok criar_nota oi")
        XCTAssertEqual(res["isError"] as? Bool, false)
    }

    // MARK: ferramentas de notas, no lado do app

    func testCreateNoteToolCreatesAMarkedNoteAndAnswersWithItsExpiry() throws {
        let store = notes(try tempRoot()), h = NoteTools.handlers(store: store)
        let resp = h[NoteTools.createName]!(request("Rodar a migração depois do deploy"))
        XCTAssertTrue(resp.ok)
        XCTAssertTrue(resp.text.contains("Nota criada") && resp.text.contains("Expira em 7 dias"), resp.text)
        let n = try XCTUnwrap(store.active.first)
        XCTAssertEqual(n.origin, "Claude Code", "a nota vem marcada como do Claude")
        XCTAssertEqual(n.text, "Rodar a migração depois do deploy")
    }

    func testRepeatedCallWithTheSameTextDoesNotCreateASecondNote() throws {
        let store = notes(try tempRoot()), h = NoteTools.handlers(store: store)
        _ = h[NoteTools.createName]!(request("igual"))
        let again = h[NoteTools.createName]!(request("igual"))   // o Claude repete uma chamada que expirou: id de pedido novo
        XCTAssertTrue(again.ok); XCTAssertTrue(again.text.contains("já existe"), again.text)
        XCTAssertEqual(store.notes.count, 1)
    }

    func testEmptyTextIsRefusedAndListShowsActiveNotes() throws {
        let store = notes(try tempRoot()), h = NoteTools.handlers(store: store)
        XCTAssertFalse(h[NoteTools.createName]!(request("   \n ")).ok)
        XCTAssertEqual(h[NoteTools.listName]!(request("", tool: NoteTools.listName)).text, "Não há notas ativas.")
        store.create(text: "Primeira linha\nresto", pinned: true)
        let list = h[NoteTools.listName]!(request("", tool: NoteTools.listName)).text
        XCTAssertTrue(list.contains("fixada") && list.contains("Primeira linha") && !list.contains("resto"), list)
    }

    // MARK: fila em arquivo

    /// O servidor espera fora da thread principal (como no processo real); o app atende na principal.
    func testRoundTripWithTheAppRunningIsFast() async throws {
        let root = try tempRoot(), queue = ToolRequestQueue(root: root), store = notes(root)
        let inbox = ToolRequestInbox(queue: queue, handlers: NoteTools.handlers(store: store))
        inbox.start(interval: 0.1)
        defer { inbox.stop() }

        let req = request("Rodar migração")
        let t0 = Date()
        try queue.enqueue(req)
        let resp = await Task.detached { queue.awaitResponse(id: req.id, timeout: 3) }.value
        let latency = Date().timeIntervalSince(t0)
        XCTAssertTrue(try XCTUnwrap(resp).ok)
        XCTAssertEqual(store.active.first?.text, "Rodar migração")
        XCTAssertLessThan(latency, 1.0, "latência: \(Int(latency * 1000)) ms")
    }

    func testAppClosedLeavesTheRequestQueuedAndItIsServedLater() throws {
        let root = try tempRoot(), queue = ToolRequestQueue(root: root), store = notes(root)
        let req = request("nota com app fechado")
        try queue.enqueue(req)
        XCTAssertNil(queue.awaitResponse(id: req.id, timeout: 0.3), "sem o app, o servidor não recebe resposta")
        XCTAssertEqual(ToolRequestInbox(queue: queue, handlers: NoteTools.handlers(store: store)).processOnce(), 1, "ao abrir, o pedido da fila é atendido")
        XCTAssertTrue(try XCTUnwrap(queue.response(for: req.id)).ok)
    }

    func testRestartDoesNotCreateTheNoteTwice() throws {
        let root = try tempRoot(), queue = ToolRequestQueue(root: root), store = notes(root)
        try queue.enqueue(request("uma vez só", id: "fixo-1"))
        XCTAssertEqual(ToolRequestInbox(queue: queue, handlers: NoteTools.handlers(store: store)).processOnce(), 1)
        XCTAssertEqual(ToolRequestInbox(queue: queue, handlers: NoteTools.handlers(store: store)).processOnce(), 0, "app reaberto relê tudo e ignora o que já foi respondido")
        XCTAssertEqual(store.notes.count, 1)
    }

    func testUnknownToolGetsAnError() throws {
        let root = try tempRoot(), queue = ToolRequestQueue(root: root)
        try queue.enqueue(request("x", id: "u1", tool: "apagar_tudo"))
        _ = ToolRequestInbox(queue: queue, handlers: [:]).processOnce()
        XCTAssertFalse(try XCTUnwrap(queue.response(for: "u1")).ok)
    }

    func testHalfWrittenLineIsLeftForTheNextRound() throws {
        let root = try tempRoot(), queue = ToolRequestQueue(root: root)
        try queue.enqueue(request("completa", id: "a"))
        let fd = open(queue.requestsFile.path, O_WRONLY | O_APPEND)
        _ = "{\"id\":\"b\",\"tool\":\"criar_nota\"".withCString { write(fd, $0, strlen($0)) }   // linha cortada, sem \n
        close(fd)
        let (items, off) = queue.requests(after: 0)
        XCTAssertEqual(items.map(\.id), ["a"])
        let fd2 = open(queue.requestsFile.path, O_WRONLY | O_APPEND)
        _ = ",\"args\":{\"texto\":\"x\"},\"pid\":1,\"at\":0}\n".withCString { write(fd2, $0, strlen($0)) }
        close(fd2)
        XCTAssertEqual(queue.requests(after: off).items.map(\.id), ["b"], "a linha completa é lida depois")
    }
}
