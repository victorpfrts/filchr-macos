import AppKit

/// Ajuda de desenvolvimento: fala com o Spotify sem abrir a pílula.
///   Filchr music                 mostra o que toca
///   Filchr music playpause|next|prev
///   Filchr music volume 40
///   Filchr music lyrics          busca a letra da faixa atual e mostra o verso de agora
enum MusicCommand {
    static func run(args: [String]) -> Never {
        let spotify = SpotifyProvider()
        switch args.first {
        case "playpause": spotify.playPause()
        case "next": spotify.next()
        case "prev": spotify.previous()
        case "volume": if let v = args.dropFirst().first.flatMap({ Int($0) }) { spotify.setVolume(v) }
        default: break
        }
        if let n = spotify.snapshot() {
            print("\(n.isPlaying ? "▶︎" : "❚❚") \(n.track.title) — \(n.track.artist) (\(n.track.album))")
            print(String(format: "%.0f / %.0f s · volume %d · aleatório %@ · repetir %@", n.position, n.track.duration, n.volume, n.shuffling ? "sim" : "não", n.repeating ? "sim" : "não"))
            print("capa: \(n.track.artworkURL?.absoluteString ?? "-")")
            if args.first == "lyrics" {
                var result = LyricsResult.failed
                let done = DispatchSemaphore(value: 0)
                Task { result = await LRCLibProvider().fetch(for: n.track); done.signal() }
                done.wait()
                switch result {
                case .found(let l):
                    let w = l.window(at: n.position)
                    print("letra: \(l.lines.count) versos · agora: \(w.current ?? "(pausa)") · próximo: \(w.next ?? "-")")
                case .notFound: print("letra: não encontrada")
                case .failed: print("letra: falha na busca (sem rede?)")
                }
            }
        } else {
            print("Sem música (Spotify fechado, parado ou sem permissão de Automação).")
        }
        exit(0)
    }
}
