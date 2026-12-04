import Foundation

/// Letra da faixa atual: lê do disco, senão busca uma vez, e avisa a interface.
@MainActor
final class LyricsStore: ObservableObject {
    enum State: Equatable {
        case idle                 // função desligada ou sem faixa
        case loading
        case ready(Lyrics)
        case unavailable          // a base não tem, ou a busca falhou
    }

    @Published private(set) var state: State = .idle

    private let provider: LyricsProvider
    private let cache: LyricsCache
    private let now: () -> Date
    private var currentID: String?
    private var retryAt: Date?
    static let retryDelay: TimeInterval = 60

    init(provider: LyricsProvider, cache: LyricsCache, now: @escaping () -> Date = { .now }) {
        self.provider = provider; self.cache = cache; self.now = now
    }

    /// Chamado a cada leitura do player; só faz algo quando a faixa muda (ou quando uma busca que falhou pode ser repetida).
    func load(for track: Track?) {
        guard let track else { clear(); return }
        if track.id == currentID {
            guard state == .unavailable, let at = retryAt, now() >= at else { return }
        }
        currentID = track.id
        retryAt = nil
        switch cache.get(track.id) {
        case .found(let l)?: state = .ready(l); return
        case .notFound?: state = .unavailable; return
        case nil: break
        }
        state = .loading
        Task {
            let result = await provider.fetch(for: track)
            guard currentID == track.id else { return }        // a faixa mudou enquanto buscava
            cache.put(track.id, result)
            switch result {
            case .found(let l): state = .ready(l)
            case .notFound: state = .unavailable
            case .failed: state = .unavailable; retryAt = now().addingTimeInterval(Self.retryDelay)
            }
        }
    }

    func clear() {
        currentID = nil; retryAt = nil
        if state != .idle { state = .idle }
    }

    var lyrics: Lyrics? { if case .ready(let l) = state { return l }; return nil }
}
