import XCTest
@testable import Filchr

/// A música no rodapé do terminal e a letra na faixa (ADR 2026-11-24).
final class FooterMusicTests: XCTestCase {
    let lyrics = Lyrics(lines: [LyricLine(time: 10, text: "Primeiro verso"), LyricLine(time: 20, text: ""), LyricLine(time: 30, text: "Terceiro verso")])

    private func line(playing: Bool = true, enabled: Bool = true, lyrics: Lyrics?, at t: TimeInterval) -> FooterLine {
        FooterLine.make(title: "The Summoning", artist: "Sleep Token", isPlaying: playing, lyricsEnabled: enabled, lyrics: lyrics, position: t)
    }

    func testTheVerseTakesThePlaceOfTheTitleWhileItPlaysWithLyricsOn() {
        XCTAssertEqual(line(lyrics: lyrics, at: 12), .verse("Primeiro verso"))
        XCTAssertEqual(line(lyrics: lyrics, at: 35), .verse("Terceiro verso"))
    }

    func testTheTitleComesBackWheneverThereIsNoVerseToShow() {
        let title = FooterLine.track(title: "The Summoning", artist: "Sleep Token")
        XCTAssertNotEqual(line(lyrics: lyrics, at: 12), title)
        XCTAssertEqual(line(playing: false, lyrics: lyrics, at: 12), title, "pausada")
        XCTAssertEqual(line(enabled: false, lyrics: lyrics, at: 12), title, "letra desligada")
        XCTAssertEqual(line(lyrics: nil, at: 12), title, "sem letra, ou ainda carregando")
        XCTAssertEqual(line(lyrics: lyrics, at: 3), title, "antes do primeiro verso")
        XCTAssertEqual(line(lyrics: lyrics, at: 25), title, "pausa instrumental (verso vazio)")
    }

    func testTheTerminalFooterGrowsOnlyForMusic() {
        let layout = NotchLayout(); let notch = NotchMetrics(width: 190, height: 32)
        let plain = layout.size(.expanded, notch: notch, sessions: [], extras: ListExtras(terminal: true))
        var withMusic = ListExtras(terminal: true); withMusic.footerMusic = true
        var withUsage = ListExtras(terminal: true); withUsage.usage = true
        let m = layout.size(.expanded, notch: notch, sessions: [], extras: withMusic)
        XCTAssertEqual(m.height, plain.height + NotchLayout.usageFooter, "a linha do rodapé aparece")
        XCTAssertEqual(m.height, layout.size(.expanded, notch: notch, sessions: [], extras: withUsage).height, "e é a mesma do uso: música e uso dividem a linha")
        var both = withMusic; both.usage = true
        XCTAssertEqual(layout.size(.expanded, notch: notch, sessions: [], extras: both).height, m.height, "os dois juntos não somam altura")
    }
}
