import XCTest
import SwiftUI
@testable import Filchr

@MainActor
final class SpotifyGlyphTests: XCTestCase {
    private func playing(_ state: PlaybackState) -> NowPlaying {
        NowPlaying(track: Track(id: "1", title: "t", artist: "a", album: "b", duration: 100), state: state, position: 0, volume: 50, shuffling: false, repeating: false)
    }

    func testTheMusicTabShowsBarsOnlyWhilePlayingAndTheSpotifyIconOtherwise() {
        XCTAssertEqual(MusicTabIcon.kind(for: nil), .spotify, "nada aberto")
        XCTAssertEqual(MusicTabIcon.kind(for: playing(.paused)), .spotify, "em pausa")
        XCTAssertEqual(MusicTabIcon.kind(for: playing(.playing)), .bars)
    }

    /// Com SNAPSHOT_DIR grava o ícone grande e no tamanho da aba.
    func testRenderGlyph() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let view = HStack(spacing: 24) { SpotifyGlyph(size: 96); SpotifyGlyph(size: 14); Image(systemName: "folder").font(.system(size: 12)); SpotifyGlyph(size: 14).foregroundStyle(.white.opacity(0.55)) }
            .foregroundStyle(.white).padding(20).background(Color(white: 0.15)).environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view); r.scale = 3
        try r.nsImage.flatMap { NSBitmapImageRep(data: $0.tiffRepresentation!)?.representation(using: .png, properties: [:]) }?.write(to: URL(fileURLWithPath: "\(dir)/spotify-glyph.png"))
    }
}
