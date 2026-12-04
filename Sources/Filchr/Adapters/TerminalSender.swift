import Foundation

/// Envia texto para a aba do terminal onde a sessão roda. Hoje só o Orca tem API para isso
/// (`orca terminal send`); em outros terminais o campo de texto fica desligado.
enum TerminalSender {
    static let cli = TerminalOpener.orcaCLI
    static let maxLength = 2000

    enum Failure: Error, Equatable { case unavailable, empty, rejected, unconfirmed }

    static func canSend(_ s: AgentSession) -> Bool {
        TerminalOpener.isSafeToken(s.orcaHandle) && FileManager.default.isExecutableFile(atPath: cli)
    }

    /// Uma linha só e sem caracteres de controle: um texto colado com quebras ou ESC viraria vários
    /// comandos (ou teclas) dentro do terminal.
    static func sanitize(_ raw: String) -> String? {
        let cleaned = String(raw.unicodeScalars.map { $0.value < 32 || $0.value == 127 ? " " : Character($0) })
        let t = cleaned.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(maxLength))
    }

    static func send(_ raw: String, to s: AgentSession) async -> Result<Void, Failure> {
        guard canSend(s) else { return .failure(.unavailable) }
        guard let text = sanitize(raw) else { return .failure(.empty) }
        return await deliver(["terminal", "send", "--terminal", s.orcaHandle, "--text", text, "--enter", "--json"])
    }

    /// Interromper a resposta em andamento: o Claude Code usa a tecla Esc (1 byte, 0x1B).
    static func interrupt(_ s: AgentSession) async -> Result<Void, Failure> {
        guard canSend(s) else { return .failure(.unavailable) }
        return await deliver(["terminal", "send", "--terminal", s.orcaHandle, "--text", "\u{1B}", "--json"])
    }

    /// Título da aba, para mostrar ao usuário para onde o texto vai.
    static func title(of s: AgentSession) async -> String? {
        guard canSend(s) else { return nil }
        let (ok, data) = await run(["terminal", "show", "--terminal", s.orcaHandle, "--json"])
        guard ok, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let r = o["result"] as? [String: Any] else { return nil }
        return ((r["terminal"] as? [String: Any]) ?? r)["title"] as? String
    }

    private static func deliver(_ args: [String]) async -> Result<Void, Failure> {
        let (ok, data) = await run(args)
        guard ok, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], o["ok"] as? Bool == true,
              let send = (o["result"] as? [String: Any])?["send"] as? [String: Any], send["accepted"] as? Bool == true
        else { return .failure(.rejected) }
        return .success(())
    }

    /// Roda o CLI fora da thread principal, com limite de 10 s.
    private static func run(_ args: [String]) async -> (Bool, Data) {
        await withCheckedContinuation { cont in
            let p = Process(), out = Pipe()
            p.executableURL = URL(fileURLWithPath: cli)
            p.arguments = args
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            p.terminationHandler = { proc in
                cont.resume(returning: (proc.terminationStatus == 0, out.fileHandleForReading.readDataToEndOfFile()))
            }
            do { try p.run() } catch { cont.resume(returning: (false, Data())); return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { if p.isRunning { p.terminate() } }
        }
    }
}
