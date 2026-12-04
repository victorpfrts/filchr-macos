import XCTest
import SwiftUI
@testable import Filchr

/// PNGs da tela de diff (só com SNAPSHOT_DIR). Dados sintéticos.
@MainActor
final class DiffSnapshotTests: XCTestCase {
    private func sample() -> FileDiff {
        let raw = """
        diff --git a/Sources/Filchr/Domain/GitStatus.swift b/Sources/Filchr/Domain/GitStatus.swift
        --- a/Sources/Filchr/Domain/GitStatus.swift
        +++ b/Sources/Filchr/Domain/GitStatus.swift
        @@ -8,7 +8,10 @@ struct GitChange: Equatable {
         
         struct GitStatus: Equatable {
             var changes: [GitChange] = []
        -    var ahead = 0
        +    var ahead = 0           // commits à frente do remoto
        +    var behind = 0
        +    var branch: String?
             var changed: Int { changes.count }
             var isClean: Bool { changes.isEmpty && ahead == 0 }
         }
        @@ -40,5 +43,5 @@ enum GitStatusParser {
             private static func code(_ xy: String) -> String {
                 if xy == "??" { return "?" }
        -        if xy.contains("U") { return "U" }
        +        if xy.contains("U") || xy == "AA" || xy == "DD" { return "U" }
                 return "M"
             }
        """
        return GitDiffParser.parse(raw)[0]
    }

    private func png(_ view: some View, _ dir: String, _ name: String, w: CGFloat, h: CGFloat) throws {
        let host = NSHostingView(rootView: view.frame(width: w, height: h).background(Color(white: 0.04)).environment(\.colorScheme, .dark))
        host.frame = NSRect(x: 0, y: 0, width: w, height: h)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = NSAppearance(named: .darkAqua); win.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    private func store(_ result: GitDiffResult) async -> (ChangesStore, DiffTarget) {
        let t = DiffTarget(repo: "/r", path: "Sources/Filchr/Domain/GitStatus.swift", untracked: false)
        let s = ChangesStore(diffReader: { _ in result })
        s.openDiff(t)
        for _ in 0..<100 where s.diff == .loading { try? await Task.sleep(for: .milliseconds(20)) }
        return (s, t)
    }

    func testRenderDiff() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let cases: [(String, GitDiffResult)] = [
            ("diff-ready", .ready(sample())),
            ("diff-binary", .ready(FileDiff(path: "Assets/logo.png", isBinary: true))),
            ("diff-failed", .failed("fatal: detected dubious ownership in repository")),
        ]
        for (name, result) in cases {
            let (s, t) = await store(result)
            try png(DiffView(store: s, target: t, backLabel: "Voltar", onBack: {}).padding(12), dir, name, w: 436, h: 300)
        }
    }

    /// A revisão com comentários: um comentário feito, um desatualizado e o composer aberto, com a bandeja de envio.
    func testRenderReview() async throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let (s, t) = await store(.ready(sample()))
        let review = ReviewSession(repo: "/r", store: ReviewStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("snap-rev-\(UUID().uuidString)")),
                                   sessions: { [AgentSession(id: "1", project: "filchr", cwd: "/r", status: .working, startedAt: .now, updatedAt: .now)] })
        review.routeFor = { _ in .channel }; review.canTypeNow = { _ in true }
        let path = t.path
        review.startComposing(path: path, line: DiffLine(kind: .added, oldNumber: nil, newNumber: 11, text: "    var behind = 0")); review.draftText = "Contar também os commits atrás só quando houver remoto."; review.commit()
        review.startComposing(path: path, line: DiffLine(kind: .added, oldNumber: nil, newNumber: 43, text: "linha que sumiu")); review.draftText = "Cobrir AA e DD no teste."; review.commit()
        review.startComposing(path: path, line: DiffLine(kind: .removed, oldNumber: 11, newNumber: nil, text: "    var ahead = 0"))
        review.draftText = "Por que mudar o comentário aqui?"
        review.previewing = true
        try png(DiffView(store: s, target: t, backLabel: "Voltar", onBack: {}, review: review).padding(12), dir, "diff-review", w: 620, h: 620)
    }
}
