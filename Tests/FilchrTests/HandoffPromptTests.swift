import XCTest
@testable import Filchr

@MainActor
final class HandoffPromptTests: XCTestCase {
    private final class Box { var signals: [Int32] = []; var alive = 0; var opened = false; var dismissed = false; var openOK = true; var claude = true }
    private let s = AgentSession(id: "abc", project: "p", cwd: "/proj", status: .done, termApp: "com.apple.Terminal", pid: 777, startedAt: .now, updatedAt: .now)
    private var saved = true

    override func setUp() { saved = Preferences.shared.settings.askBeforeHandoff; HandoffPromptState.shared.set(nil, for: "abc") }
    override func tearDown() { Preferences.shared.settings.askBeforeHandoff = saved; HandoffFlow.depsOverride = nil; HandoffPromptState.shared.set(nil, for: "abc") }

    private func install(_ b: Box) {
        HandoffFlow.depsOverride = .init(isOwnClaude: { _ in b.claude }, signal: { b.signals.append($1) },
                                         isAlive: { _ in if b.alive > 0 { b.alive -= 1; return true }; return false },
                                         open: { _, _ in b.opened = true; return b.openOK }, dismiss: { _ in b.dismissed = true }, sleep: { _ in })
    }
    private var prompt: HandoffPrompt? { HandoffPromptState.shared.prompt(for: "abc") }
    private func settle() async { for _ in 0..<50 { if prompt != .working { return }; try? await Task.sleep(for: .milliseconds(10)) } }

    // MARK: perguntar no card (sem janela modal)

    func testSessaoParadaPerguntaNoCardEOCancelarLimpa() {
        Preferences.shared.settings.askBeforeHandoff = true
        HandoffFlow.confirmMove(s)
        XCTAssertEqual(prompt, .confirmMove); XCTAssertTrue(prompt!.needsAnswer)
        HandoffFlow.cancel(s); XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc"))
    }

    func testConfirmarEncerraAbreELimpaAPergunta() async {
        Preferences.shared.settings.askBeforeHandoff = true
        let b = Box(); install(b)
        HandoffFlow.confirmMove(s); HandoffFlow.accept(s)
        XCTAssertEqual(prompt, .working)
        await settle()
        XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc")); XCTAssertEqual(b.signals, [SIGTERM]); XCTAssertTrue(b.opened); XCTAssertTrue(b.dismissed)
    }

    func testSemPerguntaMoveDireto() async {
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); install(b)
        HandoffFlow.confirmMove(s)
        XCTAssertEqual(prompt, .working, "não pergunta: já anda")
        await settle()
        XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc")); XCTAssertTrue(b.opened)
    }

    func testPadraoNaoPerguntaESoMostraOAndamento() async {
        XCTAssertFalse(LayoutSettings().askBeforeHandoff, "desligado por padrão")
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); install(b)
        HandoffFlow.perform(.continueNow, on: s)
        XCTAssertEqual(prompt, .working, "o card já mostra o andamento, sem pergunta")
        await settle()
        XCTAssertTrue(b.opened); XCTAssertEqual(b.signals, [SIGTERM])
    }

    func testDuploCliqueNaoExecutaDuasVezes() async {
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); b.alive = 5; install(b)
        HandoffFlow.confirmMove(s); HandoffFlow.confirmMove(s)          // o segundo clique chega com o primeiro ainda andando
        await settle()
        XCTAssertEqual(b.signals.count, 1, "só um SIGTERM")
    }

    // MARK: aviso de "movida"

    func testDepoisDeMoverMostraAConversaMovidaSemOcuparOCard() async {
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); install(b)
        HandoffFlow.confirmMove(s); await settle()
        guard case .moved(let text)? = prompt else { return XCTFail("\(String(describing: prompt))") }
        XCTAssertEqual(text, "Conversa movida do Terminal")
        XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc"), "não troca os ícones nem mostra a faixa de pergunta")
        XCTAssertFalse(prompt!.occupiesCard); XCTAssertFalse(prompt!.needsAnswer)
    }

    func testNaoSaiNoPrazoPerguntaSeForcaEForcarUsaSigkill() async {
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); b.alive = 1_000; install(b)
        HandoffFlow.confirmMove(s); await settle()
        XCTAssertEqual(prompt, .confirmForce); XCTAssertFalse(b.opened, "não abriu: o de fora ainda roda")
        b.alive = 0
        HandoffFlow.accept(s); await settle()
        XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc")); XCTAssertEqual(b.signals, [SIGTERM, SIGKILL]); XCTAssertTrue(b.opened)
    }

    func testNemForcandoSaiViraAvisoQueOOkDispensa() async {
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); b.alive = 100_000; install(b)
        HandoffFlow.confirmMove(s); await settle()
        HandoffFlow.accept(s); await settle()
        guard case .notice(let m)? = prompt else { return XCTFail("\(String(describing: prompt))") }
        XCTAssertTrue(m.contains("Nem forçando")); XCTAssertFalse(prompt!.needsAnswer)
        HandoffFlow.accept(s); XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc"), "o OK dispensa o aviso")
    }

    func testProcessoQueNaoEClaudeEFalhaAoAbrirViramAviso() async {
        Preferences.shared.settings.askBeforeHandoff = false
        let b = Box(); b.claude = false; install(b)
        HandoffFlow.confirmMove(s); await settle()
        guard case .notice(let m)? = prompt else { return XCTFail() }
        XCTAssertTrue(m.contains("não é mais um Claude")); XCTAssertTrue(b.signals.isEmpty)
        HandoffFlow.cancel(s)
        let b2 = Box(); b2.openOK = false; install(b2)
        HandoffFlow.confirmMove(s); await settle()
        guard case .notice(let m2)? = prompt else { return XCTFail() }
        XCTAssertTrue(m2.contains("não consegui abrir")); XCTAssertFalse(b2.dismissed, "o card de fora não some se não abriu")
    }

    func testInterromperPerguntaAntesEDepoisAnda() async {
        let b = Box(); install(b)
        HandoffFlow.confirmInterrupt(s)
        XCTAssertEqual(prompt, .confirmInterrupt)
        HandoffFlow.accept(s); await settle()
        XCTAssertNil(HandoffPromptState.shared.activePrompt(for: "abc")); XCTAssertTrue(b.opened)
    }

    // MARK: textos

    func testTextosDaPergunta() {
        XCTAssertEqual(HandoffPromptText.text(.confirmMove, termApp: "com.apple.Terminal", cwd: "/a/acme-api"), "Encerrar o Claude do Terminal e continuar aqui, em acme-api?")
        XCTAssertEqual(HandoffPromptText.text(.confirmMove, termApp: "", cwd: ""), "Encerrar o Claude de fora e continuar aqui?")
        XCTAssertEqual(HandoffPromptText.text(.notice("x"), termApp: "", cwd: ""), "x")
        XCTAssertTrue(HandoffPromptText.text(.working, termApp: "", cwd: "").hasSuffix("…"))
        XCTAssertEqual(HandoffPromptText.confirmLabel(.confirmForce), "Confirmar: forçar o encerramento")
        XCTAssertEqual(HandoffPromptText.text(.moved(""), termApp: "com.stablyai.orca", cwd: ""), "Conversa movida do Orca")
        XCTAssertEqual(HandoffPromptText.text(.moved(""), termApp: "", cwd: ""), "Conversa movida de fora")
    }
}

/// A regra do app: nenhuma janela modal enquanto ele roda (trava a pílula, a música e os avisos). O aviso de sair é a única exceção e fica só em QuitFlow.
final class NoModalDialogsTests: XCTestCase {
    func testNenhumaFuncaoDeJanelaModalForaDoAvisoDeSair() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources")
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        XCTAssertFalse(files.isEmpty)
        for f in files where f.lastPathComponent != "QuitFlow.swift" {
            let text = try String(contentsOf: f, encoding: .utf8)
            XCTAssertFalse(text.contains("QuitFlow.run("), "\(f.lastPathComponent): QuitFlow.run abre uma janela modal e trava a pílula; pergunte dentro do card (HandoffPrompt)")
            XCTAssertFalse(text.contains("NSAlert()") && text.contains("beginSheetModal") == false && text.contains("runModal"), "\(f.lastPathComponent): NSAlert modal")
        }
    }
}
