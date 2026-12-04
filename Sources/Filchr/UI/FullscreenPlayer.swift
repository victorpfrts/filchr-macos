import SwiftUI

/// A música no topo da tela cheia: o verso atual (e o próximo, apagado) à esquerda, capa, título e controles ao centro e a barra de progresso embaixo.
/// Sem letra para a faixa (ou com a letra desligada), a coluna do verso some e sobram capa, título, controles e progresso.
struct FullscreenPlayer: View {
    @ObservedObject var music: MusicStore
    @Environment(\.layout) private var layout
    static let verseWidth: CGFloat = 230
    static let playerWidth: CGFloat = 330

    var body: some View {
        if music.hasMusic, let now = music.nowPlaying {
            HStack(alignment: .center, spacing: 16) {
                verse
                VStack(spacing: 5) {
                    HStack(spacing: 10) {
                        cover
                        VStack(alignment: .leading, spacing: 1) {
                            Text(now.track.title).font(.system(size: Typo.title, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                            Text(now.track.artist).font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.secondary)).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        MusicControls(music: music, now: now)
                    }
                    ProgressLine(now: now, fill: music.color(.progress, settings: layout.settings), hoverFill: music.hoverAccent(settings: layout.settings)) { music.seek(toFraction: $0) }
                }
                .frame(width: Self.playerWidth)
            }
            .padding(.vertical, 2)
            .animation(.easeInOut(duration: 0.3), value: music.artwork?.url)
        }
    }

    private var cover: some View {
        Group {
            if let img = music.artwork?.image { Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fill) } else { Color.white.opacity(0.14) }
        }
        .frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: Radius.control))
    }

    @ViewBuilder private var verse: some View {
        if music.lyricsEnabled, let lyrics = music.lyrics.lyrics {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let w = lyrics.window(at: music.position(at: ctx.date))
                VStack(alignment: .trailing, spacing: 2) {
                    Text(w.current ?? " ").font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(.white.opacity(Ink.primary)).lineLimit(2)
                    Text(w.next ?? " ").font(.system(size: Typo.meta)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
                }
                .multilineTextAlignment(.trailing).frame(width: Self.verseWidth, alignment: .trailing)
                .contentTransition(.opacity).animation(.easeOut(duration: 0.25), value: w.current)
            }
        }
    }
}
