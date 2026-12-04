import Foundation

struct LyricLine: Equatable, Codable {
    var time: TimeInterval
    var text: String
}

/// Letra com o tempo de cada verso, em ordem.
struct Lyrics: Equatable, Codable {
    var lines: [LyricLine]

    /// Índice do verso que está sendo cantado em `t` (o último cujo tempo já passou). nil antes do primeiro verso.
    func index(at t: TimeInterval) -> Int? {
        var lo = 0, hi = lines.count
        while lo < hi {                                  // busca binária: primeiro verso com tempo > t
            let mid = (lo + hi) / 2
            if lines[mid].time <= t { lo = mid + 1 } else { hi = mid }
        }
        return lo == 0 ? nil : lo - 1
    }

    struct Window: Equatable {
        var index: Int?
        var previous: String?
        var current: String?
        var next: String?
    }

    /// Verso anterior, atual e próximo. Versos vazios (pausa instrumental) viram nil.
    func window(at t: TimeInterval) -> Window {
        func text(_ i: Int) -> String? { lines.indices.contains(i) && !lines[i].text.isEmpty ? lines[i].text : nil }
        guard let i = index(at: t) else { return Window(index: nil, previous: nil, current: nil, next: text(0)) }
        return Window(index: i, previous: text(i - 1), current: text(i), next: text(i + 1))
    }
}

/// Lê o formato LRC: "[mm:ss.xx] texto". Aceita vários tempos na mesma linha, a marca [offset:] e ignora
/// as de metadados ([ar:], [ti:]…) e as marcas por palavra (<mm:ss.xx>).
enum LRC {
    private static let stamp = try! NSRegularExpression(pattern: #"\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
    private static let wordStamp = try! NSRegularExpression(pattern: #"<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>"#)
    private static let offsetTag = try! NSRegularExpression(pattern: #"^\s*\[offset:\s*([+-]?\d+)\s*\]"#, options: .caseInsensitive)

    static func parse(_ text: String) -> [LyricLine] {
        var out: [LyricLine] = []
        var offset: TimeInterval = 0
        for raw in text.components(separatedBy: .newlines) {
            let line = raw as NSString
            let whole = NSRange(location: 0, length: line.length)
            if let m = offsetTag.firstMatch(in: raw, range: whole), let ms = Double(line.substring(with: m.range(at: 1))) {
                offset = ms / 1000; continue
            }
            let stamps = stamp.matches(in: raw, range: whole)
            guard let last = stamps.last, stamps.first?.range.location == 0 else { continue }   // sem tempo no começo: metadado ou lixo
            var body = line.substring(from: last.range.location + last.range.length)
            body = wordStamp.stringByReplacingMatches(in: body, range: NSRange(location: 0, length: (body as NSString).length), withTemplate: "")
            body = body.trimmingCharacters(in: .whitespaces)
            for m in stamps {
                let min = Double(line.substring(with: m.range(at: 1))) ?? 0
                let sec = Double(line.substring(with: m.range(at: 2))) ?? 0
                var frac = 0.0
                if m.range(at: 3).location != NSNotFound {
                    let f = line.substring(with: m.range(at: 3))
                    frac = (Double(f) ?? 0) / pow(10, Double(f.count))
                }
                out.append(LyricLine(time: max(min * 60 + sec + frac - offset, 0), text: body))
            }
        }
        return out.enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }
}

enum LyricsResult: Equatable {
    case found(Lyrics)
    case notFound
    case failed          // sem rede ou serviço fora do ar: vale tentar de novo depois
}

/// Porta: quem sabe buscar a letra de uma faixa (LRCLIB hoje; um serviço licenciado, se o app for vendido).
protocol LyricsProvider {
    func fetch(for track: Track) async -> LyricsResult
}

/// O que a faixa do rodapé mostra (ADR 2026-11-24): o verso que está sendo cantado, ou o título e o artista.
/// O verso só aparece com a letra ligada e pronta, a música tocando e um verso em curso; do contrário (sem letra, carregando, instrumental,
/// pausada, antes do primeiro verso) volta o título, e a faixa nunca reserva espaço vazio.
enum FooterLine: Equatable {
    case track(title: String, artist: String)
    case verse(String)

    static func make(title: String, artist: String, isPlaying: Bool, lyricsEnabled: Bool, lyrics: Lyrics?, position: TimeInterval) -> FooterLine {
        if lyricsEnabled, isPlaying, let verse = lyrics?.window(at: position).current { return .verse(verse) }
        return .track(title: title, artist: artist)
    }
}
