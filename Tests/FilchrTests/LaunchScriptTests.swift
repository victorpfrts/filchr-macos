import XCTest
@testable import Filchr

/// O script é executado de verdade (com zsh), com nomes de pasta hostis: é o que garante que ninguém injeta comando por um nome.
final class LaunchScriptTests: XCTestCase {
    private let fm = FileManager.default
    private var tmp: URL!

    override func setUpWithError() throws {
        tmp = fm.temporaryDirectory.appendingPathComponent("filchr-launch-\(UUID().uuidString)")
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: tmp) }

    /// Um "shell" de mentira: com -c, executa o comando num zsh de verdade; sem -c, diz onde está.
    private func fakeShell() throws -> URL {
        let f = tmp.appendingPathComponent("fake-shell")
        try """
        #!/bin/zsh
        if [ "$1" = "-l" ] && [ "$2" = "-i" ] && [ "$3" = "-c" ]; then exec /bin/zsh -c "$4"; fi
        echo "SHELL-NA-PASTA:$(pwd -P)"
        """.write(to: f, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        return f
    }
    private func fakeClaudeLauncher() throws -> URL {          // faz o papel de `Filchr`: recebe "claude" como argumento
        let f = tmp.appendingPathComponent("fake filchr 'bin'")  // nome com espaço e aspas, para testar o escape do binário
        try "#!/bin/zsh\necho \"FILCHR-ARGS:$@ NA-PASTA:$(pwd -P)\"\n".write(to: f, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.path)
        return f
    }
    private func run(_ script: String, path: String? = nil, env extra: [String: String] = [:]) throws -> String {
        let file = tmp.appendingPathComponent("s.command")
        try script.write(to: file, atomically: true, encoding: .utf8)
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = [file.path]
        var env = ProcessInfo.processInfo.environment; env["SHELL"] = try fakeShell().path; if let path { env["PATH"] = path }; env.merge(extra) { $1 }; p.environment = env
        p.standardOutput = out; p.standardError = out
        try p.run(); p.waitUntilExit()
        return String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    }
    /// Pasta com o nome pedido e o caminho real dela (`pwd -P` do shell resolve /var para /private/var).
    private func dir(_ name: String) throws -> (url: URL, real: String) {
        let d = tmp.appendingPathComponent(name); try fm.createDirectory(at: d, withIntermediateDirectories: true)
        guard let r = realpath(d.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(r) }
        return (d, String(cString: r))
    }

    private let hostile = ["com espaço", "aspa'simples", "aspa\"dupla", "cifrao$HOME", "crase`touch pwned`", "ponto;e;virgula", "barra\\invertida", "linha\nnova", "unicode-ção-🚀", "-comeca-com-traco", "$(touch pwned)", "&& touch pwned"]

    func testShellModeLandsInsideTheFolderForHostileNames() throws {
        for name in hostile {
            let d = try dir(name)
            let out = try run(LaunchScript.make(path: d.url.path, title: name, mode: .shell))
            XCTAssertTrue(out.contains("SHELL-NA-PASTA:\(d.real)"), "falhou com \(name.debugDescription): \(out)")
            XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("pwned").path), "um nome de pasta executou um comando: \(name.debugDescription)")
            XCTAssertFalse(fm.fileExists(atPath: d.url.appendingPathComponent("pwned").path), "um nome de pasta executou um comando: \(name.debugDescription)")
        }
    }

    func testClaudeModeRunsTheLauncherWithClaudeInsideTheFolder() throws {
        let bin = try fakeClaudeLauncher()
        for name in hostile {
            let d = try dir(name)
            let out = try run(LaunchScript.make(path: d.url.path, title: name, mode: .claude(binary: bin.path)))
            XCTAssertTrue(out.contains("FILCHR-ARGS:claude NA-PASTA:\(d.real)"), "falhou com \(name.debugDescription): \(out)")
        }
    }

    func testPlainClaudeRunsClaudeFromThePathInsideTheFolder() throws {
        let bin = tmp.appendingPathComponent("bin"); try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let claude = bin.appendingPathComponent("claude")
        try "#!/bin/zsh\necho \"CLAUDE-ARGS:$# NA-PASTA:$(pwd -P)\"\n".write(to: claude, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        for name in hostile {
            let d = try dir(name)
            let out = try run(LaunchScript.make(path: d.url.path, title: name, mode: .claudePlain), path: "\(bin.path):/usr/bin:/bin")
            XCTAssertTrue(out.contains("CLAUDE-ARGS:0 NA-PASTA:\(d.real)"), "falhou com \(name.debugDescription): \(out)")
        }
    }

    /// A nota vai como primeira mensagem: o texto chega inteiro e como UM argumento, seja qual for o conteúdo.
    private let hostilePrompts = ["Nota do Filchr:\n\ncom 'aspas' e \"duplas\"", "cifrao $HOME e `crase`", "$(touch pwned) && touch pwned; rm -rf /tmp/naoexiste", "linha 1\nlinha 2\n\nlinha 4", "unicode ção 🚀", "-comeca-com-traco"]

    func testClaudeWithAFirstMessageReceivesItWholeAsOneArgument() throws {
        let bin = tmp.appendingPathComponent("bin"); try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let claude = bin.appendingPathComponent("claude")
        try "#!/bin/zsh\necho \"N:$#\"\nprintf 'ARG<%s>\\n' \"$1\"\n".write(to: claude, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: claude.path)
        let d = try dir("p")
        for prompt in hostilePrompts {
            let out = try run(LaunchScript.make(path: d.url.path, title: "p", mode: .claudePrompt(binary: nil, prompt: prompt)), path: "\(bin.path):/usr/bin:/bin")
            XCTAssertTrue(out.contains("N:1"), "chegou mais de um argumento: \(prompt.debugDescription) → \(out)")
            XCTAssertTrue(out.contains("ARG<\(prompt)>"), "o texto mudou no caminho: \(prompt.debugDescription) → \(out)")
            XCTAssertFalse(fm.fileExists(atPath: tmp.appendingPathComponent("pwned").path), "o texto da nota executou um comando")
            XCTAssertFalse(fm.fileExists(atPath: d.url.appendingPathComponent("pwned").path), "o texto da nota executou um comando")
        }
    }

    func testClaudeWithAFirstMessageThroughTheChannelBinary() throws {
        let bin = try fakeClaudeLauncher()
        let d = try dir("p")
        let out = try run(LaunchScript.make(path: d.url.path, title: "p", mode: .claudePrompt(binary: bin.path, prompt: "oi 'mundo' $HOME")))
        XCTAssertTrue(out.contains("FILCHR-ARGS:claude oi 'mundo' $HOME NA-PASTA:\(d.real)"), out)
    }

    func testPlainClaudeMissingFromPathExplainsAndKeepsAShell() throws {
        let d = try dir("p")
        let out = try run(LaunchScript.make(path: d.url.path, title: "p", mode: .claudePlain), path: "/usr/bin:/bin")
        XCTAssertTrue(out.contains("Não encontrei o comando claude"), out)
        XCTAssertTrue(out.contains("SHELL-NA-PASTA:\(d.real)"), out)
    }

    func testInheritedSessionVariablesAreRemovedButOthersStay() throws {
        let d = try dir("p")
        let leak = ["ORCA_TERMINAL_HANDLE": "term_x", "ORCA_PANE_KEY": "k", "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "abc",
                    "CLAUDE_CODE_CHILD_SESSION": "1", "CLAUDE_PID": "123", "CLAUDE_EFFORT": "high", "FILCHR_TESTE_FICA": "sim"]
        let script = LaunchScript.make(path: d.url.path, title: "p", mode: .shell)
            .replacingOccurrences(of: "exec \"$SHELL\" -l\n", with: "env | grep -E '^(ORCA_|CLAUDE|FILCHR_TESTE)' | cut -d= -f1 | sort | tr '\\n' ' '\n")
        let out = try run(script, env: leak)
        XCTAssertTrue(out.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("FILCHR_TESTE_FICA"), out)      // o resto da linha é o título da janela
        for gone in ["ORCA_", "CLAUDE"] { XCTAssertFalse(out.contains(gone), "sobrou \(gone): \(out)") }
    }

    func testMissingFolderExplainsAndStillOpensAShell() throws {
        let out = try run(LaunchScript.make(path: tmp.appendingPathComponent("sumiu").path, title: "x", mode: .shell))
        XCTAssertTrue(out.contains("A pasta não existe mais"), out)
    }

    func testMissingBinaryExplainsInsteadOfFailingSilently() throws {
        let d = try dir("p")
        let out = try run(LaunchScript.make(path: d.url.path, title: "p", mode: .claude(binary: tmp.appendingPathComponent("nao-existe").path)))
        XCTAssertTrue(out.contains("Não achei o Filchr"), out)
    }

    func testQuoteRoundTrips() throws {
        for s in hostile + ["", "'", "''", "a'b'c"] {
            let out = try run("#!/bin/zsh\nprintf '%s' \(LaunchScript.quote(s))\n")
            XCTAssertEqual(out, s, "escape quebrou para \(s.debugDescription)")
        }
    }

    func testScriptSetsTheTerminalTitleAndIsPlainText() {
        let s = LaunchScript.make(path: "/tmp/x", title: "app · claude", mode: .shell)
        XCTAssertTrue(s.hasPrefix("#!/bin/zsh\n"))
        XCTAssertTrue(s.contains("printf '\\033]0;%s\\007' 'app · claude'"))
    }
}

@MainActor
final class CommandFileLauncherTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-launcher-\(UUID().uuidString)/launch")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }

    func testWritesAnExecutablePrivateScriptAndHandsItToTheChosenTerminal() async throws {
        var opened: (URL, String)?
        let l = CommandFileLauncher(terminal: { "com.apple.Terminal" }, directory: dir, opener: { opened = ($0, $1); return true })
        let r = await l.launch(path: "/Users/x/Acme/acme app", mode: .claude(binary: "/bin/echo"))
        guard case .success = r else { return XCTFail("esperava sucesso: \(r)") }
        let (file, bundle) = try XCTUnwrap(opened)
        XCTAssertEqual(bundle, "com.apple.Terminal")
        XCTAssertEqual(file.pathExtension, "command")
        XCTAssertTrue(file.lastPathComponent.hasPrefix("acme-app-"), "nome seguro, sem espaço: \(file.lastPathComponent)")
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual((attrs[.posixPermissions] as? Int) ?? 0, 0o700, "só o dono lê e executa")
        XCTAssertTrue(try String(contentsOf: file, encoding: .utf8).contains("'/Users/x/Acme/acme app'"))
        let dirAttrs = try FileManager.default.attributesOfItem(atPath: dir.path)
        XCTAssertEqual((dirAttrs[.posixPermissions] as? Int) ?? 0, 0o700)
    }

    func testReportsWhenTheTerminalCannotBeOpened() async {
        let l = CommandFileLauncher(terminal: { "x.y.z" }, directory: dir, opener: { _, _ in false })
        let r = await l.launch(path: "/tmp/a", mode: .shell)
        guard case .failure(let e) = r else { return XCTFail("esperava falha") }
        XCTAssertEqual(e, .openFailed)
    }

    func testOldScriptsAreSweptOnTheNextLaunch() async throws {
        var clock = Date()
        let l = CommandFileLauncher(terminal: { "t" }, directory: dir, now: { clock }, opener: { _, _ in true })
        _ = await l.launch(path: "/tmp/a", mode: .shell)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 1)
        clock = clock.addingTimeInterval(CommandFileLauncher.keepScripts + 5)
        _ = await l.launch(path: "/tmp/b", mode: .shell)
        let left = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(left.count, 1, "o antigo saiu; ficou só o novo")
        XCTAssertTrue(left[0].hasPrefix("b-"))
    }
}

/// Abre uma janela de verdade no Terminal. Só com FILCHR_INTEGRATION_TERMINAL=1 (como o teste do Orca).
@MainActor
final class RealTerminalLaunchTests: XCTestCase {
    func testOpensARealTerminalWindow() async throws {
        guard ProcessInfo.processInfo.environment["FILCHR_INTEGRATION_TERMINAL"] == "1" else { throw XCTSkip("integração desligada") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("filchr-real-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let l = CommandFileLauncher(terminal: { TerminalApp.terminal.bundleID }, directory: dir)
        // /bin/echo faz o papel do Filchr: imprime "claude" e termina, sem iniciar nenhuma sessão de verdade.
        let r = await l.launch(path: NSHomeDirectory() + "/Documents", mode: .claude(binary: "/bin/echo"))
        guard case .success = r else { return XCTFail("não abriu: \(r)") }
    }
}
