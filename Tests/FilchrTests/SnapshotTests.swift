import XCTest
import SwiftUI
@testable import Filchr

/// Gera PNGs da pílula em cada estado (só quando SNAPSHOT_DIR está definido). Serve para conferir o visual sem tela.
@MainActor
final class SnapshotTests: XCTestCase {
    private func store(_ build: (SessionStore) -> Void) -> SessionStore {
        let s = SessionStore(provider: FakeProvider()); build(s); return s
    }
    private func sess(_ id: String, _ project: String, _ st: AgentStatus, _ tool: String = "", _ cmd: String = "", manual: Bool = false, msg: String = "", age: TimeInterval = 600) -> AgentSession {
        AgentSession(id: id, project: project, cwd: "/tmp", status: st, toolName: tool, command: cmd, message: msg, manual: manual, startedAt: .now.addingTimeInterval(-age), updatedAt: .now)
    }

    func testRenderStates() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        let usage = UsageInfo(fiveHour: 0.62, fiveHourResetsAt: .now.addingTimeInterval(8280))

        let cases: [(String, SessionStore, CGFloat)] = [
            ("1-hidden", store { $0.apply(.upsert(self.sess("1", "x", .working))); $0.apply(.remove(id: "1")) }, 60),
            ("2-extended", store { $0.apply(.upsert(self.sess("1", "agent-notch", .working, "Bash", "swift build"))); $0.apply(.usage(usage)) }, 60),
            ("2b-extended-3", store { s in
                s.apply(.upsert(self.sess("1", "agent-notch", .working, "Bash", "swift build")))
                s.apply(.upsert(self.sess("2", "acme", .working, "Edit", "A.cs")))
                s.apply(.upsert(self.sess("3", "api", .done, msg: "ok")))
                s.apply(.usage(UsageInfo(fiveHour: 0.88))) }, 60),
            ("3-mini", store { s in
                s.apply(.upsert(self.sess("1", "agent-notch", .waitingApproval, "Bash", "npm test -- --watch=false")))
                s.apply(.upsert(self.sess("2", "acme", .working, "Edit", "A.cs")))
                s.apply(.usage(usage)) }, 110),
            ("4-mini-risky", store { s in
                s.apply(.upsert(self.sess("1", "agent-notch", .waitingApproval, "Bash", "git push --force origin main")))
                s.apply(.usage(usage)) }, 110),
            ("5-expanded", { let s = self.store { s in
                s.apply(.upsert(self.sess("1", "agent-notch", .waitingApproval, "Bash", "rm -rf ~/projetos/agent-notch/.build && swift build --configuration release", age: 761)))
                s.apply(.upsert(self.sess("2", "acme-app", .waitingApproval, manual: true, age: 483)))
                s.apply(.upsert(self.sess("3", "api-gateway", .working, "Edit", "OrderService.cs", age: 1880)))
                s.apply(.upsert(self.sess("4", "docs-site", .done, msg: "Concluído · 14 testes passando", age: 295)))
                s.apply(.usage(usage)) }; s.isExpanded = true; return s }(), 300),
        ]
        for (name, st, h) in cases {
            let view = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                NotchView(store: st, notch: notch)
            }.frame(width: 560, height: h)
            let r = ImageRenderer(content: view); r.scale = 2
            let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
            try png?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
        }
    }
}

@MainActor
final class ConversationSnapshotTests: XCTestCase {
    /// SNAPSHOT_DIR + SNAPSHOT_TRANSCRIPT (um transcript real em ~/.claude) geram o PNG da visão de conversa.
    func testRenderConversation() throws {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["SNAPSHOT_DIR"], let path = env["SNAPSHOT_TRANSCRIPT"] else { throw XCTSkip("variáveis não definidas") }
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "1", project: "agent-notch", cwd: "/tmp", status: .waitingApproval, toolName: "Bash", command: "npm test",
                             startedAt: .now.addingTimeInterval(-761), updatedAt: .now)
        s.transcript = path
        store.apply(.upsert(s)); store.apply(.usage(UsageInfo(fiveHour: 0.62)))
        store.open("1")
        let size = NotchLayout().size(.conversation, notch: notch, sessions: store.ordered)
        let view = ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.29), Color(red: 0.25, green: 0.15, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
            NotchView(store: store, notch: notch)
        }.frame(width: 640, height: size.height + 24)
        let r = ImageRenderer(content: view); r.scale = 2
        let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
        try png?.write(to: URL(fileURLWithPath: "\(dir)/6-conversation.png"))
    }
}

@MainActor
final class NarrowHeaderSnapshotTests: XCTestCase {
    /// Conversa no menor tamanho permitido: o selo "Precisa de você" deve virar só o ponto para a engrenagem caber.
    func testNarrowConversationHeader() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        var settings = LayoutSettings(); settings.conversationWidth = LayoutSettings.conversationWidthRange.lowerBound
        let layout = NotchLayout(settings)
        let store = SessionStore(provider: FakeProvider())
        store.apply(.upsert(AgentSession(id: "1", project: "Filchr", status: .waitingApproval, toolName: "Bash", command: "npm publish", startedAt: .now, updatedAt: .now)))
        store.open("1")
        let size = layout.size(.conversation, notch: notch, sessions: store.ordered)
        let view = ZStack(alignment: .top) {
            Color(white: 0.2)
            NotchView(store: store, notch: notch).environment(\.layout, layout)
        }.frame(width: 560, height: size.height + 4)     // do tamanho da pílula, senão o SwiftUI a centraliza
        let r = ImageRenderer(content: view); r.scale = 2
        let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
        try png?.write(to: URL(fileURLWithPath: "\(dir)/7-narrow-header.png"))
    }
}

@MainActor
final class AttachmentSnapshotTests: XCTestCase {
    func testConversationWithThreeAttachments() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let notch = NotchMetrics(width: 190, height: 32)
        let store = SessionStore(provider: FakeProvider())
        var s = AgentSession(id: "1", project: "Filchr", status: .working, startedAt: .now, updatedAt: .now)
        s.orcaHandle = "term_snapshot"                       // com o Orca instalado, há caminho de envio e o campo aparece
        store.apply(.upsert(s)); store.open("1")
        DemoData.samplePastedImages(3).forEach { store.attachImage($0) }
        let size = NotchLayout().size(.conversation, notch: notch, sessions: store.ordered, attachments: true)
        let v = ZStack(alignment: .top) { Color(white: 0.16); NotchView(store: store, notch: notch) }.frame(width: 640, height: size.height + 8)
        let r = ImageRenderer(content: v); r.scale = 2
        let png = r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }
        try png?.write(to: URL(fileURLWithPath: "\(dir)/9-attachments.png"))
    }
}
