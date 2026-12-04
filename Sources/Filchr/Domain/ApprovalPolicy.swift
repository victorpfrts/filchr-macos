import Foundation

/// "Sempre permitir", com escopo: uma regra vale para UMA ferramenta, num projeto, por um tempo.
/// O hook consulta as regras antes de perguntar a você; o app as cria, lista e revoga.
/// Regra de ouro: o que a classificação de risco marca como perigoso, as ferramentas de pergunta/plano e qualquer
/// comando composto (`;`, `&&`, `|`, `$(…)`, redirecionamentos) NUNCA são liberados por regra.
struct ApprovalRule: Codable, Equatable, Identifiable {
    var id: String
    var tool: String                 // "Bash", "Edit", "Write"…
    var commandPrefix: String?       // Bash: o comando começa por isto (palavra inteira); nil = qualquer chamada da ferramenta (arquivos)
    var cwd: String                  // pasta do projeto onde vale (inclui subpastas)
    var createdAt: Date
    var expiresAt: Date

    func isActive(at now: Date) -> Bool { expiresAt > now }

    /// Frase curta para o botão e para a lista de regras.
    var summary: String {
        let what = commandPrefix.map { "`\($0)`" } ?? "\(tool) em arquivos do projeto"
        return "\(what) · \((cwd as NSString).lastPathComponent)"
    }
}

enum ApprovalPolicy {
    static let defaultTTL: TimeInterval = 8 * 3600
    static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write"]

    /// Comandos cujo primeiro argumento muda tudo (executam outro programa ou texto livre): a regra só vale para o comando inteiro.
    private static let exactOnly: Set<String> = [
        "sh", "bash", "zsh", "fish", "env", "eval", "exec", "xargs", "find", "node", "python", "python3", "ruby", "perl", "php",
        "npx", "bunx", "npm", "yarn", "pnpm", "bun", "pip", "pip3", "brew", "make", "docker", "kubectl", "ssh", "scp", "rsync",
        "curl", "wget", "open", "osascript", "git", "swift", "xcodebuild", "cargo", "go", "mvn", "gradle", "dotnet", "az", "gh",
    ]
    /// Exceções do `exactOnly`: subcomandos de leitura/teste que são seguros como prefixo de duas palavras.
    private static let safeSubcommands: Set<String> = [
        "git status", "git diff", "git log", "git show", "git fetch", "git add",
        "swift build", "swift test", "swift package", "xcodebuild test", "xcodebuild build",
        "npm test", "yarn test", "pnpm test", "cargo build", "cargo test", "cargo check", "go test", "go build", "dotnet build", "dotnet test",
    ]

    // MARK: Criar

    /// A regra que o botão "Sempre" cria para este pedido. nil = não oferecer (perigoso, composto, sem pasta, ferramenta fora do escopo).
    static func suggest(tool: String, input: String, cwd: String, now: Date = .now, ttl: TimeInterval = defaultTTL) -> ApprovalRule? {
        guard !cwd.isEmpty, !HookCommand.manualTools.contains(tool), !tool.hasPrefix("mcp__"),
              !Risk.isRisky(toolName: tool, command: input), !Risk.mentionsSensitivePath(input) else { return nil }
        let prefix: String?
        if tool == "Bash" {
            guard let p = commandPrefix(of: input) else { return nil }
            prefix = p
        } else if fileTools.contains(tool) {
            guard isInside(path: input, cwd: cwd) else { return nil }
            prefix = nil
        } else { return nil }
        return ApprovalRule(id: UUID().uuidString, tool: tool, commandPrefix: prefix, cwd: cwd, createdAt: now, expiresAt: now.addingTimeInterval(ttl))
    }

    /// O prefixo que a regra guarda: 1 ou 2 palavras (ou o comando inteiro, se o programa é um executor genérico). nil = composto/vazio.
    static func commandPrefix(of command: String) -> String? {
        let c = command.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty, !isCompound(c) else { return nil }
        let words = c.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard let first = words.first else { return nil }
        if words.count >= 2, !words[1].hasPrefix("-"), !words[1].contains("/"), !words[1].contains(".") {
            let two = "\(first) \(words[1])"
            if !exactOnly.contains(first) || safeSubcommands.contains(two) { return two }
        }
        return exactOnly.contains(first) ? c : first
    }

    // MARK: Aplicar

    /// A regra que libera este pedido, se alguma. `input` é o comando (Bash) ou o caminho do arquivo, SEM abreviar o `~`.
    static func matching(_ rules: [ApprovalRule], tool: String, input: String, cwd: String, now: Date = .now) -> ApprovalRule? {
        guard !HookCommand.manualTools.contains(tool), !Risk.isRisky(toolName: tool, command: input), !Risk.mentionsSensitivePath(input) else { return nil }
        return rules.first { r in
            guard r.isActive(at: now), r.tool == tool, isInside(path: cwd, cwd: r.cwd) || cwd == r.cwd else { return false }
            if tool == "Bash" {
                guard let p = r.commandPrefix, !isCompound(input) else { return false }
                let c = input.trimmingCharacters(in: .whitespaces)
                return c == p || c.hasPrefix(p + " ")
            }
            return fileTools.contains(tool) && isInside(path: input, cwd: r.cwd)
        }
    }

    // MARK: Helpers

    /// Operadores de shell que encadeiam ou substituem comandos: com qualquer um, "git status" pode esconder outra coisa.
    static func isCompound(_ c: String) -> Bool {
        c.contains { ";&|<>`$()\n\r\\".contains($0) }
    }

    /// `path` está dentro de `cwd` (sem `..` e sem sair por link; aqui só o texto, o link é resolvido por quem chama quando importa).
    static func isInside(path: String, cwd: String) -> Bool {
        guard !cwd.isEmpty, path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return false }
        let base = cwd.hasSuffix("/") ? String(cwd.dropLast()) : cwd
        return path == base || path.hasPrefix(base + "/")
    }
}

/// Regras no disco (`~/.filchr/rules.json`): o app grava, o hook lê. Gravação atômica, então o hook nunca vê meio arquivo.
struct ApprovalRuleStore {
    struct File: Codable, Equatable { var enabled = true; var rules: [ApprovalRule] = [] }

    var url: URL = HookCommand.dir.appendingPathComponent("rules.json")

    func load(now: Date = .now) -> File {
        guard let d = try? Data(contentsOf: url) else { return File() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        var f = (try? dec.decode(File.self, from: d)) ?? File()
        f.rules.removeAll { !$0.isActive(at: now) }
        return f
    }

    func save(_ f: File) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970; enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? enc.encode(f) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    func add(_ r: ApprovalRule) { var f = load(); f.rules.append(r); save(f) }
    func remove(id: String) { var f = load(); f.rules.removeAll { $0.id == id }; save(f) }
    func setEnabled(_ on: Bool) { var f = load(); f.enabled = on; save(f) }

    /// O que o hook usa: nada se o interruptor geral está desligado.
    func activeRules(now: Date = .now) -> [ApprovalRule] { let f = load(now: now); return f.enabled ? f.rules : [] }
}

/// Registro de cada decisão (`~/.filchr/audit.jsonl`): o que foi pedido, o que se decidiu e por quê. Só texto local; nada sai da máquina.
struct ApprovalAudit {
    enum Decision: String { case approved, denied, auto, timeout }
    enum Via: String { case mini, list, hotkey, rule, terminal }

    struct Entry: Equatable {
        var at: Date
        var project: String
        var tool: String
        var detail: String
        var decision: Decision
        var via: Via
        var rule: String?
    }

    var url: URL = HookCommand.dir.appendingPathComponent("audit.jsonl")
    static let maxBytes = 2_000_000

    func append(_ e: Entry) {
        var o: [String: Any] = ["at": e.at.timeIntervalSince1970, "project": e.project, "tool": e.tool,
                                "detail": String(e.detail.prefix(240)), "decision": e.decision.rawValue, "via": e.via.rawValue]
        if let r = e.rule { o["rule"] = r }
        guard var data = try? JSONSerialization.data(withJSONObject: o) else { return }
        data.append(0x0A)
        rotateIfNeeded()
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o600)
        guard fd >= 0 else { return }
        data.withUnsafeBytes { _ = write(fd, $0.baseAddress, data.count) }
        close(fd)
    }

    /// As últimas `limit` entradas, da mais nova para a mais antiga.
    func recent(limit: Int = 50) -> [Entry] {
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [] }
        var out: [Entry] = []
        for line in d.suffix(256_000).split(separator: UInt8(ascii: "\n")).reversed() {
            guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any], let e = Self.entry(o) else { continue }
            out.append(e)
            if out.count >= limit { break }
        }
        return out
    }

    static func entry(_ o: [String: Any]) -> Entry? {
        guard let at = o["at"] as? Double, let d = (o["decision"] as? String).flatMap(Decision.init(rawValue:)),
              let v = (o["via"] as? String).flatMap(Via.init(rawValue:)) else { return nil }
        return Entry(at: Date(timeIntervalSince1970: at), project: o["project"] as? String ?? "", tool: o["tool"] as? String ?? "",
                     detail: o["detail"] as? String ?? "", decision: d, via: v, rule: o["rule"] as? String)
    }

    private func rotateIfNeeded() {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int), size > Self.maxBytes else { return }
        let old = url.appendingPathExtension("1")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: url, to: old)
    }
}
