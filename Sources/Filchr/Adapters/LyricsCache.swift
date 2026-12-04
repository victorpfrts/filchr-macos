import Foundation

/// Guarda em disco o resultado de cada faixa, para nunca buscar duas vezes. Também guarda "não achei",
/// por um tempo, para não insistir todo dia numa música que a base não tem.
struct LyricsCache {
    var dir: URL
    var now: () -> Date = { .now }
    static let notFoundTTL: TimeInterval = 7 * 24 * 3600

    private struct Record: Codable {
        var lyrics: Lyrics?          // nil = a base não tem
        var savedAt: Date
    }

    enum Hit: Equatable { case found(Lyrics), notFound }

    func get(_ trackID: String) -> Hit? {
        guard let data = try? Data(contentsOf: file(trackID)), let r = try? Self.decoder.decode(Record.self, from: data) else { return nil }
        if let l = r.lyrics { return .found(l) }
        return now().timeIntervalSince(r.savedAt) < Self.notFoundTTL ? .notFound : nil
    }

    func put(_ trackID: String, _ result: LyricsResult) {
        let lyrics: Lyrics?
        switch result {
        case .found(let l): lyrics = l
        case .notFound: lyrics = nil
        case .failed: return                              // falha de rede não é resposta: não guarda
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(Record(lyrics: lyrics, savedAt: now())) { try? data.write(to: file(trackID), options: .atomic) }
    }

    /// O id vira nome de arquivo: só letras, números, "-" e "_" (nada de "/" ou "..").
    func file(_ trackID: String) -> URL {
        let safe = String(trackID.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" })
        return dir.appendingPathComponent(String(safe.prefix(120)) + ".json")
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
}
