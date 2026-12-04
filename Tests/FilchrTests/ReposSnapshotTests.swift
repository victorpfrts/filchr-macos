import XCTest
import SwiftUI
@testable import Filchr

/// PNGs das telas do módulo Repos (só com SNAPSHOT_DIR). Os dados são sintéticos e as datas partem de `Date.now`, para os tempos relativos saírem iguais.
@MainActor
final class ReposSnapshotTests: XCTestCase {
    private func data() -> CISnapshot {
        let now = Date()
        func pr(_ n: Int, _ title: String, mine: Bool, votes: ReviewVotes = ReviewVotes(), comments: Int = 0, conflict: Bool = false) -> PullRequestSummary {
            var p = PullRequestSummary(provider: .azure, id: "azure:o/Acme/\(n)", number: n, title: title, repo: "backend", project: "Acme", sourceBranch: "feature/\(n)", targetBranch: "main",
                                       author: mine ? "Você" : "Ana", isDraft: false, createdAt: now.addingTimeInterval(-86_400 * 2), url: URL(string: "https://x/pr/\(n)"))
            p.votes = votes; p.openComments = comments; p.hasMergeConflicts = conflict; p.authorIsMe = mine
            return p
        }
        func run(_ n: Int, _ state: PipelineState, _ branch: String, _ pr: Int?) -> PipelineRunSummary {
            PipelineRunSummary(provider: .azure, id: "r\(n)", number: "2026.\(n)", definition: "ci-backend", repo: "backend", project: "Acme", branch: branch, pullRequestNumber: pr, state: state,
                               queuedAt: now.addingTimeInterval(-3_600 * Double(n)), finishedAt: now.addingTimeInterval(-3_500 * Double(n)), requestedBy: "Você", requestedById: "me", url: URL(string: "https://x/r/\(n)"))
        }
        func item(_ n: Int, _ title: String, _ state: String, mine: Bool, prs: [PullRequestSummary] = []) -> WorkItemSummary {
            var w = WorkItemSummary(id: "azure:o/Acme/wi/\(n)", number: n, title: title, type: "Task", state: state, project: "Acme", assignedTo: mine ? "Você" : "Ana", assignedToMe: mine,
                                    stateChangedAt: now.addingTimeInterval(-86_400 * 3), url: URL(string: "https://x/wi/\(n)"))
            w.linkedPRs = prs; w.linkedPRCount = prs.count
            return w
        }
        var waiting = pr(412, "Corrige o cálculo do frete", mine: false); waiting.reviewers = [Reviewer(name: "Você", vote: 0, isMe: true, isRequired: true)]; waiting.myVote = 0
        var s = CISnapshot()
        s.myPullRequests = [pr(398, "Adiciona filtro por período", mine: true, votes: ReviewVotes(approved: 1), comments: 2), pr(401, "Refatora o módulo de pedidos", mine: true, conflict: true)]
        s.reviewRequests = [waiting]
        s.myRuns = [run(1, .failed, "feature/398", 398), run(2, .succeeded, "main", nil)]
        var b = BoardSnapshot(); b.fetchedAt = now
        b.myItems = [item(4602, "Ajustar o relatório de estoque", "Active", mine: true), item(4610, "Validar o frete na API", "Code Review", mine: true, prs: [waiting])]
        b.reviewItems = [item(4610, "Validar o frete na API", "Code Review", mine: true, prs: [waiting]), item(4588, "Migrar a tela de login", "Code Review", mine: false)]
        s.board = b; s.fetchedAt = now
        return s
    }

    /// Renderiza por um NSHostingView numa janela fora da tela: o ImageRenderer deixa em branco o conteúdo de ScrollView e de listas preguiçosas.
    private func png(_ view: some View, _ dir: String, _ name: String, w: CGFloat, h: CGFloat) throws {
        let host = NSHostingView(rootView: view.frame(width: w, height: h).background(Color(white: 0.04)).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))                 // dá um ciclo para o SwiftUI montar o conteúdo das listas
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testRenderRepos() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let snap = data()
        let store = CIStore(fetch: { _ in snap }); await store.refresh(force: true)
        let alerts = CIAlertSource(defaults: UserDefaults(suiteName: "snap-\(UUID().uuidString)")!)
        for (area, name) in [(CIArea.board, "repos-board"), (.prs, "repos-prs"), (.pipelines, "repos-pipelines")] {
            store.area = area
            try png(CIPanel(store: store, alerts: alerts), dir, name, w: 560, h: 380)
        }
        let ticker = CITicker(); ticker.enqueue(TickerItem(id: "a", text: "Build falhou · feature/398", tone: .bad, symbol: "xmark.circle.fill", area: .pipelines, critical: true))
        try png(TickerStrip(ticker: ticker, onTap: { _ in }), dir, "repos-ticker", w: 320, h: 40)
    }
}

/// O bloco "Recentes" da lista de Agentes (recolhido e aberto), com conversas sintéticas em disco.
@MainActor
final class HistorySnapshotTests: XCTestCase {
    func testRenderHistoryBlock() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hsnap-\(UUID().uuidString)")
        let titles = ["Spike: performance da aba de movimentações", "Ajustar o relatório de estoque", "Corrigir o cálculo do frete na API", "Migrar a tela de login", "Onboarding do app", "Push notifications", "Índices do mapa", "Estilizar o popup de camadas"]
        for (i, t) in titles.enumerated() {
            let d = root.appendingPathComponent("-Users-x-\(i % 3 == 0 ? "acme-app" : "Filchr")"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let rec = try JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u\(i)", "cwd": "/Users/x/\(i % 3 == 0 ? "acme-app" : "Filchr")", "message": ["role": "user", "content": t]])
            let f = d.appendingPathComponent("s\(i).jsonl"); try rec.write(to: f)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -Double(i + 1) * 7_200)], ofItemAtPath: f.path)
        }
        let history = HistoryStore(root: root); history.refresh(force: true)
        for _ in 0..<100 where !history.loaded { try? await Task.sleep(nanoseconds: 20_000_000) }
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings()))); shell.history = history
        let store = SessionStore(provider: FakeProvider())
        for (name, expanded) in [("history-collapsed", false), ("history-expanded", true)] {
            shell.historyExpanded = expanded
            let view = HistoryBlock(store: store, shell: shell, history: history, liveSessions: []).padding(12).frame(width: 460, height: expanded ? 330 : 70, alignment: .top)
                .background(Color.black).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: 460, height: expanded ? 330 : 70)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3)); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}

/// A tela cheia na aba Agentes com a faixa "Recentes": ela não pode empurrar o detalhe para baixo.
@MainActor
final class FullscreenHistorySnapshotTests: XCTestCase {
    func testRenderFullscreenAgentsWithRecents() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fsnap-\(UUID().uuidString)")
        for (i, t) in ["Preciso fazer o code review desse ticket", "Foi relatado esse bug em produção", "Quero ideias para criar uma aplicação", "no app da hoodie, como é feito o auth?"].enumerated() {
            let d = root.appendingPathComponent("-Users-x-p\(i)"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let rec = try JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u\(i)", "cwd": "/Users/x/Proj\(i)", "message": ["role": "user", "content": t]])
            try rec.write(to: d.appendingPathComponent("s\(i).jsonl"))
        }
        let history = HistoryStore(root: root); history.refresh(force: true)
        for _ in 0..<100 where !history.loaded { try? await Task.sleep(nanoseconds: 20_000_000) }
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings()))); shell.history = history
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "1", project: "Filchr", cwd: "/tmp", status: .done, message: "Agora a data fica inteira", startedAt: .now, updatedAt: .now)))
        for (name, drawer) in [("fullscreen-agents-recents", false), ("fullscreen-history-drawer", true)] {
            shell.historyDrawerOpen = drawer
            let view = FullscreenView(store: store, shell: shell, music: .disabled).frame(width: 1200, height: 700).background(Color.black).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: 1200, height: 700)
            let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
            host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.4)); host.layoutSubtreeIfNeeded()
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}

/// Os cards da faixa de sessões lado a lado: o Claude em cada estado (a estrela com o movimento da pílula) e o terminal comum (o bloco `>_`).
@MainActor
final class AgentCardsSnapshotTests: XCTestCase {
    func testRenderClaudeAndTerminalCards() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        let store = SessionStore(provider: FakeProvider())
        let term = TerminalSession(kind: .shell, directory: "/tmp", command: "sleep 30")
        var done = AgentSession(id: "1", project: "Filchr", cwd: "/tmp", status: .done, message: "Achei a causa da queda", startedAt: .now, updatedAt: .now); done.unseen = true
        let work = AgentSession(id: "2", project: "Acme", cwd: "/tmp", status: .working, startedAt: .now.addingTimeInterval(-662), updatedAt: .now)
        let ask = AgentSession(id: "3", project: "Hoodie+", cwd: "/tmp", status: .waitingApproval, toolName: "Bash", command: "rm -rf build", startedAt: .now, updatedAt: .now)
        let seen = AgentSession(id: "4", project: "site", cwd: "/tmp", status: .done, message: "Concluí o ajuste do menu", startedAt: .now.addingTimeInterval(-9000), updatedAt: .now.addingTimeInterval(-7200))
        for x in [done, work, ask, seen] { store.apply(.upsert(x)) }
        let view = VStack(spacing: 8) {
            HStack(spacing: 8) { SessionRow(session: work, store: store, card: true, title: "Modal de exportação de movimentações").frame(width: 300); SessionRow(session: ask, store: store, card: true, title: "Validação restituicaoId UUID no zod").frame(width: 300) }
            HStack(spacing: 8) { SessionRow(session: done, store: store, outside: true, card: true, title: "Filchr V2 implementação").frame(width: 300); SessionRow(session: seen, store: store, card: true).frame(width: 300) }
            HStack(spacing: 8) { TerminalCardRow(shell: shell, terminal: term, selected: false) {}.frame(width: 300) }
        }
            .padding(12).frame(width: 640, height: 230).background(Color.black).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view); r.scale = 2
        try r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }?.write(to: URL(fileURLWithPath: "\(dir)/agent-cards.png"))
        term.terminate()
    }
}

/// A pílula aberta na aba Agentes com "Recentes" e a linha de uso: o conteúdo tem que caber na altura calculada (nada cortado embaixo).
@MainActor
final class AgentsListFitSnapshotTests: XCTestCase {
    func testRenderAgentsListWithRecentsAndUsage() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fit-\(UUID().uuidString)")
        let d = root.appendingPathComponent("-Users-x-p"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["type": "user", "uuid": "u", "cwd": "/Users/x/Proj", "message": ["role": "user", "content": "Uma conversa antiga"]]).write(to: d.appendingPathComponent("s.jsonl"))
        let history = HistoryStore(root: root); history.refresh(force: true)
        for _ in 0..<100 where !history.loaded { try? await Task.sleep(nanoseconds: 20_000_000) }
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings()))); shell.history = history
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "1", project: "Hoodie+", cwd: "/tmp", status: .working, message: "Sessão iniciada", startedAt: .now, updatedAt: .now)))
        store.apply(.upsert(AgentSession(id: "2", project: "Filchr", cwd: "/tmp", status: .done, message: "Concluído", startedAt: .now, updatedAt: .now)))
        store.apply(.usage(UsageInfo(fiveHour: 0.8, fiveHourResetsAt: .now.addingTimeInterval(1_100), sevenDay: 0.97, sevenDayResetsAt: .now.addingTimeInterval(27_000), receivedAt: .now)))
        store.isExpanded = true
        let notch = NotchMetrics(width: 190, height: 32)
        let music = MusicStore.disabled
        let extras = NotchTabs.extras(music: music, pending: 0, modules: nil, shell: shell, sessionsEmpty: false, sessions: store.ordered, usage: store.showsUsageFootnote)
        let size = NotchLayout().size(.expanded, notch: notch, sessions: store.ordered, extras: extras)
        let view = NotchView(store: store, notch: notch, music: music, shell: shell).frame(width: size.width, height: size.height).background(Color(white: 0.2)).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.5)); host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/agents-list-fit.png"))
    }

    /// A conversa da pílula (aqui, uma conversa antiga em leitura) com a linha de uso embaixo.
    func testRenderConversationWithUsage() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("conv-\(UUID().uuidString)"); try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("s.jsonl")
        let lines = [["type": "user", "uuid": "u1", "cwd": "/tmp", "message": ["role": "user", "content": "Ajusta o teste do login"]],
                     ["type": "assistant", "uuid": "a1", "message": ["role": "assistant", "content": [["type": "text", "text": "Ajustei o teste para achar os campos pelo tipo."]]]]]
        try lines.map { String(data: try JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        let shell = ShellState(notes: NoteStore(policy: NotesPolicy(LayoutSettings())))
        let store = SessionStore(provider: FakeProvider())
        store.apply(.usage(UsageInfo(fiveHour: 0.8, fiveHourResetsAt: .now.addingTimeInterval(1_100), sevenDay: 0.97, sevenDayResetsAt: .now.addingTimeInterval(27_000), receivedAt: .now)))
        store.hasTabModules = true
        store.openHistory(ConversationSummary(id: "s", path: file.path, cwd: "/tmp", title: "Ajusta o teste do login", updatedAt: .now, bytes: 100))
        let notch = NotchMetrics(width: 190, height: 32)
        let extras = NotchTabs.extras(music: .disabled, pending: 0, modules: nil, shell: shell, sessionsEmpty: true, usage: store.showsUsageFootnote)
        let size = NotchLayout().size(.conversation, notch: notch, sessions: [], extras: extras)
        let view = NotchView(store: store, notch: notch, music: .disabled, shell: shell).frame(width: size.width, height: size.height).background(Color(white: 0.2)).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view); host.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/conversation-usage.png"))
    }
}

/// A pílula fechada nos estágios do limite: aviso, crítico, esgotado de 5 h e esgotado da semana.
@MainActor
final class LimitStagesSnapshotTests: XCTestCase {
    func testRenderClosedPillStages() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        AnimationClock.frozen = Date(timeIntervalSinceReferenceDate: 1_000)          // o pulso do anel e o brilho da barra param numa fase fixa
        defer { AnimationClock.frozen = nil }
        let notch = NotchMetrics(width: 190, height: 32)
        let cases: [(String, UsageInfo)] = [
            ("limit-warning", UsageInfo(fiveHour: 0.88, fiveHourResetsAt: .now.addingTimeInterval(7_000), receivedAt: .now)),
            ("limit-critical", UsageInfo(fiveHour: 0.97, fiveHourResetsAt: .now.addingTimeInterval(3_000), receivedAt: .now)),
            ("limit-exhausted-5h", UsageInfo(fiveHour: 1.0, fiveHourResetsAt: .now.addingTimeInterval(4_800), receivedAt: .now)),
            ("limit-exhausted-week", UsageInfo(fiveHour: 0.4, fiveHourResetsAt: .now.addingTimeInterval(9_000), sevenDay: 1.0, sevenDayResetsAt: .now.addingTimeInterval(2 * 86_400 + 3_600), receivedAt: .now))]
        for (name, usage) in cases {
            let store = SessionStore(provider: FakeProvider())
            store.apply(.upsert(AgentSession(id: "1", project: "x", cwd: "/tmp", status: .done, startedAt: .now, updatedAt: .now)))
            store.apply(.usage(usage))
            let size = NotchLayout().size(.extended, notch: notch, sessions: store.ordered)
            let view = ZStack(alignment: .top) { Color(white: 0.24); NotchView(store: store, notch: notch) }.frame(width: 420, height: size.height + 14)
            let r = ImageRenderer(content: view); r.scale = 2
            try r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}
