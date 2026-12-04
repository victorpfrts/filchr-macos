import Foundation

/// `Filchr cicheck`: roda a consulta real (com o seu `az login`) e imprime só contagens e tempos, sem títulos nem nomes.
/// Serve para confirmar o fluxo de ponta a ponta sem abrir a interface.
@MainActor
enum CICheck {
    static func run() {
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let started = Date()
            do {
                guard let org = await CIConfig.azureOrganization() else { print("sem organização (configure nos Ajustes ou rode az devops configure)"); done.signal(); return }
                let snap = try await AzureDevOpsClient(org: org, tokens: AzCliTokenProvider()).snapshot(board: BoardLoader(), boardSettings: BoardSettings(Preferences.shared.settings))
                let waiting = snap.reviewsWaitingForMe
                print("organização: \(org)")
                print("meus PRs: \(snap.myPullRequests.count) | revisões onde sou revisor: \(snap.reviewRequests.count) | esperando meu voto: \(waiting.count) (obrigatório: \(waiting.filter(\.iAmRequired).count))")
                print("execuções minhas recentes: \(snap.myRuns.count) | falhas: \(snap.myRuns.filter { $0.state == .failed }.count) | em andamento: \(snap.myRuns.filter { $0.state == .running }.count)")
                print("meus PRs com última atividade lida: \(snap.myPullRequests.filter { $0.lastActivityAt != nil }.count)/\(snap.myPullRequests.count) · ordem por atividade: \(zip(snap.myPullRequests, snap.myPullRequests.dropFirst()).allSatisfy { $0.activityAt >= $1.activityAt })")
                print("conversas abertas nos meus PRs: \(snap.myPullRequests.map(\.openComments)) | aprovações de ambiente pendentes: \(snap.pendingApprovals.count)")
                var tracker = CIAlertTracker()
                tracker.ingest(snap, settings: CIAlertSettings(), now: Date())
                print("avisos depois da primeira leitura (deve ser só o que já pede ação, como aprovações): \(tracker.visible(now: Date()).count)")
                if let b = snap.board {
                    let now = Date()
                    print("board · no meu nome: \(b.myItems.count) (estados: \(Dictionary(grouping: b.myItems, by: \.state).mapValues(\.count)))")
                    print("board · em \(BoardSettings(Preferences.shared.settings).reviewState): \(b.reviewItems.count) | com PR aberto: \(b.reviewItems.filter { !$0.linkedPRs.isEmpty }.count) | sem PR: \(b.reviewItems.filter { $0.linkedPRCount == 0 }.count)")
                    print("board · itens que eu preciso revisar (PR com meu voto pendente): \(b.reviewItems.filter(\.needsMyReview).count) | PRs pendentes meus nesses itens: \(b.reviewItems.flatMap(\.linkedPRs).filter(\.waitsForMyReview).count) | builds lidos: \(b.reviewItems.reduce(0) { $0 + $1.latestBuilds.count })")
                    print("board · dias parados em revisão: \(b.reviewItems.map { $0.daysInState(now: now) }.sorted())")
                } else { print("board: indisponível") }
                print("CI dos meus PRs (verificações que bloqueiam): \(snap.myPullRequests.map { "\($0.number):\($0.checksState)" })")
                print("selos dos meus PRs: \(snap.myPullRequests.map { CIPresentation.myPullRequestBadge($0).text })")
                print(String(format: "tempo total: %.1f s", Date().timeIntervalSince(started)))
            } catch let e as CIError { print("erro: \(e.message)") }
            catch { print("erro: \(error)") }
            done.signal()
        }
        while done.wait(timeout: .now() + 0.05) == .timedOut { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        exit(0)
    }
}
