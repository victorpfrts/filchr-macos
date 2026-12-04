import SwiftUI

extension RGB {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b) }
}

/// Barras de som: 4 barras finas assentadas na base, que sobem até metade da altura. Paradas e baixas quando pausado.
struct PlayingBars: View {
    var color: Color
    var playing: Bool
    var height: CGFloat = 20
    var barWidth: CGFloat = 2.5
    var count = 4
    var low = 0.14
    var high = 0.5
    private let speeds: [Double] = [5.1, 6.7, 4.3, 7.4]
    private let phases: [Double] = [0, 1.7, 3.1, 4.6]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(0..<count, id: \.self) { i in
                    let wave = playing ? 0.5 + 0.5 * sin(t * speeds[i % 4] + phases[i % 4]) : 0
                    UnevenRoundedRectangle(topLeadingRadius: 1, topTrailingRadius: 1)
                        .fill(color)
                        .frame(width: barWidth, height: height * (low + (high - low) * wave))
                }
            }
            .frame(height: height, alignment: .bottom)
        }
    }
}

/// Capa do álbum (20 pt) escurecida, com as barras de som por cima, coladas na base. Vai na asa direita da pílula fechada.
struct MusicBadge: View {
    let now: NowPlaying
    let artwork: Artwork?
    let barColor: Color
    var size: CGFloat = 20
    var tooltip = true          // a barra de abas já tem o dela, e o tooltip do macOS reseta o cursor enquanto aparece

    var body: some View {
        ZStack(alignment: .bottom) {
            cover
            Color.black.opacity(0.5)
            PlayingBars(color: barColor, playing: now.isPlaying, height: size)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Radius.control))
        .help(tooltip ? "\(now.track.title) · \(now.track.artist)" : "")
    }

    @ViewBuilder private var cover: some View {
        if let img = artwork?.image {
            Image(nsImage: img).resizable().interpolation(.medium).aspectRatio(contentMode: .fill)
        } else {
            Color.white.opacity(0.14)
        }
    }
}

/// Asa direita da pílula fechada: música tocando no lugar da porcentagem (nos modos com música); senão, a porcentagem de sempre.
struct RightWing: View {
    let usage: Double?
    @ObservedObject var music: MusicStore
    @Environment(\.layout) private var layout
    var body: some View {
        if music.showsMusic, let now = music.nowPlaying {
            MusicBadge(now: now, artwork: music.artwork, barColor: music.color(.bars, playing: now.isPlaying, settings: layout.settings))
        } else { UsageBadge(value: usage) }
    }
}
