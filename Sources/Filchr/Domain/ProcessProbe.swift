import Darwin
import Foundation

/// Descobre e confere o processo do Claude Code, para a sessão ficar na lista enquanto ele estiver aberto
/// (mesmo parado esperando o próximo prompt) e sumir quando ele fechar, com ou sem SessionEnd.
enum ProcessProbe {
    /// O binário do Claude Code é instalado como ~/.local/share/claude/versions/<versão>, então o nome do processo
    /// é a versão ("2.1.284"), e não "claude". Por isso o reconhecimento é pelo caminho do executável.
    static func looksLikeClaude(_ pid: Int32) -> Bool {
        if name(of: pid) == "claude" { return true }
        guard let path = executablePath(of: pid) else { return false }
        return path.contains("/claude/versions/") || (path as NSString).lastPathComponent == "claude"
    }

    static func executablePath(of pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    static func name(of pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        return String(cString: buf)
    }

    /// O próprio processo ou um descendente dele. O Claude aberto como `exec claude` TEM o pid do shell do terminal (o shell vira o Claude),
    /// então "dentro do terminal" inclui o caso de ser o mesmo processo.
    static func isSameOrDescendant(_ pid: Int32, of ancestor: Int32) -> Bool {
        guard pid > 1, ancestor > 1 else { return false }
        return pid == ancestor || isDescendant(pid, of: ancestor)
    }

    /// `pid` roda dentro de `ancestor` (filho, neto…)? É assim que um agente é ligado ao terminal onde nasceu, sem adivinhar por pasta.
    static func isDescendant(_ pid: Int32, of ancestor: Int32) -> Bool {
        guard pid > 1, ancestor > 1 else { return false }
        var current = pid
        for _ in 0..<32 {                      // a árvore é rasa; o limite evita ciclo
            guard let p = parent(of: current), p > 0 else { return false }
            if p == ancestor { return true }
            current = p
        }
        return false
    }

    static func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdinfo()
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0 else { return nil }
        return Int32(info.pbi_ppid)
    }

    /// O hook roda como filho do Claude (às vezes por um shell no meio): sobe até achar o processo dele.
    static func claudeAncestor(from start: Int32 = getppid()) -> Int32? {
        var pid = start
        for _ in 0..<8 where pid > 1 {
            if looksLikeClaude(pid) { return pid }
            guard let p = parent(of: pid) else { return nil }
            pid = p
        }
        return nil
    }

    /// Vivo e ainda é o Claude (o pid pode ter sido reaproveitado por outro programa).
    static func isClaudeAlive(_ pid: Int32) -> Bool {
        pid > 1 && looksLikeClaude(pid)
    }
}
