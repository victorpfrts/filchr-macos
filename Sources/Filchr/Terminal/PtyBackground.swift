import Foundation

/// O retrato do ptyd para a tela de Ajustes: os terminais que ficaram rodando sem card no app e se o processo é de uma versão anterior à do app.
struct PtyBackgroundSnapshot: Equatable {
    var running = false                 // há ptyd respondendo
    var background: [PtyProtocol.SessionInfo] = []          // vivos e sem ninguém anexado
    var aliveTotal = 0                  // todos os vivos (os do app e os de segundo plano)
    var stale = false                   // o ptyd roda um código diferente do deste app
    var busy: Set<String> = []          // ids de segundo plano com comando em primeiro plano

    static func make(list: [PtyProtocol.SessionInfo]?, ack: PtyProtocol.Ack?, currentBuild: String, isBusy: (String) -> Bool = { _ in false }) -> PtyBackgroundSnapshot {
        guard let ack, let list else { return PtyBackgroundSnapshot() }
        // De segundo plano é tudo o que está vivo e não está no app: sem ninguém anexado, ou aberto em outro terminal (`Filchr claude`). O "Mostrar" assume a conversa.
        // Um ptyd de versão anterior não diz quem está anexado (`attachedBy` vem vazio): nele vale o critério antigo, "ninguém anexado", senão os terminais que o próprio app tem apareceriam em duplicata.
        let stale = ack.build != currentBuild
        let alive = list.filter { $0.exitCode == nil }, background = alive.filter { stale ? $0.attached == 0 : $0.attachedBy != "app" }
        return PtyBackgroundSnapshot(running: true, background: background, aliveTotal: alive.count, stale: stale, busy: Set(background.map(\.id).filter(isBusy)))
    }
}

/// Estado da seção "Terminais em segundo plano" dos Ajustes. As perguntas ao ptyd (rápidas, mas bloqueantes) rodam fora da thread principal.
@MainActor
final class PtyBackgroundStore: ObservableObject {
    static let shared = PtyBackgroundStore()
    @Published private(set) var snapshot = PtyBackgroundSnapshot()
    var client: () -> PtyClient = { TerminalSession.ptyClient() }
    var currentBuild = PtyBuild.current
    /// Quem traz um terminal de segundo plano para a tela (a casca liga isto ao abrir o app).
    var onShow: ((PtyProtocol.SessionInfo) -> Void)?

    func refresh() async {
        let c = client(), build = currentBuild
        let snap = await Task.detached { PtyBackgroundSnapshot.make(list: c.list(), ack: c.ack(), currentBuild: build, isBusy: { c.status(id: $0)?.busy ?? false }) }.value
        if snap != snapshot { snapshot = snap }
        // Processo antigo e nenhum terminal vivo: nada a perder, ele sai e o próximo terminal sobe um novo (sem aviso).
        if snap.running, snap.stale, snap.aliveTotal == 0 { await Task.detached { c.shutdown(force: false) }.value }
    }

    func show(_ s: PtyProtocol.SessionInfo) { onShow?(s); Task { await refresh() } }

    /// A conversa do ptyd a que um Claude pertence (o processo dele desce do shell da sessão), se ela não está no app. Serve ao "Continuar no Filchr" do card.
    func session(forProcess pid: Int32, isInside: (Int32, Int32) -> Bool = ProcessProbe.isSameOrDescendant) -> PtyProtocol.SessionInfo? {
        pid > 1 ? snapshot.background.first { isInside(pid, $0.pid) } : nil
    }

    func end(_ s: PtyProtocol.SessionInfo) async {
        let c = client()
        await Task.detached { c.kill(id: s.id, forget: true) }.value
        await refresh(untilGone: [s.id])
    }

    func endAllBackground() async {
        let c = client(), ids = snapshot.background.map(\.id)
        await Task.detached { ids.forEach { c.kill(id: $0, forget: true) } }.value
        await refresh(untilGone: Set(ids))
    }

    /// O processo leva um instante para sair depois do SIGHUP: relê até os terminais pedidos sumirem da lista (no máximo ~3 s), para a tela não mostrar um já encerrado.
    private func refresh(untilGone ids: Set<String>) async {
        for _ in 0..<30 {
            await refresh()
            if snapshot.background.allSatisfy({ !ids.contains($0.id) }) { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    /// Reinicia o ptyd com o código novo. Mata os terminais que ele tem (todos), por isso a tela diz quantos antes.
    func restartDaemon() async {
        let c = client()
        await Task.detached { c.shutdown(force: true) }.value
        try? await Task.sleep(for: .milliseconds(600))
        await refresh()
    }
}
