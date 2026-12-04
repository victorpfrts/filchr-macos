import XCTest
@testable import Filchr

final class TerminalMenuModelTests: XCTestCase {
    private func items(_ plan: HandoffPlan, filchr: Bool = false, ptyd: Bool = false, waiting: Bool = false, app: String = "com.apple.Terminal") -> [TerminalMenuItem]? {
        TerminalMenuModel.items(plan: plan, inFilchrTerminal: filchr, inPtyd: ptyd, waiting: waiting, termApp: app)
    }

    func testSessaoParadaOfereceAbrirEContinuar() {
        let i = items(.ready)!
        XCTAssertEqual(i.map(\.action), [.openTerminal, .continueNow])
        XCTAssertEqual(i.map(\.title), ["Abrir no Terminal", "Continuar no Filchr (fecha o Claude no Terminal)"], "a consequência vem dita no próprio item")
        XCTAssertEqual(i[1].role, .primary); XCTAssertTrue(i.allSatisfy(\.enabled))
    }

    func testConsequenciaSemSaberOTerminalDiz_DeLa() {
        XCTAssertEqual(items(.ready, app: "")![1].title, "Continuar no Filchr (fecha o Claude de lá)")
        XCTAssertEqual(items(.ready, app: "com.googlecode.iterm2")![1].title, "Continuar no Filchr (fecha o Claude no iTerm)")
    }

    func testTrabalhandoOfereceEsperarEInterromperSeparadoEEmVermelho() {
        let i = items(.waitForTurn)!
        XCTAssertEqual(i.map(\.action), [.openTerminal, .continueWhenDone, .interrupt])
        XCTAssertEqual(i[1].title, "Continuar no Filchr quando terminar"); XCTAssertEqual(i[1].role, .primary)
        XCTAssertEqual(i[2].role, .danger); XCTAssertTrue(i[2].separatorBefore); XCTAssertFalse(i[1].separatorBefore)
    }

    func testJaEsperandoOfereceCancelarNoLugarDeEsperar() {
        let i = items(.waitForTurn, waiting: true)!
        XCTAssertEqual(i.map(\.action), [.openTerminal, .cancelWait, .interrupt])
        XCTAssertTrue(i[1].title.hasPrefix("Cancelar"))
    }

    func testPedindoPermissaoDeixaOItemDesabilitadoComOMotivo() {
        let i = items(.blockedByApproval)!
        XCTAssertEqual(i.map(\.action), [.openTerminal, .continueNow])
        XCTAssertFalse(i[1].enabled); XCTAssertTrue(i[1].title.contains("responda ao pedido primeiro")); XCTAssertTrue(i[0].enabled)
    }

    func testConversaDoPtydOfereceAssumirSemConfirmacaoNoTitulo() {
        let i = items(.unavailable("ptyd"), ptyd: true)!
        XCTAssertEqual(i.map(\.action), [.openTerminal, .take]); XCTAssertEqual(i[1].title, "Assumir no Filchr")
    }

    func testSemMenuQuandoJaEstaNoFilchrOuNaoDaParaMover() {
        XCTAssertNil(items(.ready, filchr: true), "o ícone segue abrindo o terminal")
        XCTAssertNil(items(.unavailable("sem pid")))
    }

    func testNomeDoTerminalDeOrigem() {
        XCTAssertEqual(TerminalMenuModel.openTitle("com.googlecode.iterm2"), "Abrir no iTerm")
        XCTAssertEqual(TerminalMenuModel.openTitle("com.stablyai.orca"), "Abrir no Orca")
        XCTAssertEqual(TerminalMenuModel.openTitle("com.desconhecido.app"), "Abrir no terminal de origem")
        XCTAssertEqual(TerminalMenuModel.openTitle(""), "Abrir no terminal de origem")
    }
}

final class HandoffBannerModelTests: XCTestCase {
    private func banner(_ plan: HandoffPlan, filchr: Bool = false, ptyd: Bool = false, waiting: Bool = false, app: String = "com.apple.Terminal") -> TerminalMenuModel.Banner? {
        TerminalMenuModel.banner(plan: plan, inFilchrTerminal: filchr, inPtyd: ptyd, waiting: waiting, termApp: app)
    }

    func testParadaTemOBotaoPrincipalComOTextoDecidido() {
        let b = banner(.ready)!
        XCTAssertEqual(b.button, "Continuar no Filchr"); XCTAssertEqual(b.action, .continueNow); XCTAssertTrue(b.enabled)
        XCTAssertEqual(b.text, "Esta conversa roda no Terminal, fora do Filchr.")
        XCTAssertEqual(banner(.ready, app: "")!.text, "Esta conversa roda fora do Filchr.", "sem saber o terminal, só diz que roda fora (sem repetir)")
    }

    func testTrabalhandoEsperaEDepoisCancela() {
        XCTAssertEqual(banner(.waitForTurn)!.button, "Continuar quando terminar")
        let w = banner(.waitForTurn, waiting: true)!
        XCTAssertEqual(w.action, .cancelWait); XCTAssertEqual(w.button, "Cancelar"); XCTAssertTrue(w.text.contains("quando o turno terminar"))
    }

    func testPermissaoDesabilitaOBotaoEDizPorque() {
        let b = banner(.blockedByApproval)!
        XCTAssertFalse(b.enabled); XCTAssertTrue(b.text.contains("Responda ao pedido de permissão"))
    }

    func testPtydAssumeEJaNoFilchrNaoTemFaixa() {
        XCTAssertEqual(banner(.unavailable("x"), ptyd: true)!.action, .take)
        XCTAssertNil(banner(.ready, filchr: true)); XCTAssertNil(banner(.unavailable("x")))
    }

    @MainActor func testDispensarEsconde() {
        let s = HandoffBannerState()
        XCTAssertFalse(s.isDismissed("a")); s.dismiss("a")
        XCTAssertTrue(s.isDismissed("a")); XCTAssertFalse(s.isDismissed("b"))
    }

    func testPreferenciaDePerguntarVemDesligadaEVoltaDoArquivo() throws {
        XCTAssertFalse(LayoutSettings().askBeforeHandoff, "o padrão é não perguntar")
        var s = LayoutSettings(); s.askBeforeHandoff = true
        XCTAssertTrue(try JSONDecoder().decode(LayoutSettings.self, from: JSONEncoder().encode(s)).askBeforeHandoff)
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: Data("{}".utf8)).askBeforeHandoff)
        XCTAssertFalse(try JSONDecoder().decode(LayoutSettings.self, from: Data(#"{"confirmHandoff": true}"#.utf8)).askBeforeHandoff, "a chave antiga (que vinha ligada) não vale mais")
    }
}
