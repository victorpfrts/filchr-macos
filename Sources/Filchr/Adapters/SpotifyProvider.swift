import AppKit

/// Adapter do Spotify instalado no Mac, via AppleScript. Sem login, sem chave de API, tudo local.
/// Nunca abre o Spotify: se ele não está rodando, `snapshot()` devolve nil sem tocar nele.
/// Os scripts rodam na thread principal, com limite de 2 s, para um Spotify travado não congelar a pílula.
struct SpotifyProvider: MusicProvider {
    static let bundleID = "com.spotify.client"
    /// Separador de campos (unit separator): não aparece em títulos.
    static let separator = "\u{1F}"

    var isRunning: @Sendable () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: SpotifyProvider.bundleID).isEmpty }
    /// Executa um script e devolve o texto do resultado; nil se falhou (sem permissão, app travado…).
    var run: @Sendable (String) -> String? = SpotifyProvider.runAppleScript

    // MARK: leitura

    static let readScript = """
    tell application "Spotify"
        if player state is stopped then return "stopped"
        set t to current track
        set s to (ASCII character 31)
        return (player state as text) & s & (id of t) & s & (name of t) & s & (artist of t) & s & (album of t) & s & (duration of t as text) & s & (player position as text) & s & (sound volume as text) & s & (shuffling as text) & s & (repeating as text) & s & (artwork url of t)
    end tell
    """

    func snapshot() -> NowPlaying? {
        guard isRunning(), let raw = run(Self.readScript) else { return nil }
        return Self.parse(raw)
    }

    /// Lê a resposta do script. Pura, por isso testável sem o Spotify.
    /// Cuida de duas manias do Spotify/AppleScript: a duração vem em milissegundos e os decimais seguem o idioma do Mac ("96,19").
    static func parse(_ raw: String) -> NowPlaying? {
        let f = raw.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: separator)
        guard f.count >= 11, let state = PlaybackState(rawValue: f[0]) else { return nil }
        guard let duration = number(f[5]), let position = number(f[6]), let volume = number(f[7]) else { return nil }
        let track = Track(
            id: f[1], title: f[2], artist: f[3], album: f[4],
            duration: duration >= 10_000 ? duration / 1000 : duration,
            artworkURL: URL(string: f[10]))
        return NowPlaying(track: track, state: state, position: max(position, 0),
                          volume: min(max(Int(volume), 0), 100), shuffling: f[8] == "true", repeating: f[9] == "true")
    }

    private static func number(_ s: String) -> Double? {
        Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    // MARK: comandos (só com o Spotify aberto, para nunca iniciá-lo)

    func playPause() { command("playpause") }
    func next() { command("next track") }
    func previous() { command("previous track") }
    func setVolume(_ percent: Int) { command("set sound volume to \(min(max(percent, 0), 100))") }
    func setShuffling(_ on: Bool) { command("set shuffling to \(on)") }
    func setRepeating(_ on: Bool) { command("set repeating to \(on)") }
    func seek(to seconds: TimeInterval) { command("set player position to \(String(format: "%.1f", max(seconds, 0)))") }

    private func command(_ body: String) {
        guard isRunning() else { return }
        _ = run("tell application \"Spotify\" to \(body)")
    }

    // MARK: execução

    static func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: "with timeout of 2 seconds\n\(source)\nend timeout") else { return nil }
        let result = script.executeAndReturnError(&error)
        return error == nil ? (result.stringValue ?? "") : nil
    }
}
