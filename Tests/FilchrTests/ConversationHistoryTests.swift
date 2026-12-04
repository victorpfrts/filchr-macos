import XCTest
@testable import Filchr

final class ConversationHistoryTests: XCTestCase {
    private func jsonl(_ records: [[String: Any]]) -> Data {
        records.map { String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }.joined(separator: "\n").data(using: .utf8)!
    }
    private let hook: [String: Any] = ["type": "attachment", "attachment": ["type": "hook_success", "content": ""], "cwd": "/Users/x/Dev/Filchr"]
    private func user(_ text: String) -> [String: Any] { ["type": "user", "uuid": UUID().uuidString, "message": ["role": "user", "content": text], "cwd": "/Users/x/Dev/Filchr"] }

    func testTitleIsTheFirstRealUserMessageAndCwdComesFromTheRecords() {
        let data = jsonl([hook, ["type": "queue-operation", "operation": "dequeue"], user("<local-command-caveat>x</local-command-caveat>"), user("Corrige o cálculo do frete\ncom calma"), user("outra")])
        let s = ConversationIndex.summarize(head: data, id: "abc", path: "/p/abc.jsonl", modified: Date(timeIntervalSince1970: 5), bytes: 10)
        XCTAssertEqual(s?.title, "Corrige o cálculo do frete com calma")
        XCTAssertEqual(s?.cwd, "/Users/x/Dev/Filchr"); XCTAssertEqual(s?.project, "Filchr"); XCTAssertEqual(s?.id, "abc")
    }

    func testConversationOpenedByASlashCommandIsTitledByTheCommand() {
        let command = user("<command-message>candidatar</command-message>\n<command-name>/candidatar</command-name>\n<command-args>vaga Full Stack</command-args>")
        let skillBody: [String: Any] = ["type": "user", "isMeta": true, "message": ["role": "user", "content": [["type": "text", "text": "Base directory"]]]]
        let s = ConversationIndex.summarize(head: jsonl([hook, command, skillBody]), id: "a", path: "p", modified: .now, bytes: 1)
        XCTAssertEqual(s?.title, "/candidatar vaga Full Stack")
        let bare = user("<command-name>/clear</command-name><command-args></command-args>")
        XCTAssertEqual(ConversationIndex.summarize(head: jsonl([bare]), id: "b", path: "p", modified: .now, bytes: 1)?.title, "/clear")
    }

    func testToolResultsAndEmptyConversationsHaveNoTitle() {
        let result: [String: Any] = ["type": "user", "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": "t", "content": "ok"]]]]
        XCTAssertNil(ConversationIndex.summarize(head: jsonl([hook, result]), id: "a", path: "p", modified: .now, bytes: 1))
    }

    func testTruncatedReadDropsTheCutLastLine() {
        var data = jsonl([user("primeira")]); data.append(Data("\n{\"type\":\"user\",\"mess".utf8))
        XCTAssertEqual(ConversationIndex.summarize(head: data, id: "a", path: "p", modified: .now, bytes: 999, truncated: true)?.title, "primeira")
    }

    func testLongTitlesAreClipped() {
        XCTAssertEqual(ConversationIndex.oneLine(String(repeating: "a", count: 300)).count, ConversationIndex.titleLimit + 1)
    }

    func testScanReadsFoldersSortsNewestFirstAndUsesTheCache() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hist-\(UUID().uuidString)")
        let dir = root.appendingPathComponent("-Users-x-Dev-Filchr"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try jsonl([user("antiga")]).write(to: dir.appendingPathComponent("old.jsonl"))
        try jsonl([user("nova")]).write(to: dir.appendingPathComponent("new.jsonl"))
        try Data().write(to: dir.appendingPathComponent("empty.jsonl"))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -3600)], ofItemAtPath: dir.appendingPathComponent("old.jsonl").path)
        var cache: [String: ConversationSummary?] = [:]
        let first = ConversationIndex.scan(root: root, cache: &cache)
        XCTAssertEqual(first.map(\.title), ["nova", "antiga"])
        XCTAssertEqual(cache.count, 3, "o vazio também fica em cache (como nil)")
        try FileManager.default.removeItem(at: dir.appendingPathComponent("old.jsonl"))
        XCTAssertEqual(ConversationIndex.scan(root: root, cache: &cache).map(\.title), ["nova"])
        XCTAssertEqual(cache.count, 2, "o arquivo que sumiu sai do cache")
    }

    @MainActor func testRecentExcludesLiveSessions() {
        let store = HistoryStore(root: URL(fileURLWithPath: "/nonexistent"))
        XCTAssertTrue(store.recent(excluding: ["x"]).isEmpty)
    }
}

final class ConversationHistoryRealDataTests: XCTestCase {
    /// Só com FILCHR_REAL_HISTORY=1: varre o ~/.claude/projects de verdade e imprime contagens (nunca os títulos).
    func testScanRealHome() throws {
        guard ProcessInfo.processInfo.environment["FILCHR_REAL_HISTORY"] == "1" else { throw XCTSkip("FILCHR_REAL_HISTORY não definido") }
        var cache: [String: ConversationSummary?] = [:]
        let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
        let t0 = Date(); let list = ConversationIndex.scan(root: root, cache: &cache); let cold = Date().timeIntervalSince(t0)
        let t1 = Date(); _ = ConversationIndex.scan(root: root, cache: &cache); let warm = Date().timeIntervalSince(t1)
        let projects = Set(list.map(\.project)).count
        print("HISTORICO conversas=\(list.count) projetos=\(projects) arquivos=\(cache.count) frio=\(String(format: "%.2f", cold))s quente=\(String(format: "%.3f", warm))s semCwd=\(list.filter { $0.cwd.isEmpty }.count)")
        XCTAssertFalse(list.isEmpty)
    }
}

@MainActor
final class HistoryLayoutTests: XCTestCase {
    func testCollapsedBlockIsJustTheHeaderAndExpandedCapsAtSevenRows() {
        XCTAssertEqual(PanelHeights.history(count: 0, expanded: true), 0)
        let closed = PanelHeights.history(count: 155, expanded: false)
        XCTAssertEqual(closed, 8 + NotchLayout.historyHeader + NotchLayout.historyBottom, "recolhido: só o título, qualquer que seja o número de conversas")
        XCTAssertEqual(closed, PanelHeights.history(count: 1, expanded: false))
        let open = PanelHeights.history(count: 50, expanded: true)
        XCTAssertGreaterThan(open, closed)
        XCTAssertEqual(open, PanelHeights.history(count: 7, expanded: true), "acima de 7 linhas a lista rola, a altura não cresce mais")
    }

    func testListSizeIncludesTheHistoryBlock() {
        let notch = NotchMetrics(width: 190, height: 32)
        var e = ListExtras(); let base = NotchLayout().size(.expanded, notch: notch, sessions: [], extras: e).height
        e.history = PanelHeights.history(count: 5, expanded: false)
        XCTAssertEqual(NotchLayout().size(.expanded, notch: notch, sessions: [], extras: e).height, base + e.history)
        XCTAssertLessThanOrEqual(NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras(history: PanelHeights.history(count: 50, expanded: true))).height, NotchLayout.windowSize(notch: notch).height)
    }

    func testResumeNeedsTheFolderAndOpensAClaudeTerminal() {
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        var asked: [String] = []
        shell.claudeResumeFactory = { c in asked.append(c.id); return TerminalSession(kind: .claude, directory: c.cwd, command: "true") }
        let gone = ConversationSummary(id: "a", path: "p", cwd: "/nao/existe", title: "t", updatedAt: .now, bytes: 1)
        XCTAssertFalse(shell.resume(gone)); XCTAssertTrue(asked.isEmpty)
        let ok = ConversationSummary(id: "b", path: "p", cwd: "/tmp", title: "t", updatedAt: .now, bytes: 1)
        XCTAssertTrue(shell.resume(ok)); XCTAssertEqual(asked, ["b"]); XCTAssertEqual(shell.terminalList.last?.kind, .claude)
    }

    func testOpeningHistoryShowsAConversationWithoutCreatingASession() {
        let store = SessionStore(provider: FakeProvider())
        let c = ConversationSummary(id: "z", path: "/tmp/z.jsonl", cwd: "/tmp", title: "t", updatedAt: .now, bytes: 1)
        store.hasTabModules = true
        store.openHistory(c)
        XCTAssertEqual(store.mode, .conversation); XCTAssertTrue(store.sessions.isEmpty)
        store.back(); XCTAssertNotEqual(store.mode, .conversation)
    }
}

@MainActor
final class HistoryNavigationTests: XCTestCase {
    private func c(_ id: String, _ title: String, cwd: String = "/Users/x/Filchr") -> ConversationSummary { ConversationSummary(id: id, path: "/p/\(id).jsonl", cwd: cwd, title: title, updatedAt: .now, bytes: 1) }

    func testSwitcherShowsOldConversationsOnlyWhenTypingAndMatchesTitleOrProject() {
        let h = [c("1", "Corrigir o frete da API", cwd: "/Users/x/acme-app"), c("2", "Estilizar popup")]
        XCTAssertTrue(SwitcherItems.build(terminals: [], externalAgents: [], folders: [], query: "", history: h).isEmpty, "sem busca, nada de centenas de conversas")
        XCTAssertEqual(SwitcherItems.build(terminals: [], externalAgents: [], folders: [], query: "frete", history: h).map(\.target), [.history("1")])
        XCTAssertEqual(SwitcherItems.build(terminals: [], externalAgents: [], folders: [], query: "app", history: h).map(\.target), [.history("1")], "acha pelo projeto")
        XCTAssertEqual(SwitcherItems.build(terminals: [], externalAgents: [], folders: [], query: "a", history: h, historyLimit: 1).count, 1)
    }

    func testFullscreenSelectionResolvesToTheHistoryDetail() {
        let h = [c("1", "x")]
        XCTAssertEqual(FullscreenAgents.resolve(.history("1"), cards: [], currentTerminal: nil), .history("1"))
        if case .history(let found) = FullscreenAgents.detail(for: .history("1"), cards: [], history: h) { XCTAssertEqual(found.id, "1") } else { XCTFail() }
        if case .none = FullscreenAgents.detail(for: .history("9"), cards: [], history: h) {} else { XCTFail("conversa que sumiu: sem detalhe") }
    }

    func testSwitcherCommitInFullscreenSelectsTheConversation() {
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        let item = SwitcherItem(target: .history("1"), group: .history, title: "x", subtitle: "", state: nil, directory: nil)
        XCTAssertTrue(shell.commitSwitcher(item, as: .go)); XCTAssertEqual(shell.fullscreenSelection, .history("1"))
    }
}

@MainActor
final class HistoryDrawerTests: XCTestCase {
    private func c(_ id: String, _ title: String, ago: TimeInterval, project: String = "Filchr", now: Date) -> ConversationSummary {
        ConversationSummary(id: id, path: "/p/\(id)", cwd: "/Users/x/\(project)", title: title, updatedAt: now.addingTimeInterval(-ago), bytes: 1)
    }

    func testGroupsByDayAndFiltersByTitleOrProject() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_790_000_000 + 12 * 3600 - (1_790_000_000.truncatingRemainder(dividingBy: 86_400)))      // meio-dia UTC
        let items = [c("a", "Frete da API", ago: 3600, now: now), c("b", "Login", ago: 86_400, project: "Acme", now: now), c("c", "Índices", ago: 3 * 86_400, now: now), c("d", "Onboarding", ago: 30 * 86_400, now: now)]
        let g = HistoryGroups.group(items, query: "", now: now, calendar: cal)
        XCTAssertEqual(g.map(\.title), ["Hoje", "Ontem", "Esta semana", "Mais antigas"])
        XCTAssertEqual(HistoryGroups.group(items, query: "acme", now: now, calendar: cal).flatMap(\.items).map(\.id), ["b"], "acha pelo projeto, sem diferenciar maiúsculas")
        XCTAssertEqual(HistoryGroups.group(items, query: "INDICES", now: now, calendar: cal).flatMap(\.items).map(\.id), ["c"], "sem diferenciar acentos")
        XCTAssertTrue(HistoryGroups.group(items, query: "zzz", now: now, calendar: cal).isEmpty)
    }

    func testCommandHTogglesOnlyInFullscreenAndTheDrawerIsModal() {
        func act(_ code: UInt16, _ mods: NSEvent.ModifierFlags, _ ch: String?, open: Bool = false, full: Bool = true) -> FullscreenAction {
            FullscreenKeys.action(keyCode: code, mods: mods, chars: ch, terminalFocused: true, fullscreen: full, historyOpen: open)
        }
        XCTAssertEqual(act(4, .command, "h"), .toggleHistory)
        XCTAssertEqual(act(4, .command, "h", full: false), .none, "fora da tela cheia o ⌘H não é do app")
        XCTAssertEqual(act(53, [], nil, open: true), .closeHistory)
        XCTAssertEqual(act(4, .command, "h", open: true), .closeHistory)
        XCTAssertEqual(act(0, [], "a", open: true), .none, "aberta, o teclado é do campo de busca")
        XCTAssertEqual(act(40, .command, "k", open: true), .none, "e os outros atalhos ficam parados")
    }

    func testDrawerClosesOnChoiceAndWhenLeavingFullscreen() {
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        shell.setFullscreen(true); shell.toggleHistoryDrawer(); XCTAssertTrue(shell.historyDrawerOpen)
        shell.openHistoryInFullscreen("x")
        XCTAssertFalse(shell.historyDrawerOpen); XCTAssertEqual(shell.fullscreenSelection, .history("x"))
        shell.toggleHistoryDrawer(); shell.setFullscreen(false); XCTAssertFalse(shell.historyDrawerOpen)
    }
}

@MainActor
final class UsageFootnoteTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testDurationsAreShortAndNeverZero() {
        XCTAssertEqual(UsageFootnoteModel.duration(20), "1m")
        XCTAssertEqual(UsageFootnoteModel.duration(27 * 60), "27m")
        XCTAssertEqual(UsageFootnoteModel.duration(60 * 60), "1h")
        XCTAssertEqual(UsageFootnoteModel.duration(98 * 60), "1h 38m")
        XCTAssertEqual(UsageFootnoteModel.duration(2 * 86_400 + 3 * 3_600 + 600), "2d 3h")
        XCTAssertEqual(UsageFootnoteModel.duration(4 * 86_400), "4d")
    }

    func testWindowsShowPercentResetAndOnlyTurnHotFromNinetyPercent() {
        let u = UsageInfo(fiveHour: 0.64, fiveHourResetsAt: now.addingTimeInterval(98 * 60), sevenDay: 0.9, sevenDayResetsAt: now.addingTimeInterval(2 * 86_400), receivedAt: now.addingTimeInterval(-60))
        guard case .windows(let w) = UsageFootnoteModel.model(u, now: now) else { return XCTFail() }
        XCTAssertEqual(w, [.init(label: "5h", percent: 64, resets: "1h 38m", hot: false), .init(label: "7d", percent: 90, resets: "2d", hot: true)])
        let calm = UsageInfo(fiveHour: 0.89, fiveHourResetsAt: now.addingTimeInterval(600), receivedAt: now)
        guard case .windows(let c) = UsageFootnoteModel.model(calm, now: now) else { return XCTFail() }
        XCTAssertEqual(c.count, 1, "sem dado da semana, só a janela de 5 h"); XCTAssertFalse(c[0].hot, "89% ainda é cinza")
    }

    func testStaleDataSaysSoInsteadOfShowingAnOldNumber() {
        let old = UsageInfo(fiveHour: 0.64, fiveHourResetsAt: now.addingTimeInterval(3_600), receivedAt: now.addingTimeInterval(-5 * 86_400))
        if case .stale(let why) = UsageFootnoteModel.model(old, now: now) { XCTAssertTrue(why.contains("5d")) } else { XCTFail() }
        let expired = UsageInfo(fiveHour: 0.64, fiveHourResetsAt: now.addingTimeInterval(-60), receivedAt: now.addingTimeInterval(-3_600))
        guard case .windows(let w) = UsageFootnoteModel.model(expired, now: now) else { return XCTFail() }
        XCTAssertEqual(w[0].percent, 0, "janela já reiniciada: zero")
    }

    func testEventParsingKeepsTheReceiptTime() {
        let e = FileEventProvider.parse(["type": "usage", "five": 0.5, "at": 1_800_000_000.0])
        if case .usage(let u)? = e { XCTAssertEqual(u.receivedAt, now) } else { XCTFail() }
    }

    func testExpandedListGainsOneLineWhenUsageIsShown() {
        let notch = NotchMetrics(width: 190, height: 32)
        let base = NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras()).height
        XCTAssertEqual(NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras(usage: true)).height, base + NotchLayout.usageFooter - NotchLayout.usageLift, "a linha da lista sobe sobre a folga de baixo")
        XCTAssertEqual(NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras(usage: true, terminal: true)).height,
                       NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras(terminal: true)).height + NotchLayout.usageFooter, "o terminal da pílula também leva a linha")
        XCTAssertEqual(NotchLayout().size(.conversation, notch: notch, sessions: [], extras: ListExtras(usage: true)).height,
                       NotchLayout().size(.conversation, notch: notch, sessions: [], extras: ListExtras()).height + NotchLayout.usageFooter, "a conversa também")
        XCTAssertLessThanOrEqual(NotchLayout().size(.expanded, notch: notch, sessions: [], extras: ListExtras(history: PanelHeights.history(count: 50, expanded: true), usage: true)).height, NotchLayout.windowSize(notch: notch).height)
    }
}

@MainActor
final class UsageLimitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func usage(five: Double, fiveIn: TimeInterval = 3_600, seven: Double? = nil, sevenIn: TimeInterval = 86_400, age: TimeInterval = 60) -> UsageInfo {
        UsageInfo(fiveHour: five, fiveHourResetsAt: now.addingTimeInterval(fiveIn), sevenDay: seven, sevenDayResetsAt: seven == nil ? nil : now.addingTimeInterval(sevenIn), receivedAt: now.addingTimeInterval(-age))
    }

    func testNothingBelowEightyFivePercent() {
        XCTAssertNil(UsageLimit.evaluate(usage(five: 0.84), now: now))
        XCTAssertNil(UsageLimit.evaluate(nil, now: now))
    }

    func testStagesStartAtEightyFiveAndNinetyFive() {
        let w = UsageLimit.evaluate(usage(five: 0.85), now: now)!, c = UsageLimit.evaluate(usage(five: 0.96), now: now)!
        XCTAssertEqual(w.stage, .warning); XCTAssertEqual(w.progress, 0.85, accuracy: 0.001)
        XCTAssertEqual(c.stage, .critical); XCTAssertEqual(c.window, .fiveHour)
    }

    func testExhaustedDrainsWithTheTimeLeftAndUsesTheRightText() {
        let l = UsageLimit.evaluate(usage(five: 1.0, fiveIn: 80 * 60), now: now)!
        XCTAssertEqual(l.stage, .exhausted); XCTAssertEqual(l.remaining!, 4_800, accuracy: 0.1)
        XCTAssertEqual(l.progress, 4_800 / (5 * 3_600), accuracy: 0.001, "a linha esvazia: o que falta sobre as 5 h")
        XCTAssertEqual(l.resetText(now: now), "1h 20m")
        let week = UsageLimit.evaluate(usage(five: 0.3, seven: 1.0, sevenIn: 2 * 86_400), now: now)!
        XCTAssertEqual(week.window, .week); XCTAssertEqual(week.stage, .exhausted)
        XCTAssertNotNil(week.resetText(now: now)); XCTAssertFalse(week.resetText(now: now)!.contains("d "), "semana: dia e hora, não duração")
    }

    func testWorstWindowWins() {
        XCTAssertEqual(UsageLimit.evaluate(usage(five: 0.9, seven: 0.97), now: now)?.window, .week, "aviso: o mais alto")
        XCTAssertEqual(UsageLimit.evaluate(usage(five: 1.0, fiveIn: 600, seven: 1.0, sevenIn: 3 * 86_400), now: now)?.window, .week, "dois esgotados: o que volta por último")
        XCTAssertEqual(UsageLimit.evaluate(usage(five: 1.0, fiveIn: 600, seven: 0.9), now: now)?.stage, .exhausted, "esgotado vale mais que aviso")
    }

    func testStaleDataAndExpiredWindowsShowNothing() {
        XCTAssertNil(UsageLimit.evaluate(usage(five: 1.0, age: 13 * 3_600), now: now), "dado velho: o limite pode já ter voltado")
        XCTAssertNil(UsageLimit.evaluate(usage(five: 1.0, fiveIn: -60), now: now), "janela que já reiniciou")
    }

    func testRateLimitErrorsDoNotShowTheRedXWhenTheLimitIsExhausted() {
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "1", project: "Hoodie", cwd: "/tmp", status: .error, message: "rate_limit", startedAt: .now, updatedAt: .now)))
        XCTAssertTrue(AgentsAlertSource(store: store).alerts.contains { $0.type == .error }, "sem dado de uso, o erro aparece como sempre")
        store.apply(.usage(UsageInfo(fiveHour: 1.0, fiveHourResetsAt: .now.addingTimeInterval(3_600), receivedAt: .now)))
        XCTAssertEqual(store.limit?.stage, .exhausted)
        XCTAssertFalse(AgentsAlertSource(store: store).alerts.contains { $0.type == .error }, "com o limite esgotado, a linha da pílula explica; o ✕ some")
    }
}
