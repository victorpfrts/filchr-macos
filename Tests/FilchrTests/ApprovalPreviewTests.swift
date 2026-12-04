import XCTest
import SwiftUI
@testable import Filchr

@MainActor
final class ApprovalPreviewTests: XCTestCase {
    private func session(_ id: String = "1", _ tool: String = "Edit", cmd: String = "~/p/a.swift", manual: Bool = false, preview: ApprovalPreview? = nil, asked: TimeInterval = 0) -> AgentSession {
        var s = AgentSession(id: id, project: "p", cwd: "/Users/x/p", status: .waitingApproval, toolName: tool, command: cmd, manual: manual, startedAt: .now, updatedAt: .now)
        s.preview = preview; s.askedAt = .now.addingTimeInterval(asked)
        return s
    }

    // MARK: montar (hook)

    func testEditViraUmaPeca() {
        let p = ApprovalPreview.make(tool: "Edit", input: ["file_path": "/a/b.swift", "old_string": "let a = 1", "new_string": "let a = 2"])
        XCTAssertEqual(p?.pieces, [.init(old: "let a = 1", new: "let a = 2")]); XCTAssertEqual(p?.isNewFile, false)
    }

    func testWriteMostraOConteudoComoAdicionado() {
        let p = ApprovalPreview.make(tool: "Write", input: ["file_path": "/a/n.txt", "content": "um\ndois\n"])!
        let r = p.render()
        XCTAssertEqual(r.added, 2); XCTAssertEqual(r.removed, 0)
        XCTAssertEqual(r.lines.map(\.text), ["um", "dois"]); XCTAssertTrue(r.lines.allSatisfy { $0.kind == .added })
    }

    func testMultiEditCortaEmTresEContaOResto() {
        let edits = (1...5).map { ["old_string": "a\($0)", "new_string": "b\($0)"] }
        let p = ApprovalPreview.make(tool: "MultiEdit", input: ["file_path": "/a", "edits": edits])!
        XCTAssertEqual(p.pieces.count, 3); XCTAssertEqual(p.omittedPieces, 2)
    }

    func testFerramentasSemConteudoNaoTemPrevia() {
        XCTAssertNil(ApprovalPreview.make(tool: "Bash", input: ["command": "ls"]))
        XCTAssertNil(ApprovalPreview.make(tool: "Edit", input: ["file_path": "/a"]))
        XCTAssertNil(ApprovalPreview.make(tool: "Read", input: ["file_path": "/a"]))
    }

    func testTextoGrandeEhCortado() {
        let big = String(repeating: "x", count: 5_000)
        let p = ApprovalPreview.make(tool: "Write", input: ["file_path": "/a", "content": big])!
        XCTAssertLessThanOrEqual(p.pieces[0].new.count, ApprovalPreview.Limits.maxChars + 1)
    }

    func testIdaEVoltaPeloJson() throws {
        let p = ApprovalPreview.make(tool: "Edit", input: ["file_path": "/a/b.swift", "old_string": "x", "new_string": "y"])!
        let data = try JSONSerialization.data(withJSONObject: p.json)
        let back = ApprovalPreview(json: try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(back, p)
        XCTAssertNil(ApprovalPreview(json: nil)); XCTAssertNil(ApprovalPreview(json: ["path": "/a", "pieces": []]))
    }

    // MARK: desenhar (mini)

    func testDiffDeEdicaoMostraRemovidaEAdicionada() {
        let r = ApprovalPreview(path: "/a", isNewFile: false, pieces: [.init(old: "a\nvelha\nc", new: "a\nnova\nc")], omittedPieces: 0).render()
        XCTAssertEqual(r.added, 1); XCTAssertEqual(r.removed, 1)
        XCTAssertEqual(r.lines.map(\.kind), [.context, .removed, .added, .context])
    }

    func testPrefixoIgualEhElididoParaAMudancaAparecer() {
        let base = "    private static let sensitivePaths = ["
        let r = ApprovalPreview(path: "/a", isNewFile: false, pieces: [.init(old: base + "\".env\"]", new: base + "\".env\", \".aws/\"]")], omittedPieces: 0).render()
        XCTAssertTrue(r.lines[0].text.hasPrefix("…")); XCTAssertTrue(r.lines[1].text.hasPrefix("…"))
        XCTAssertTrue(r.lines[1].text.contains(".aws/"))
        XCTAssertLessThan(r.lines[1].text.count, base.count)            // o começo comum saiu
        let curto = ApprovalPreview(path: "/a", isNewFile: false, pieces: [.init(old: "let a = 1", new: "let a = 2")], omittedPieces: 0).render()
        XCTAssertEqual(curto.lines.map(\.text), ["let a = 1", "let a = 2"])      // linha curta fica inteira
    }

    func testLimiteDeLinhasContaOQueFicouDeFora() {
        let text = (1...20).map { "l\($0)" }.joined(separator: "\n")
        let r = ApprovalPreview(path: "/a", isNewFile: true, pieces: [.init(old: "", new: text)], omittedPieces: 0).render(maxLines: 6)
        XCTAssertEqual(r.lines.count, 6); XCTAssertEqual(r.hidden, 14); XCTAssertEqual(r.added, 20)
    }

    // MARK: pedido da vez e altura

    func testPreviaEhDoPrimeiroDaFilaEIgnoraPerguntas() {
        let p = ApprovalPreview(path: "/a/x.swift", isNewFile: true, pieces: [.init(old: "", new: "k")], omittedPieces: 0)
        XCTAssertEqual(ApprovalPreview.forMini(sessions: [session("2", preview: p, asked: 5), session("1", preview: nil, asked: 1)])?.path, nil)      // o da vez (1) não tem prévia
        XCTAssertEqual(ApprovalPreview.forMini(sessions: [session("2", preview: p, asked: 1), session("1", preview: nil, asked: 5)])?.path, "/a/x.swift")
        XCTAssertNil(ApprovalPreview.forMini(sessions: [session("1", manual: true, preview: p)]))
    }

    func testMiniCresceComAPrevia() {
        let notch = NotchMetrics(width: 190, height: 32), layout = NotchLayout()
        let p = ApprovalPreview(path: "/a", isNewFile: true, pieces: [.init(old: "", new: "a\nb\nc")], omittedPieces: 0)
        let plain = layout.size(.mini, notch: notch, sessions: [session()])
        let withPreview = layout.size(.mini, notch: notch, sessions: [session(preview: p)])
        XCTAssertEqual(withPreview.height - plain.height, 6 + 14 + 3 * 14 + 6 + 6)
    }

    // MARK: atalhos

    func testAtalhoAprovaOPedidoSimplesEAbreAListaNoPerigoso() {
        XCTAssertEqual(ApprovalHotkeyAction.resolve(approve: true, pending: [session("1", "Bash", cmd: "ls")]), .approve("1"))
        XCTAssertEqual(ApprovalHotkeyAction.resolve(approve: true, pending: [session("1", "Bash", cmd: "git push --force")]), .expand)
        XCTAssertEqual(ApprovalHotkeyAction.resolve(approve: true, pending: [session("1", "AskUserQuestion", manual: true)]), .expand)
        XCTAssertEqual(ApprovalHotkeyAction.resolve(approve: false, pending: [session("1", "Bash", cmd: "git push --force")]), .deny("1"))
        XCTAssertEqual(ApprovalHotkeyAction.resolve(approve: true, pending: []), .none)
    }

    // MARK: decisão e regra

    func testDecidirGravaAuditoriaEAlwaysCriaRegra() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("dec-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = SessionStore(provider: FakeProvider())
        store.audit = ApprovalAudit(url: dir.appendingPathComponent("audit.jsonl")); store.ruleStore = ApprovalRuleStore(url: dir.appendingPathComponent("rules.json"))
        var s = session("1", "Bash", cmd: "swift test --filter X"); s.cwd = "/Users/x/p"
        store.apply(.upsert(s))
        XCTAssertEqual(store.suggestedRule(for: store.sessions[0])?.commandPrefix, "swift test")
        store.alwaysAllow("1", via: .mini)
        XCTAssertEqual(store.ruleStore?.load().rules.first?.commandPrefix, "swift test")
        XCTAssertEqual(store.audit?.recent().first?.decision, .approved); XCTAssertEqual(store.audit?.recent().first?.via, .mini)
        XCTAssertEqual(store.sessions[0].status, .working)
    }

    func testPedidoPerigosoNaoOfereceSempre() {
        let store = SessionStore(provider: FakeProvider())
        var s = session("1", "Bash", cmd: "rm -rf build"); s.cwd = "/Users/x/p"
        store.apply(.upsert(s))
        XCTAssertNil(store.suggestedRule(for: store.sessions[0]))
        XCTAssertFalse(AgentsAlertSource.actions(for: store.sessions[0], canAlways: true).contains { $0.id == "always" })
        XCTAssertTrue(AgentsAlertSource.actions(for: session("2", "Bash", cmd: "ls"), canAlways: true).contains { $0.id == "always" })
    }

    // MARK: andamento das tarefas e resumo

    func testTodoProgressContaConcluidasEAchaAAtual() {
        let t = TodoProgress.parse(["todos": [["content": "a", "status": "completed"], ["content": "Rodar testes", "activeForm": "Rodando testes", "status": "in_progress"], ["content": "c", "status": "pending"]]])
        XCTAssertEqual(t, TodoProgress(done: 1, total: 3, current: "Rodando testes")); XCTAssertEqual(t?.label, "1/3")
        XCTAssertNil(TodoProgress.parse(["todos": []]))
    }

    func testListaDeTarefasSobreviveAosOutrosEventosEConcluidaSomeNoTurnoSeguinte() {
        let store = SessionStore(provider: FakeProvider())
        var a = AgentSession(id: "1", project: "p", status: .working, startedAt: .now, updatedAt: .now); a.todo = TodoProgress(done: 1, total: 2, current: "x")
        store.apply(.upsert(a))
        store.apply(.upsert(AgentSession(id: "1", project: "p", status: .working, toolName: "Bash", startedAt: .now, updatedAt: .now)))
        XCTAssertEqual(store.sessions[0].todo?.label, "1/2")
        var done = a; done.todo = TodoProgress(done: 2, total: 2, current: ""); store.apply(.upsert(done))
        store.apply(.upsert(AgentSession(id: "1", project: "p", status: .done, startedAt: .now, updatedAt: .now)))
        XCTAssertEqual(store.sessions[0].todo?.label, "2/2")          // ainda mostra o fim da lista
        store.apply(.upsert(AgentSession(id: "1", project: "p", status: .working, startedAt: .now, updatedAt: .now)))
        XCTAssertNil(store.sessions[0].todo)                          // turno novo: a lista concluída sai
    }

    func testEventoTrazPreviaETarefas() {
        let o: [String: Any] = ["id": "1", "status": "waiting", "preview": ["path": "/a", "new": true, "pieces": [["o": "", "n": "x"]]],
                                "todos": ["done": 1, "total": 4, "current": "c"]]
        guard case .upsert(let s)? = FileEventProvider.parse(o) else { return XCTFail() }
        XCTAssertEqual(s.preview?.path, "/a"); XCTAssertEqual(s.todo?.label, "1/4")
    }
}

@MainActor
final class ApprovalPreviewSnapshotTests: XCTestCase {
    /// SNAPSHOT_DIR gera PNGs da mini com a prévia do Edit e da lista com o andamento das tarefas.
    func testRender() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        func render(_ name: String, _ store: SessionStore, height: CGFloat) throws {
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: store, notch: notch)
            }.frame(width: 560, height: height)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
        let edit = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "1", project: "filchr", cwd: "/Users/x/filchr", status: .waitingApproval, toolName: "Edit", command: "~/filchr/Sources/Risk.swift", startedAt: .now, updatedAt: .now)
        s.preview = ApprovalPreview(path: "/Users/x/filchr/Sources/Risk.swift", isNewFile: false,
                                    pieces: [.init(old: "    private static let sensitivePaths = [\".env\", \".ssh/\"]\n    static func a() {}", new: "    private static let sensitivePaths = [\".env\", \".ssh/\", \".aws/\", \"secrets\"]\n    static func a() {}\n    static func b() {}")], omittedPieces: 0)
        edit.apply(.upsert(s))
        try render("mini-edit-preview", edit, height: 220)

        let list = SessionStore(provider: FakeProvider())
        var w = AgentSession(id: "2", project: "filchr", cwd: "/tmp", status: .working, toolName: "Bash", command: "swift test", phase: .tool, startedAt: .now.addingTimeInterval(-300), updatedAt: .now)
        w.todo = TodoProgress(done: 3, total: 7, current: "Rodando testes")
        var d = AgentSession(id: "3", project: "api", cwd: "/tmp", status: .done, message: "Pronto", startedAt: .now.addingTimeInterval(-900), updatedAt: .now)
        d.todo = TodoProgress(done: 4, total: 4, current: "")
        list.apply(.upsert(w)); list.apply(.upsert(d)); list.isExpanded = true
        try render("list-todo", list, height: 260)
    }
}
