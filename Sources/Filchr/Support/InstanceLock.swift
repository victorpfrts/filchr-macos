import Foundation
import Darwin

/// O arquivo `instance.pid` impede duas cópias do Filchr. Um pid guardado só vale se ainda for um Filchr: depois de um reinício (ou de um desligamento
/// forçado) o arquivo sobra, e o macOS reaproveita o número por outro processo. Contar só com `kill(pid, 0)` fazia o app se recusar a abrir no login
/// porque o pid antigo agora era de outro processo (o `corespeechd`, no caso que mostrou o problema).
enum InstanceLock {
    static var url: URL { HookCommand.dir.appendingPathComponent("instance.pid") }

    /// O caminho do executável de um pid, ou nil se o processo não existe.
    static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4_096)
        let n = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return n > 0 ? String(cString: buffer) : nil
    }

    /// Puro: este caminho é o de um Filchr (o app empacotado ou o binário solto)? Um executável chamado "Filchr" basta; o nome é o que muda de dono no reaproveitamento.
    static func isFilchrExecutable(_ path: String?) -> Bool {
        guard let path else { return false }
        return (path as NSString).lastPathComponent == "Filchr"
    }

    static func isFilchrAlive(_ pid: Int32, pathOf: (Int32) -> String? = executablePath(of:)) -> Bool {
        pid > 1 && isFilchrExecutable(pathOf(pid))
    }

    static func release() {
        guard let s = try? String(contentsOf: url, encoding: .utf8), Int32(s.trimmingCharacters(in: .whitespacesAndNewlines)) == getpid() else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
