import Foundation

/// O estado do módulo de CI para a tela: o que a aba mostra (carregando, sem login, erro ou o retrato mais recente).
@MainActor
final class CIStore: ObservableObject {
    enum State: Equatable {
        case idle                       // ainda não consultou
        case loading(previous: CISnapshot?)
        case ready(CISnapshot)
        case failed(CIError, previous: CISnapshot?)
    }

    @Published private(set) var state: State = .idle
    /// A área da aba que está à vista (PRs, Pipelines ou Board).
    @Published var area: CIArea = .board
    /// Os dois filtros das faixas de revisão.
    @Published var onlyMyReviews = false
    @Published var showOtherReviews = false
    private let fetch: (_ full: Bool) async throws -> CISnapshot      // `full`: leitura pedida por quem usa (botão, aba aberta): o board também é relido
    private let now: () -> Date
    private var inFlight = false
    private var loop: Task<Void, Never>?
    static let minInterval: TimeInterval = 12         // abaixo do intervalo com o painel à vista (15 s), para uma pequena variação do relógio não pular uma leitura
    static let pollInterval: TimeInterval = 15         // com o notch aberto, o Repos ou o painel do Azure à vista
    static let backgroundInterval: TimeInterval = 30   // nada à vista: só para os avisos (antes 60 s; 2026-11-17)
    /// Chamado a cada leitura bem-sucedida (os avisos nascem daqui).
    var onSnapshot: ((CISnapshot) -> Void)?
    /// O módulo está ligado? Desligado, o laço de consultas não consulta.
    var isEnabled: () -> Bool = { true }
    private(set) var tabVisible = false
    private var visibleCount = 0                        // quantas telas mostram o Azure agora (notch aberto, Repos, barra lateral do app)
    private var lastOpenRefreshAt = Date.distantPast
    static let openRefreshGap: TimeInterval = 15

    init(fetch: @escaping (_ full: Bool) async throws -> CISnapshot, now: @escaping () -> Date = Date.init) {
        self.fetch = fetch; self.now = now
    }

    /// O último retrato bom, mesmo se a consulta de agora falhou (a tela continua mostrando o que sabe, com o aviso).
    var snapshot: CISnapshot? {
        switch state {
        case .ready(let s): return s
        case .loading(let p), .failed(_, let p): return p
        case .idle: return nil
        }
    }

    /// Consulta de novo, no máximo a cada `minInterval` segundos (a não ser com `force`). Uma consulta por vez.
    func refresh(force: Bool = false) async {
        guard !inFlight else { return }
        if !force, let s = snapshot, now().timeIntervalSince(s.fetchedAt) < Self.minInterval, case .ready = state { return }
        inFlight = true
        state = .loading(previous: snapshot)
        defer { inFlight = false }
        do { let snap = try await fetch(force); state = .ready(snap); onSnapshot?(snap) }
        catch let e as CIError { state = .failed(e, previous: snapshot) }
        catch { state = .failed(.network(error.localizedDescription), previous: snapshot) }
    }

    /// A aba abriu ou fechou: aberta, consulta já e a cada minuto; fechada, volta ao ritmo lento.
    func setTabVisible(_ visible: Bool) {
        visibleCount = max(0, visibleCount + (visible ? 1 : -1))          // várias telas podem mostrar o Azure ao mesmo tempo: só volta ao ritmo lento quando todas fecham
        tabVisible = visibleCount > 0
        // Abrir a aba traz tudo atualizado (o board também), no máximo a cada 15 s: passar o mouse de uma aba a outra não pode disparar consultas em série.
        if visible, now().timeIntervalSince(lastOpenRefreshAt) > Self.openRefreshGap { lastOpenRefreshAt = now(); Task { await refresh(force: true) } }
    }

    /// O laço de consultas do app: roda sempre (para os avisos), mais devagar com a aba fechada.
    func startPolling() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.isEnabled() { await self.refresh() }
                try? await Task.sleep(for: .seconds(self.tabVisible ? Self.pollInterval : Self.backgroundInterval))
            }
        }
    }
    func stopPolling() { loop?.cancel(); loop = nil }
}

extension CIStore {
    func selectArea(_ area: CIArea) { self.area = area }
}
