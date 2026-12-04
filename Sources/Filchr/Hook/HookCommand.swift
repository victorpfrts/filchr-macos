import Foundation

/// `Filchr hook` — chamado pelos hooks do Claude Code (evento em stdin, JSON).
/// Regra de ouro: NUNCA travar o Claude. App fechado, erro ou timeout => sai sem decisão (0, sem stdout)
/// e o Claude segue com o diálogo normal no terminal.
enum HookCommand {
    static let dir: URL = {
        if let custom = Legacy.env("DATA_DIR"), !custom.isEmpty { return URL(fileURLWithPath: custom) }      // testes de ponta a ponta e instalações isoladas
        Legacy.migrateDataDir()
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(Legacy.newDirName)
    }()
    /// Ferramentas que pedem resposta do usuário, não aprovação: nunca decidimos por ele.
    static let manualTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    static func run() -> Never {
        let raw = FileHandle.standardInput.readDataToEndOfFile()
        guard let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let sid = o["session_id"] as? String,
              let event = o["hook_event_name"] as? String,
              appAlive() else { exit(0) }

        let cwd = o["cwd"] as? String ?? ""
        var base: [String: Any] = ["id": sid, "tool": "Claude Code", "cwd": cwd,
                                   "project": (cwd as NSString).lastPathComponent]
        // Onde a conversa mora: arquivo do transcript e o terminal (herdado do ambiente do Claude).
        let env = ProcessInfo.processInfo.environment
        if let t = o["transcript_path"] as? String { base["transcript"] = t }
        if let a = env["__CFBundleIdentifier"] { base["termApp"] = a }
        if let h = env["ORCA_TERMINAL_HANDLE"], !OrcaRoute.handle(h, termApp: env["__CFBundleIdentifier"] ?? "").isEmpty { base["orcaHandle"] = h }
        if let pid = ProcessProbe.claudeAncestor() { base["pid"] = Int(pid) }
        let tool = o["tool_name"] as? String ?? ""
        let (name, cmd) = describe(tool: tool, input: o["tool_input"] as? [String: Any] ?? [:])

        switch event {
        case "SessionStart":
            emit(base.merging(["startedAt": Date().timeIntervalSince1970]) { $1 }, status: "working", message: "Sessão iniciada", phase: phase(forEvent: event))
        case "UserPromptSubmit":
            emit(base, status: "working", message: "Trabalhando…", phase: phase(forEvent: event))
        case "PreToolUse", "PostToolUse":
            var b = base
            if tool == "TodoWrite", let t = TodoProgress.parse(o["tool_input"] as? [String: Any] ?? [:]) { b["todos"] = t.json }
            emit(b, status: "working", toolName: name, command: cmd, phase: phase(forEvent: event))
        case "Stop":
            emit(base, status: "done", message: firstLine(o["last_assistant_message"] as? String) ?? "Concluído", phase: "idle")
        case "StopFailure":
            emit(base, status: "error", message: firstLine(o["error"] as? String) ?? "A sessão falhou", phase: "idle")
        case "SessionEnd":
            emit(["type": "remove", "id": sid], status: nil)
        case "PermissionRequest":
            if manualTools.contains(tool) {   // pergunta/plano: só sinaliza; quem responde é você, no terminal
                emit(base.merging(["manual": true]) { $1 }, status: "waiting", toolName: name, command: cmd)
                exit(0)
            }
            let input = o["tool_input"] as? [String: Any] ?? [:]
            let raw = (input["command"] as? String) ?? (input["file_path"] as? String) ?? ""      // sem abreviar: a regra compara o texto inteiro
            if let rule = ApprovalPolicy.matching(ApprovalRuleStore().activeRules(), tool: tool, input: raw, cwd: cwd) {
                autoAllow(base, rule: rule, project: base["project"] as? String ?? "", tool: name, detail: cmd)
            }
            var b = base
            if let p = ApprovalPreview.make(tool: tool, input: input) { b["preview"] = p.json }
            askUser(b, sid: sid, name: name, cmd: cmd)
        default: break
        }
        exit(0)
    }

    // MARK: Aprovação

    /// Uma regra do "sempre permitir" cobre este pedido: libera sem perguntar, mas deixa rastro na auditoria e no notch.
    private static func autoAllow(_ base: [String: Any], rule: ApprovalRule, project: String, tool: String, detail: String) -> Never {
        ApprovalAudit().append(.init(at: .now, project: project, tool: tool, detail: detail, decision: .auto, via: .rule, rule: rule.id))
        emit(base, status: "working", message: "Liberado pela regra: \(rule.summary)", phase: "tool")
        let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]]
        if let data = try? JSONSerialization.data(withJSONObject: out) { FileHandle.standardOutput.write(data) }
        exit(0)
    }

    private static func askUser(_ base: [String: Any], sid: String, name: String, cmd: String) -> Never {
        let file = dir.appendingPathComponent("decisions/\(sid)")
        try? FileManager.default.removeItem(at: file)          // descarta decisão velha
        emit(base, status: "waiting", toolName: name, command: cmd)
        var base = base; base["preview"] = nil                 // a prévia só vale enquanto o pedido está aberto; os eventos seguintes não a repetem

        let wait = Double(Legacy.env("WAIT") ?? "") ?? 40
        let deadline = Date().addingTimeInterval(wait)
        while Date() < deadline {
            if let d = try? String(contentsOf: file, encoding: .utf8) {
                try? FileManager.default.removeItem(at: file)
                let approve = d.trimmingCharacters(in: .whitespacesAndNewlines) == "approve"
                emit(base, status: "working", message: approve ? "Aprovado, continuando…" : "Negado por você", phase: approve ? "tool" : "thinking")
                var decision: [String: Any] = ["behavior": approve ? "allow" : "deny"]
                if !approve { decision["message"] = "Negado pelo Filchr" }
                let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
                if let data = try? JSONSerialization.data(withJSONObject: out) { FileHandle.standardOutput.write(data) }
                exit(0)
            }
            usleep(100_000)
        }
        // Sem resposta: devolve o controle ao terminal e limpa o estado do notch.
        ApprovalAudit().append(.init(at: .now, project: base["project"] as? String ?? "", tool: name, detail: cmd, decision: .timeout, via: .terminal, rule: nil))
        emit(base, status: "working", message: "Aprovação pendente no terminal", phase: "idle")   // espera você no terminal: não é atividade
        exit(0)
    }

    // MARK: Helpers (também usados pelo statusline)

    static func appAlive() -> Bool {
        guard let s = try? String(contentsOf: dir.appendingPathComponent("app.pid"), encoding: .utf8),
              let pid = Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return InstanceLock.isFilchrAlive(pid)      // o pid guardado pode ter sido reaproveitado por outro processo depois de um reinício
    }

    /// Fase da sessão para a pílula fechada: "tool" (rodando uma ferramenta), "thinking" (o modelo trabalha) ou "idle".
    /// PreToolUse e PostToolUse chegam com o mesmo status e a mesma ferramenta; a fase é o que os distingue.
    static func phase(forEvent event: String) -> String {
        switch event {
        case "PreToolUse": return "tool"
        case "UserPromptSubmit", "PostToolUse": return "thinking"
        default: return "idle"
        }
    }

    static func emit(_ obj: [String: Any], status: String?, toolName: String = "", command: String = "", message: String = "", phase: String? = nil) {
        var o = obj
        if let phase { o["phase"] = phase }
        o["at"] = Date().timeIntervalSince1970        // hora do evento (para reconstruir o estado ao reabrir o app)
        if let status { o["status"] = status }
        if !toolName.isEmpty { o["toolName"] = toolName }
        if !command.isEmpty { o["command"] = command }
        if !message.isEmpty { o["message"] = message }
        guard var data = try? JSONSerialization.data(withJSONObject: o) else { return }
        data.append(0x0A)
        let fd = open(dir.appendingPathComponent("events.jsonl").path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        data.withUnsafeBytes { _ = write(fd, $0.baseAddress, data.count) }   // um write só: linha atômica
        close(fd)
    }

    /// (ferramenta, comando/arquivo). Caminhos ficam inteiros (o classificador de risco precisa deles).
    static func describe(tool: String, input: [String: Any]) -> (String, String) {
        let name = tool.hasPrefix("mcp__") ? String(tool.split(separator: "_").last ?? "mcp") : tool
        let key = ["command", "file_path", "notebook_path", "path", "pattern", "url", "query"].first { input[$0] is String }
        guard let key, var v = input[key] as? String else { return (name, "") }
        v = v.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: NSHomeDirectory(), with: "~")
        return (name, v.count > 400 ? String(v.prefix(400)) + "…" : v)
    }

    private static func firstLine(_ s: String?) -> String? {
        guard let l = s?.split(separator: "\n").first else { return nil }
        return l.count > 90 ? String(l.prefix(90)) + "…" : String(l)
    }
}
