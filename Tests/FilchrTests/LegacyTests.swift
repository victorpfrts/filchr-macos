import XCTest
@testable import Filchr

/// Compatibilidade com o nome antigo (AgentNotch).
final class LegacyTests: XCTestCase {
    private func tempHome() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-legacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: u) }
        return u
    }

    func testEnvPrefersNewNameAndFallsBackToOld() {
        XCTAssertEqual(Legacy.env("MUTE", in: ["FILCHR_MUTE": "1", "AGENTNOTCH_MUTE": "0"]), "1")
        XCTAssertEqual(Legacy.env("MUTE", in: ["AGENTNOTCH_MUTE": "0"]), "0", "nome antigo ainda vale")
        XCTAssertNil(Legacy.env("MUTE", in: [:]))
    }

    func testDataDirMovesOnceAndLeavesALinkForOldSessions() throws {
        let home = try tempHome(), fm = FileManager.default
        let old = home.appendingPathComponent(".agentnotch")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try "x".write(to: old.appendingPathComponent("events.jsonl"), atomically: true, encoding: .utf8)

        XCTAssertTrue(Legacy.migrateDataDir(home: home))
        XCTAssertEqual(try String(contentsOf: home.appendingPathComponent(".filchr/events.jsonl")), "x")
        // quem ainda grava em ~/.agentnotch (executável antigo) cai na pasta nova
        try "y".write(to: old.appendingPathComponent("late.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(fm.fileExists(atPath: home.appendingPathComponent(".filchr/late.txt").path))
        XCTAssertFalse(Legacy.migrateDataDir(home: home), "segunda vez não faz nada")
    }

    func testDataDirIsLeftAloneWhenNewOneAlreadyExists() throws {
        let home = try tempHome(), fm = FileManager.default
        try fm.createDirectory(at: home.appendingPathComponent(".agentnotch"), withIntermediateDirectories: true)
        try fm.createDirectory(at: home.appendingPathComponent(".filchr"), withIntermediateDirectories: true)
        XCTAssertFalse(Legacy.migrateDataDir(home: home))
    }

    func testDefaultsAreCopiedWithNewPrefixAndNeverOverwrite() {
        let name = "filchr.tests.\(UUID().uuidString)"
        let d = ScratchDefaults.make(name)
        defer { d.removePersistentDomain(forName: name) }
        d.set("novo", forKey: "filchr.viewMode")
        Legacy.migrateDefaults(into: d, from: ["agentnotch.settings.v1": Data([1, 2]), "agentnotch.viewMode": "velho", "outra.chave": 1])
        XCTAssertEqual(d.data(forKey: "filchr.settings.v1"), Data([1, 2]))
        XCTAssertEqual(d.string(forKey: "filchr.viewMode"), "novo", "valor já existente vence")
        XCTAssertNil(d.object(forKey: "outra.chave"), "só chaves do app são migradas")
    }

    func testLooseBinaryDefaultsFillGapsOnlyInsideTheApp() {
        let name = "filchr.tests.\(UUID().uuidString)"
        let d = ScratchDefaults.make(name)
        defer { d.removePersistentDomain(forName: name) }
        d.set("do-app", forKey: "filchr.viewMode")
        let loose: [String: Any] = ["filchr.modules.order": ["music", "agents"], "filchr.viewMode": "solto", "outra.chave": 1]
        Legacy.migrateLooseBinaryDefaults(into: d, from: loose, bundleID: "com.victorfrts.filchr")
        XCTAssertEqual(d.stringArray(forKey: "filchr.modules.order"), ["music", "agents"])
        XCTAssertEqual(d.string(forKey: "filchr.viewMode"), "do-app", "nunca sobrescreve")
        XCTAssertNil(d.object(forKey: "outra.chave"))
        let e = ScratchDefaults.make(name + "b")
        defer { e.removePersistentDomain(forName: name + "b") }
        Legacy.migrateLooseBinaryDefaults(into: e, from: loose, bundleID: nil)
        Legacy.migrateLooseBinaryDefaults(into: e, from: loose, bundleID: "Filchr")
        XCTAssertNil(e.object(forKey: "filchr.modules.order"), "fora do .app não faz nada")
    }

    func testOldChannelSourceIsStillRecognizedInTranscripts() {
        let old = "<channel source=\"agentnotch\" sender=\"notch\" message_id=\"m1\">\noi\n</channel>"
        let new = "<channel source=\"filchr\" sender=\"notch\" message_id=\"m2\">\noi\n</channel>"
        XCTAssertEqual(TranscriptParser.channelMessage(old)?.id, "m1")
        XCTAssertEqual(TranscriptParser.channelMessage(new)?.id, "m2")
    }

    func testInstallerRecognizesHooksFromBothNames() {
        XCTAssertTrue(Installer.isOurCommand("'/x/.build/release/AgentNotch' hook"))
        XCTAssertTrue(Installer.isOurCommand("'/x/.build/release/Filchr' hook"))
        XCTAssertFalse(Installer.isOurCommand("'/usr/bin/other' hook"))
        XCTAssertFalse(Installer.isOurCommand(nil))
    }
}
