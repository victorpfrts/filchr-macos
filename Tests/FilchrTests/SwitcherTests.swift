import XCTest
@testable import Filchr

@MainActor
final class SwitcherTests: XCTestCase {
    private let objs = (0..<4).map { _ in NSObject() }
    private func term(_ i: Int, _ name: String, dir: String = "/tmp", state: ClaudeTerminalState? = nil, exit: Int32? = nil) -> SwitcherTerminal {
        SwitcherTerminal(id: ObjectIdentifier(objs[i]), name: name, directory: dir, kind: state == nil ? .shell : .claude, state: state, exitCode: exit)
    }
    private func titles(_ items: [SwitcherItem]) -> [String] { items.map(\.title) }

    func testGroupsAreOrderedWaitingOpenExternalFolders() {
        let agent = AgentSession(id: "a", project: "filchr-site", status: .working, startedAt: .now, updatedAt: .now)
        let items = SwitcherItems.build(
            terminals: [term(0, "Acme", dir: "/j"), term(1, "Dev · Claude", dir: "/d", state: .waiting), term(2, "Hoodie+ · Claude", dir: "/h", state: .working(.thinking))],
            externalAgents: [agent], folders: [Project(path: "/x/Arquitetura")], query: "")
        XCTAssertEqual(titles(items), ["Dev · Claude", "Acme", "Hoodie+ · Claude", "filchr-site", "Arquitetura"])
        XCTAssertEqual(items.map(\.group), [.waiting, .open, .open, .external, .folders])
    }

    func testFoldersWithALiveTerminalMissingFoldersAndGroupsAreHandled() {
        var group = Project(path: "/g"); group.isGroup = true
        group.children = [Project(path: "/g/a"), Project(path: "/g/b")]
        var gone = Project(path: "/gone"); gone.exists = false
        let items = SwitcherItems.build(terminals: [term(0, "a", dir: "/g/a")], externalAgents: [], folders: [group, gone, Project(path: "/solo")], query: "")
        XCTAssertEqual(items.filter { $0.group == .folders }.map(\.title), ["b", "solo"], "a pasta com terminal vivo e a que sumiu ficam de fora; o grupo entra pelas pastas de dentro")
    }

    func testAnExitedTerminalDoesNotHideItsFolderNorCountAsWaiting() {
        let items = SwitcherItems.build(terminals: [term(0, "Acme · Claude", dir: "/j", state: .waiting, exit: 1)], externalAgents: [], folders: [Project(path: "/j")], query: "")
        XCTAssertEqual(items.map(\.group), [.open, .folders])
        XCTAssertTrue(items[0].subtitle.contains("saiu"))
    }

    func testFilterIgnoresCaseAndAccentsAndPutsPrefixMatchesFirstInsideEachGroup() {
        let items = SwitcherItems.build(terminals: [term(0, "Meu Acme"), term(1, "Acme · Claude", state: .idle), term(2, "Outro")], externalAgents: [], folders: [Project(path: "/x/Acmeão")], query: "ACMÉ")
        XCTAssertEqual(titles(items), ["Acme · Claude", "Meu Acme", "Acmeão"], "quem começa com o texto vem antes; a pasta (outro grupo) vem depois")
        XCTAssertEqual(titles(SwitcherItems.build(terminals: [], externalAgents: [], folders: [Project(path: "/x/Acme")], query: "zzz")), [])
    }

    func testCommitGoesToTheTerminalOpensFoldersAndHonoursModifiers() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("sw-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        defer { s.endAll() }
        s.openTerminal(.shell, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.shell, in: NSHomeDirectory())
        let toA = SwitcherItem(target: .terminal(a.id), group: .open, title: "tmp", subtitle: "", state: nil, directory: "/tmp")
        XCTAssertTrue(s.commitSwitcher(toA, as: .go)); XCTAssertTrue(s.terminal === a)
        XCTAssertTrue(s.commitSwitcher(toA, as: .newShell)); XCTAssertEqual(s.terminalList.count, 3, "⇧↩ abre outro shell na pasta")
        XCTAssertTrue(s.commitSwitcher(toA, as: .newClaude)); XCTAssertEqual(s.terminal?.kind, .claude)
        let folder = SwitcherItem(target: .folder("/private/tmp"), group: .folders, title: "tmp", subtitle: "", state: nil, directory: "/private/tmp")
        XCTAssertTrue(s.commitSwitcher(folder, as: .go)); XCTAssertEqual(s.terminal?.directory, "/private/tmp"); XCTAssertEqual(s.terminal?.kind, .claude)
        let agent = SwitcherItem(target: .agent("zzz"), group: .external, title: "x", subtitle: "", state: nil, directory: nil)
        XCTAssertTrue(s.commitSwitcher(agent, as: .go)); XCTAssertEqual(s.fullscreenSelection, .agent("zzz"))
        let gone = SwitcherItem(target: .terminal(ObjectIdentifier(objs[3])), group: .open, title: "?", subtitle: "", state: nil, directory: nil)
        XCTAssertFalse(s.commitSwitcher(gone, as: .go), "o item sumiu entre a lista e o Enter")
    }

    func testFindIsModalAndFollowsTheVisibleTerminal() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("fd-\(UUID().uuidString)")))
        s.terminalFactory = { kind, dir in TerminalSession(kind: kind, directory: dir, command: "cat") }
        defer { s.endAll() }
        s.openFind(); XCTAssertFalse(s.findOpen, "sem terminal não há o que buscar")
        s.openTerminal(.shell, in: "/tmp"); let a = s.terminal!
        s.openTerminal(.shell, in: NSHomeDirectory())
        s.showTerminal(a); s.openFind(); XCTAssertTrue(s.findOpen)
        s.switcherOpen = false
        s.cycleTerminal(1); XCTAssertFalse(s.findOpen, "trocar de terminal fecha a busca do anterior")
        s.switcherOpen = true; s.openFind(); XCTAssertFalse(s.findOpen, "com o trocador aberto, ⌘F não abre")
    }

    func testGitBadgeShowsOnFoldersAndTerminalsWithChangesOnly() {
        let dirty = GitStatus(changes: [GitChange(code: "M", path: "a")], ahead: 1, behind: 0)
        let items = SwitcherItems.build(terminals: [term(0, "Acme", dir: "/j")], externalAgents: [],
                                        folders: [Project(path: "/x/Hoodie"), Project(path: "/x/Limpo")], query: "",
                                        git: ["/j": dirty, "/x/Hoodie": dirty, "/x/Limpo": GitStatus()])
        XCTAssertEqual(items.map(\.git?.changed), [1, 1, nil], "o terminal e a pasta com mudanças têm selo; a limpa não")
        XCTAssertEqual(items[1].git?.ahead, 1)
    }

    func testNoteSendFoldersAndSizeLimit() {
        var group = Project(path: "/g"); group.isGroup = true; group.children = [Project(path: "/g/a"), Project(path: "/g/gone")]
        group.children[1].exists = false
        var gone = Project(path: "/gone"); gone.exists = false
        XCTAssertEqual(NoteSend.folders(in: [group, gone, Project(path: "/solo")]).map(\.path), ["/g", "/g/a", "/solo"], "o grupo conta mesmo sem as pastas de dentro lidas")
        var unread = Project(path: "/u"); unread.isGroup = true
        XCTAssertEqual(NoteSend.folders(in: [unread]).map(\.path), ["/u"], "grupo ainda sem as pastas de dentro: o menu não fica vazio")
        XCTAssertTrue(NoteSend.fitsAsFirstMessage(String(repeating: "a", count: NoteSend.maxFirstMessage)))
        XCTAssertFalse(NoteSend.fitsAsFirstMessage(String(repeating: "a", count: NoteSend.maxFirstMessage + 1)))
    }

    func testOpeningClaudeWithANoteInTheFilchrTerminalAndTheConversationPreference() {
        let s = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("nc-\(UUID().uuidString)")))
        var seen: [(String, String)] = []
        s.claudePromptFactory = { dir, prompt in seen.append((dir, prompt)); return TerminalSession(kind: .claude, directory: dir, command: "cat") }
        defer { s.endAll() }
        s.openClaude(in: "/tmp", prompt: "Nota do Filchr:\n\noi")
        XCTAssertEqual(seen.first?.0, "/tmp"); XCTAssertEqual(seen.first?.1, "Nota do Filchr:\n\noi")
        XCTAssertEqual(s.terminalList.count, 1); XCTAssertEqual(s.terminal?.kind, .claude)
        s.openClaude(in: "/tmp", prompt: "outra"); XCTAssertEqual(s.terminalList.count, 2, "sempre abre um novo")
        // Opção A do item 4: com a preferência ligada, a sessão que roda no terminal do Filchr abre a conversa.
        var agent = AgentSession(id: "a", project: "p", status: .working, startedAt: .now, updatedAt: .now); agent.pid = 4242
        let t = s.terminalList.first!          // com isInside sempre verdadeiro, o roteador acha o primeiro terminal da lista
        XCTAssertEqual(s.routeForOpening(agent, isInside: { _, _ in true }).route, .terminal(t.id))
        s.preferConversation = true
        XCTAssertEqual(s.routeForOpening(agent, isInside: { _, _ in true }).route, .conversation)
        let card = FullscreenAgents.Card(selection: .agent("a"), session: agent, terminal: t)
        if case .conversation = FullscreenAgents.detail(for: .agent("a"), cards: [card], preferConversation: true) {} else { XCTFail("deveria abrir a conversa") }
        if case .terminal = FullscreenAgents.detail(for: .agent("a"), cards: [card]) {} else { XCTFail("padrão: o terminal") }
    }

    func testADeletedNoteIsNotRecreatedFromTheTextStillInTheEditor() {
        XCTAssertEqual(NotePersistence.action(currentID: "a", text: "oi", discarded: false), .update("a"))
        XCTAssertEqual(NotePersistence.action(currentID: nil, text: "oi", discarded: false), .create, "nota nova com texto")
        XCTAssertEqual(NotePersistence.action(currentID: nil, text: "  \n", discarded: false), .nothing, "nota nova só com espaços não nasce")
        XCTAssertEqual(NotePersistence.action(currentID: nil, text: "teste apagar", discarded: true), .nothing, "apagou: o texto que sobrou no campo não vira nota nova")
        XCTAssertEqual(NotePersistence.action(currentID: "a", text: "oi", discarded: true), .nothing)
    }
}
