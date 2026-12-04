import XCTest
import AppKit
@testable import Filchr

final class MCPChannelHandlerTests: XCTestCase {
    private let h = MCPChannelHandler()

    func testInitializeDeclaresTheChannelCapability() throws {
        let r = try XCTUnwrap(h.reply(to: ["jsonrpc": "2.0", "id": 1, "method": "initialize",
                                            "params": ["protocolVersion": "2025-06-18", "capabilities": [:], "clientInfo": ["name": "claude-code"]]]))
        XCTAssertEqual(r["id"] as? Int, 1)
        let result = try XCTUnwrap(r["result"] as? [String: Any])
        XCTAssertEqual(result["protocolVersion"] as? String, "2025-06-18", "devolve a versão que o cliente propôs")
        let caps = try XCTUnwrap(result["capabilities"] as? [String: Any])
        let exp = try XCTUnwrap(caps["experimental"] as? [String: Any])
        XCTAssertNotNil(exp["claude/channel"], "é isto que registra o canal")
        XCTAssertNil(caps["tools"], "canal de mão única: sem ferramentas")
        XCTAssertEqual((result["serverInfo"] as? [String: Any])?["name"] as? String, "filchr")
        XCTAssertFalse((result["instructions"] as? String ?? "").isEmpty)
    }

    func testNotificationsGetNoReplyAndUnknownRequestsGetAnError() {
        XCTAssertNil(h.reply(to: ["jsonrpc": "2.0", "method": "notifications/initialized"]))
        let e = h.reply(to: ["jsonrpc": "2.0", "id": 7, "method": "foo/bar"])
        XCTAssertEqual((e?["error"] as? [String: Any])?["code"] as? Int, -32601)
        XCTAssertNotNil(h.reply(to: ["jsonrpc": "2.0", "id": 8, "method": "ping"])?["result"])
        XCTAssertNotNil(h.reply(to: ["jsonrpc": "2.0", "id": 9, "method": "tools/list"])?["result"])
        XCTAssertNil(h.reply(to: ["not": "a message"]))
    }

    func testPushNotificationShape() throws {
        let n = MCPChannelHandler.notification(text: "oi do notch", messageID: "abc")
        XCTAssertEqual(n["method"] as? String, "notifications/claude/channel"); XCTAssertNil(n["id"], "notificação não tem id")
        let p = try XCTUnwrap(n["params"] as? [String: Any])
        XCTAssertEqual(p["content"] as? String, "oi do notch")
        let meta = try XCTUnwrap(p["meta"] as? [String: String])
        for k in meta.keys { XCTAssertTrue(k.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }, "chaves só com letras, números e _") }
    }
}

final class ChannelSenderTests: XCTestCase {
    private func session(pid: Int32) -> AgentSession {
        var s = AgentSession(id: "s", project: "p", status: .working, startedAt: .now, updatedAt: .now); s.pid = pid; return s
    }

    func testCleaningKeepsNewlinesButDropsControlCharacters() {
        XCTAssertEqual(ChannelSender.clean("linha 1\nlinha 2"), "linha 1\nlinha 2")
        XCTAssertEqual(ChannelSender.clean("  oi\u{1B}[31m  "), "oi[31m")
        XCTAssertNil(ChannelSender.clean(" \n\t "))
        XCTAssertEqual(ChannelSender.clean(String(repeating: "x", count: 20_000))?.count, ChannelSender.maxLength)
    }

    func testNotAvailableWithoutRegistrationOrPid() async {
        XCTAssertFalse(ChannelSender.isAvailable(session(pid: 0)))
        XCTAssertFalse(ChannelSender.isAvailable(session(pid: 999_999)))
        let r = await ChannelSender.send("oi", to: session(pid: 0)); if case .failure(let f) = r { XCTAssertEqual(f, .unavailable) } else { XCTFail() }
    }

    func testAppendWritesOneJsonLineAndAckLookup() throws {
        let pid: Int32 = 424_242
        let inbox = ChannelPaths.inbox(pid), acks = ChannelPaths.acks(pid)
        try? FileManager.default.removeItem(at: inbox); try? FileManager.default.removeItem(at: acks)
        defer { try? FileManager.default.removeItem(at: inbox); try? FileManager.default.removeItem(at: acks) }
        XCTAssertTrue(ChannelSender.append("primeira", id: "id1", pid: pid)); XCTAssertTrue(ChannelSender.append("segunda\ncom quebra", id: "id2", pid: pid))
        let lines = try String(contentsOf: inbox, encoding: .utf8).split(separator: "\n")
        XCTAssertEqual(lines.count, 2, "uma linha JSON por mensagem, mesmo com quebra dentro do texto")
        let o = try JSONSerialization.jsonObject(with: Data(lines[1].utf8)) as? [String: Any]
        XCTAssertEqual(o?["text"] as? String, "segunda\ncom quebra")
        XCTAssertFalse(ChannelSender.acked("id1", pid: pid))
        try "id1\n".write(to: acks, atomically: true, encoding: .utf8)
        XCTAssertTrue(ChannelSender.acked("id1", pid: pid)); XCTAssertFalse(ChannelSender.acked("id2", pid: pid))
    }
}

final class ChannelMessageInTranscriptTests: XCTestCase {
    func testMessageFromTheNotchShowsAsYourOwnText() throws {
        let rec = try JSONSerialization.jsonObject(with: Data(#"{"type":"user","uuid":"u","message":{"role":"user","content":"<channel source=\"filchr\" sender=\"notch\" message_id=\"x\">Qual é o próximo passo?</channel>"}}"#.utf8)) as! [String: Any]
        let lines = TranscriptParser.parse(rec, fallbackID: "f")
        XCTAssertEqual(lines.map(\.kind), [.user]); XCTAssertEqual(lines.first?.text, "Qual é o próximo passo?")
    }

    func testOtherChannelsAndSystemTagsAreStillIgnored() throws {
        let other = try JSONSerialization.jsonObject(with: Data(#"{"type":"user","message":{"role":"user","content":"<channel source=\"telegram\">oi</channel>"}}"#.utf8)) as! [String: Any]
        XCTAssertTrue(TranscriptParser.parse(other, fallbackID: "f").isEmpty)
    }
}

@MainActor
final class RouterTests: XCTestCase {
    func testNoRouteMeansReadOnlyAndTypingOffOtherwise() {
        var s = AgentSession(id: "s", project: "p", status: .working, startedAt: .now, updatedAt: .now)
        XCTAssertNil(MessageRouter.route(for: s)); XCTAssertFalse(MessageRouter.canTypeNow(s))
        s.orcaHandle = "term_abc"                         // só há caminho por teclas se o Orca existir nesta máquina
        if FileManager.default.isExecutableFile(atPath: TerminalOpener.orcaCLI) {
            XCTAssertEqual(MessageRouter.route(for: s), .orca)
            s.status = .waitingApproval; XCTAssertFalse(MessageRouter.canTypeNow(s), "por teclas, não com um diálogo aberto")
        }
    }
}

final class RealChannelRecordTests: XCTestCase {
    /// O registro real gravado pelo Claude Code: mensagem de canal marcada como isMeta, com origin.kind == channel.
    func testTheRealRecordFormatShowsUp() throws {
        let json = #"{"type":"user","isMeta":true,"uuid":"14e0","message":{"role":"user","content":"<channel source=\"filchr\" sender=\"notch\" message_id=\"62F5\">\nResponda apenas com a palavra CANAL-OK e mais nada.\n</channel>"},"origin":{"kind":"channel","server":"filchr"}}"#
        let lines = TranscriptParser.parse(try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], fallbackID: "f")
        XCTAssertEqual(lines.map(\.kind), [.user]); XCTAssertEqual(lines.first?.text, "Responda apenas com a palavra CANAL-OK e mais nada.")
    }

    func testOrdinaryMetaRecordsAreStillHidden() throws {
        let json = #"{"type":"user","isMeta":true,"message":{"role":"user","content":"texto de bastidor"}}"#
        XCTAssertTrue(TranscriptParser.parse(try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any], fallbackID: "f").isEmpty)
    }

    /// Integração real (CHANNEL_PID=<pid de um Claude aberto com o canal>): envia e espera a confirmação de entrega.
    func testSendReachesARealSession() async throws {
        guard let raw = ProcessInfo.processInfo.environment["CHANNEL_PID"], let pid = Int32(raw) else { throw XCTSkip("CHANNEL_PID não definido") }
        var s = AgentSession(id: "s", project: "p", status: .done, startedAt: .now, updatedAt: .now); s.pid = pid
        XCTAssertTrue(ChannelSender.isAvailable(s))
        let r = await ChannelSender.send("Pelo teste automatizado: responda apenas com a palavra TESTE-OK.", to: s)
        if case .failure(let f) = r { XCTFail("falhou: \(f)") }
    }
}

final class ImagePasteTests: XCTestCase {
    private func samplePNG() -> Data {
        let img = NSImage(size: NSSize(width: 80, height: 40)); img.lockFocus(); NSColor.systemOrange.setFill(); NSRect(x: 0, y: 0, width: 80, height: 40).fill(); img.unlockFocus()
        return ClipboardImage.pngData(img)!
    }

    func testComposePutsThePathAndKeepsTheCaption() {
        XCTAssertEqual(ImageMessage.compose(caption: "O que há de errado aqui?", imagePaths: ["/tmp/a.png"]), "O que há de errado aqui?\n\n[imagem anexada: /tmp/a.png]")
        XCTAssertEqual(ImageMessage.compose(caption: "  ", imagePaths: ["/tmp/a.png"]), "Veja esta imagem que anexei.\n[imagem anexada: /tmp/a.png]", "sem legenda: ainda é uma mensagem válida")
        XCTAssertEqual(ImageMessage.compose(caption: "Compare", imagePaths: ["/tmp/a.png", "/tmp/b.png"]), "Compare\n\n[imagem anexada: /tmp/a.png]\n[imagem anexada: /tmp/b.png]", "uma linha por imagem")
        XCTAssertTrue(ImageMessage.compose(caption: nil, imagePaths: ["/a", "/b", "/c"]).hasPrefix("Veja estas 3 imagens"))
    }

    func testCapturesAnImageAndSavesItAsPNG() throws {
        let pb = NSPasteboard.withUniqueName(); defer { pb.releaseGlobally() }
        pb.clearContents(); pb.setData(samplePNG(), forType: .png)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("an-paste-\(UUID().uuidString)"); defer { try? FileManager.default.removeItem(at: dir) }
        let got = try XCTUnwrap(ClipboardImage.capture(pb, into: dir))
        XCTAssertTrue(got.path.hasPrefix(dir.path) && got.path.hasSuffix(".png"))
        XCTAssertNotNil(NSImage(contentsOfFile: got.path), "o arquivo salvo abre como imagem"); XCTAssertNotNil(got.thumbnail)
    }

    func testTextOnClipboardMeansNormalPaste() {
        let pb = NSPasteboard.withUniqueName(); defer { pb.releaseGlobally() }
        pb.clearContents(); pb.setString("texto copiado", forType: .string); pb.setData(samplePNG(), forType: .png)     // página copiada: texto + imagem
        XCTAssertNil(ClipboardImage.capture(pb, into: FileManager.default.temporaryDirectory), "com texto junto, o ⌘V cola o texto")
        pb.clearContents(); XCTAssertNil(ClipboardImage.capture(pb, into: FileManager.default.temporaryDirectory), "área vazia")
    }

    func testCleaningRemovesOnlyOldFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("an-clean-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        let old = dir.appendingPathComponent("old.png"), fresh = dir.appendingPathComponent("fresh.png")
        try Data([1]).write(to: old); try Data([1]).write(to: fresh)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-10 * 86_400)], ofItemAtPath: old.path)
        ClipboardImage.cleanOld(days: 7, in: dir)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: fresh.path))
    }

    @MainActor func testStoreKeepsTheImageOnlyWhileTheConversationIsOpen() {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(AgentSession(id: "a", project: "a", status: .done, startedAt: .now, updatedAt: .now)))
        s.apply(.upsert(AgentSession(id: "b", project: "b", status: .done, startedAt: .now, updatedAt: .now)))
        s.open("a"); s.attachImage(PastedImage(path: "/tmp/x.png", thumbnail: nil)); XCTAssertEqual(s.pastedImages.count, 1)
        s.open("a"); XCTAssertEqual(s.pastedImages.count, 1, "mesma conversa: mantém")
        s.open("b"); XCTAssertTrue(s.pastedImages.isEmpty, "outra conversa: descarta")
        s.attachImage(PastedImage(path: "/tmp/y.png", thumbnail: nil)); s.back(); XCTAssertTrue(s.pastedImages.isEmpty)
    }
}

@MainActor
final class MultiImageTests: XCTestCase {
    private func image(_ n: Int) -> PastedImage {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("mi-\(UUID().uuidString)-\(n).png").path
        FileManager.default.createFile(atPath: path, contents: Data([1])); return PastedImage(path: path, thumbnail: nil)
    }
    private func openStore() -> SessionStore {
        let s = SessionStore(provider: FakeProvider())
        s.apply(.upsert(AgentSession(id: "a", project: "a", status: .done, startedAt: .now, updatedAt: .now))); s.open("a"); return s
    }

    func testEachPasteAddsAnImageUpToTheLimit() {
        let s = openStore()
        for i in 0..<SessionStore.maxImages { XCTAssertTrue(s.attachImage(image(i))) }
        XCTAssertEqual(s.pastedImages.count, 5)
        let extra = image(99)
        XCTAssertFalse(s.attachImage(extra), "a 6ª não entra")
        XCTAssertEqual(s.pastedImages.count, 5); XCTAssertNotNil(s.attachNotice)
        XCTAssertFalse(FileManager.default.fileExists(atPath: extra.path), "o arquivo da imagem recusada é apagado")
    }

    func testRemoveOneAndRemoveAll() {
        let s = openStore(); let a = image(1), b = image(2), c = image(3)
        [a, b, c].forEach { s.attachImage($0) }
        s.removeImage(b.path); XCTAssertEqual(s.pastedImages.map(\.path), [a.path, c.path])
        s.clearImages(); XCTAssertTrue(s.pastedImages.isEmpty)
    }

    func testNoticeDisappearsOnItsOwn() async throws {
        let s = openStore(); (0..<6).forEach { s.attachImage(image($0)) }
        XCTAssertNotNil(s.attachNotice)
        try await Task.sleep(for: .seconds(3)); XCTAssertNil(s.attachNotice)
    }

    func testConversationGrowsByTheTrayHeightAndTheWindowStillFits() {
        let notch = NotchMetrics(width: 190, height: 32)
        let l = NotchLayout()
        let plain = l.size(.conversation, notch: notch, sessions: []), withTray = l.size(.conversation, notch: notch, sessions: [], attachments: true)
        XCTAssertEqual(withTray.height - plain.height, NotchLayout.attachTray); XCTAssertEqual(withTray.width, plain.width)
        XCTAssertLessThanOrEqual(NotchLayout(.maximum).size(.conversation, notch: notch, sessions: [], attachments: true).height, NotchLayout.windowSize(notch: notch).height)
        XCTAssertEqual(l.size(.expanded, notch: notch, sessions: [], attachments: true).height, l.size(.expanded, notch: notch, sessions: []).height, "só a conversa cresce")
    }
}

final class OrcaRouteTests: XCTestCase {
    func testAHandleInheritedByAnotherTerminalIsDropped() {
        XCTAssertEqual(OrcaRoute.handle("term_abc", termApp: "com.apple.Terminal"), "")
        XCTAssertEqual(OrcaRoute.handle("term_abc", termApp: "com.googlecode.iterm2"), "")
    }
    func testAHandleFromOrcaOrFromAnOldEventWithoutTermAppIsKept() {
        XCTAssertEqual(OrcaRoute.handle("term_abc", termApp: "com.stablyai.orca"), "term_abc")
        XCTAssertEqual(OrcaRoute.handle("term_abc", termApp: ""), "term_abc")
    }
}
