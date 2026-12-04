import Foundation

/// Adapter do LRCLIB (lrclib.net): base gratuita e comunitária de letras com tempo por verso. Sem chave.
/// Envia título, artista, álbum e duração da faixa. Nada mais.
struct LRCLibProvider: LyricsProvider {
    static let base = "https://lrclib.net/api"
    /// A duração da versão que o Spotify toca nem sempre bate com a da base; até aqui ainda é a mesma gravação.
    static let durationTolerance: TimeInterval = 3

    /// Devolve (corpo, código HTTP), ou nil se a rede falhou.
    var fetch: (URL) async -> (Data, Int)? = LRCLibProvider.download

    static func download(_ url: URL) async -> (Data, Int)? {
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.setValue("Filchr/0.1 (https://github.com/filchr)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse else { return nil }
        return (data, http.statusCode)
    }

    struct Entry: Decodable {
        var trackName: String?
        var artistName: String?
        var albumName: String?
        var duration: Double?
        var instrumental: Bool?
        var syncedLyrics: String?
    }

    // MARK: URLs

    static func getURL(for t: Track) -> URL? {
        url("get", [("artist_name", t.artist), ("track_name", t.title), ("album_name", t.album), ("duration", String(Int(t.duration.rounded())))])
    }
    static func searchURL(for t: Track) -> URL? {
        url("search", [("track_name", t.title), ("artist_name", t.artist)])
    }
    private static func url(_ path: String, _ items: [(String, String)]) -> URL? {
        var c = URLComponents(string: "\(base)/\(path)")
        c?.queryItems = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        return c?.url
    }

    // MARK: busca

    func fetch(for track: Track) async -> LyricsResult {
        guard !track.title.isEmpty, let get = Self.getURL(for: track) else { return .notFound }
        guard let (data, status) = await fetch(get) else { return .failed }
        switch status {
        case 200:
            if let e = try? JSONDecoder().decode(Entry.self, from: data), let l = Self.lyrics(from: e) { return .found(l) }
            return await search(track)      // achou a faixa, mas sem letra com tempo: outra versão pode ter
        case 404: return await search(track)
        default: return .failed
        }
    }

    private func search(_ track: Track) async -> LyricsResult {
        guard let url = Self.searchURL(for: track) else { return .notFound }
        guard let (data, status) = await fetch(url) else { return .failed }
        guard status == 200 else { return status == 404 ? .notFound : .failed }
        guard let entries = try? JSONDecoder().decode([Entry].self, from: data) else { return .failed }
        return Self.best(entries, for: track).flatMap(Self.lyrics(from:)).map(LyricsResult.found) ?? .notFound
    }

    static func lyrics(from e: Entry) -> Lyrics? {
        guard e.instrumental != true, let s = e.syncedLyrics, !s.isEmpty else { return nil }
        let lines = LRC.parse(s)
        return lines.contains { !$0.text.isEmpty } ? Lyrics(lines: lines) : nil
    }

    /// Entre os resultados da busca: com letra com tempo, não instrumental, duração próxima; o mais próximo ganha, e o álbum desempata.
    static func best(_ entries: [Entry], for t: Track) -> Entry? {
        entries
            .filter { $0.instrumental != true && !($0.syncedLyrics ?? "").isEmpty }
            .compactMap { e -> (Entry, Double)? in
                guard let d = e.duration, abs(d - t.duration) <= durationTolerance else { return nil }
                return (e, abs(d - t.duration))
            }
            .min { a, b in
                if a.1 != b.1 { return a.1 < b.1 }
                return (a.0.albumName == t.album) && !(b.0.albumName == t.album)
            }?.0
    }
}
