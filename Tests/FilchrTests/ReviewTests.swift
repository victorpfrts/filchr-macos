import XCTest
@testable import Filchr

final class ReviewTests: XCTestCase {
    private func comment(_ text: String = "Falta o id_ed25519.", path: String = "Sources/Risk.swift", side: ReviewComment.Side = .new, line: Int = 21, end: Int? = nil, quote: [String] = ["    private static let a = 1"]) -> ReviewComment {
        ReviewComment(path: path, side: side, line: line, endLine: end ?? line, quote: quote, text: text)
    }
    private func diff(_ lines: [(DiffLineKind, Int?, Int?, String)]) -> FileDiff {
        var f = FileDiff(path: "Sources/Risk.swift")
        f.hunks = [DiffHunk(header: "@@", lines: lines.map { DiffLine(kind: $0.0, oldNumber: $0.1, newNumber: $0.2, text: $0.3) })]
        return f
    }

    // MARK: formato

    func testMultilinhaNumeraEMostraTrechoEComentario() {
        let m = ReviewFormatter.message([comment(), comment("Cobrir o caso vazio.", path: "Tests/RiskTests.swift", line: 48, end: 50)], style: .multiline)
        XCTAssertTrue(m.hasPrefix("Revisão do diff (2 comentários). Responda a cada um e ajuste o código:"))
        XCTAssertTrue(m.contains("1. Sources/Risk.swift, linha 21\n   Trecho: private static let a = 1\n   Comentário: Falta o id_ed25519."))
        XCTAssertTrue(m.contains("2. Tests/RiskTests.swift, linhas 48–50"))
    }

    func testUmaLinhaNaoTemQuebraDeLinha() {
        let m = ReviewFormatter.message([comment("Linha um.\nLinha dois.", quote: ["a", "b"])], style: .oneLine)
        XCTAssertFalse(m.contains("\n"))
        XCTAssertTrue(m.contains("[1] Sources/Risk.swift, linha 21, trecho «a ⏎ b»: Linha um. Linha dois."))
        XCTAssertTrue(m.hasPrefix("Revisão do diff (1 comentário)."))
    }

    func testLadoAntigoEDesatualizadoApareceNoTexto() {
        let c = comment(side: .old, line: 19)
        let m = ReviewFormatter.message([c], style: .multiline, staleIDs: [c.id])
        XCTAssertTrue(m.contains("linha antiga 19 (a linha mudou depois do comentário)"))
    }

    func testTrechoGrandeELimitadoATresLinhasECentoEQuarentaCaracteres() {
        let long = String(repeating: "x", count: 300)
        let m = ReviewFormatter.message([comment(quote: [long, "b", "c", "d"])], style: .multiline)
        XCTAssertFalse(m.contains(String(repeating: "x", count: 141)))
        XCTAssertFalse(m.contains("d\n"))
    }

    func testLimitesPorEstiloEPonteiro() {
        XCTAssertTrue(ReviewFormatter.fits(String(repeating: "a", count: 4_000), style: .multiline))
        XCTAssertFalse(ReviewFormatter.fits(String(repeating: "a", count: 1_801), style: .oneLine))
        XCTAssertLessThan(ReviewFormatter.pointer(to: "/a/b.md", count: 3).count, 260)
        XCTAssertTrue(ReviewFormatter.pointer(to: "/a/b.md", count: 1).hasSuffix(": /a/b.md"))      // o caminho vai por último, sem pontuação colada
    }

    // MARK: âncora

    func testAncoraMantemMoveOuMarcaDesatualizado() {
        let c = comment(line: 21, quote: ["let a = 1"])
        XCTAssertEqual(ReviewAnchor.reconcile(c, in: diff([(.added, nil, 21, "  let a = 1")])), .ok)
        XCTAssertEqual(ReviewAnchor.reconcile(c, in: diff([(.added, nil, 25, "let a = 1"), (.added, nil, 40, "let a = 1")])), .moved(to: 25))
        XCTAssertEqual(ReviewAnchor.reconcile(c, in: diff([(.added, nil, 21, "let b = 2")])), .stale)
        XCTAssertEqual(ReviewAnchor.reconcile(comment(side: .old, line: 5, quote: ["x"]), in: diff([(.removed, 5, nil, "x")])), .ok)
        XCTAssertEqual(ReviewAnchor.reconcile(comment(side: .old, line: 5, quote: ["x"]), in: diff([(.added, nil, 5, "x")])), .stale)      // o lado importa
    }

    // MARK: destino

    func testDestinoPrefereSessaoAtivaEMaisRecenteDentroDaPasta() {
        func s(_ id: String, _ cwd: String, _ st: AgentStatus, _ age: TimeInterval) -> AgentSession {
            AgentSession(id: id, project: "p", cwd: cwd, status: st, startedAt: .now, updatedAt: Date(timeIntervalSince1970: 1_000 + age))
        }
        let all = [s("done-new", "/r", .done, 90), s("old", "/r/sub", .working, 1), s("new", "/r", .working, 50), s("other", "/outro", .working, 99), s("irmao", "/r-irmao", .working, 99)]
        XCTAssertEqual(ReviewDestination.candidates(repo: "/r", sessions: all).map(\.id), ["new", "old", "done-new"])
        XCTAssertTrue(ReviewDestination.candidates(repo: "/x", sessions: all).isEmpty)
    }

    // MARK: disco

    func testRascunhoVoltaDoDiscoEFicaPorRepositorio() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rev-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReviewStore(dir: dir)
        var c = comment(); c.sentAt = Date(timeIntervalSince1970: 5)
        store.save([c, comment("Outro")], repo: "/Users/x/a")
        store.save([comment("Do outro repo")], repo: "/Users/x/b")
        let back = store.load(repo: "/Users/x/a")
        XCTAssertEqual(back.map(\.text), ["Falta o id_ed25519.", "Outro"]); XCTAssertEqual(back.first?.sentAt, Date(timeIntervalSince1970: 5))
        XCTAssertEqual(store.load(repo: "/Users/x/b").count, 1)
        store.save([], repo: "/Users/x/a")
        XCTAssertTrue(store.load(repo: "/Users/x/a").isEmpty)
    }

    func testRevisaoLongaVaiParaArquivoMarkdown() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("rev-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ReviewStore(dir: dir)
        let u = try XCTUnwrap(store.writeSent([comment(), comment("Dois")], staleIDs: []))
        XCTAssertEqual(u.pathExtension, "md")
        let text = try String(contentsOf: u, encoding: .utf8)
        XCTAssertTrue(text.contains("2. Sources/Risk.swift, linha 21"))
    }
}

@MainActor
final class ReviewSessionTests: XCTestCase {
    private var dir: URL!
    override func setUp() { dir = FileManager.default.temporaryDirectory.appendingPathComponent("revs-\(UUID().uuidString)") }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private let claude = AgentSession(id: "s1", project: "filchr", cwd: "/r", status: .working, startedAt: .now, updatedAt: .now)
    private func make(route: MessageRoute? = .channel, canType: Bool = true, deliver: @escaping (String, AgentSession) async -> Result<Void, TerminalSender.Failure> = { _, _ in .success(()) },
                      sessions: [AgentSession]? = nil) -> ReviewSession {
        let r = ReviewSession(repo: "/r", store: ReviewStore(dir: dir), sessions: { sessions ?? [self.claude] })
        r.routeFor = { _ in route }; r.canTypeNow = { _ in canType }; r.deliver = deliver
        return r
    }
    private func addComment(_ r: ReviewSession, _ text: String = "Ajuste isto.", line: Int = 21) {
        r.startComposing(path: "A.swift", line: DiffLine(kind: .added, oldNumber: nil, newNumber: line, text: "let a = 1"))
        r.draftText = text; r.commit()
    }

    func testComentarSalvaEVoltaDoDisco() {
        let r = make(); addComment(r)
        XCTAssertEqual(r.pending.count, 1); XCTAssertNil(r.composing)
        XCTAssertEqual(make().comments.map(\.text), ["Ajuste isto."])      // outra instância lê o rascunho do disco
    }

    func testComentarioVazioNaoEntraEClicarDeNovoFechaOComposer() {
        let r = make()
        r.startComposing(path: "A.swift", line: DiffLine(kind: .removed, oldNumber: 7, newNumber: nil, text: "x"))
        XCTAssertEqual(r.composing?.side, .old); XCTAssertEqual(r.composing?.line, 7)
        r.draftText = "   "; r.commit()
        XCTAssertTrue(r.comments.isEmpty)
        r.startComposing(path: "A.swift", line: DiffLine(kind: .removed, oldNumber: 7, newNumber: nil, text: "x"))
        XCTAssertNil(r.composing)
    }

    func testEnvioPeloCanalVaiEmVariasLinhasEMarcaComoEnviado() async {
        var sent: [String] = []
        let r = make(route: .channel, deliver: { t, _ in sent.append(t); return .success(()) })
        addComment(r); await r.send()
        XCTAssertTrue(sent[0].contains("\n   Comentário: Ajuste isto."))
        XCTAssertTrue(r.pending.isEmpty); XCTAssertEqual(r.comments.count, 1); XCTAssertTrue(r.comments[0].isSent)
        XCTAssertEqual(r.status?.isError, false)
    }

    func testEnvioPeloTerminalDoFilchrVaiEmUmaLinha() async {
        var sent: [String] = []
        let r = make(route: .embedded, deliver: { t, _ in sent.append(t); return .success(()) })
        addComment(r); await r.send()
        XCTAssertFalse(sent[0].contains("\n")); XCTAssertTrue(sent[0].contains("[1] A.swift, linha 21"))
    }

    func testRevisaoLongaVaiPorArquivoELinhaCurtaAponta() async {
        var sent: [String] = []
        let r = make(route: .embedded, deliver: { t, _ in sent.append(t); return .success(()) })
        for i in 0..<20 { addComment(r, String(repeating: "texto longo ", count: 8), line: i + 1) }
        await r.send()
        XCTAssertLessThan(sent[0].count, 360); XCTAssertTrue(sent[0].contains("/sent/"))
        let path = String(sent[0].split(separator: " ").last ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testBloqueiosNaoEnviamENaoMarcam() async {
        var calls = 0
        for (route, canType, sessions, expect) in [(MessageRoute?.none, true, nil, "não recebe mensagens"), (.channel, false, nil, "pedido de permissão"), (.channel, true, [AgentSession](), "Nenhuma sessão")] as [(MessageRoute?, Bool, [AgentSession]?, String)] {
            dir = FileManager.default.temporaryDirectory.appendingPathComponent("revs-\(UUID().uuidString)")      // um rascunho limpo por caso
            let r = make(route: route, canType: canType, deliver: { _, _ in calls += 1; return .success(()) }, sessions: sessions)
            addComment(r); await r.send()
            XCTAssertEqual(r.pending.count, 1); XCTAssertEqual(r.status?.isError, true); XCTAssertTrue(r.status?.text.contains(expect) == true, expect)
        }
        XCTAssertEqual(calls, 0)
    }

    func testFalhaNoEnvioMantemOsComentarios() async {
        let r = make(deliver: { _, _ in .failure(.unconfirmed) })
        addComment(r); await r.send()
        XCTAssertEqual(r.pending.count, 1); XCTAssertTrue(r.status?.text.contains("não confirmou") == true)
    }

    func testReconciliarAcompanhaOTrechoEMarcaDesatualizado() {
        let r = make(); addComment(r, line: 21)
        var f = FileDiff(path: "A.swift"); f.hunks = [DiffHunk(header: "@@", lines: [DiffLine(kind: .added, oldNumber: nil, newNumber: 30, text: "let a = 1")])]
        r.reconcile(f)
        XCTAssertEqual(r.comments[0].line, 30); XCTAssertTrue(r.staleIDs.isEmpty)
        f.hunks = [DiffHunk(header: "@@", lines: [DiffLine(kind: .added, oldNumber: nil, newNumber: 30, text: "outra coisa")])]
        r.reconcile(f)
        XCTAssertEqual(r.staleIDs, [r.comments[0].id])
        XCTAssertTrue(r.messageText().contains("a linha mudou depois do comentário"))
    }

    func testDescartarRemoveSoOsNaoEnviados() async {
        let r = make(); addComment(r, "um"); await r.send(); addComment(r, "dois", line: 5)
        r.discardPending()
        XCTAssertEqual(r.comments.map(\.text), ["um"])
    }
}
