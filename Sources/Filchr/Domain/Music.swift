import Foundation

/// A faixa que está no player. `id` é estável entre leituras (usado para cache de capa, cor e letra).
struct Track: Equatable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var artworkURL: URL?
}

enum PlaybackState: String, Equatable { case playing, paused }

/// Retrato do player num instante. `nil` fora daqui significa "sem música" (player fechado ou parado).
struct NowPlaying: Equatable {
    var track: Track
    var state: PlaybackState
    var position: TimeInterval
    var volume: Int              // 0...100, volume do próprio player (não o do sistema)
    var shuffling: Bool
    var repeating: Bool

    var isPlaying: Bool { state == .playing }
    /// 0...1, para a barra de progresso.
    var progress: Double { track.duration > 0 ? min(max(position / track.duration, 0), 1) : 0 }
}

/// Porta do domínio: qualquer player (Spotify hoje, Apple Music amanhã) que sabe dizer o que toca e receber comandos.
protocol MusicProvider: Sendable {
    func snapshot() -> NowPlaying?
    func playPause()
    func next()
    func previous()
    func setVolume(_ percent: Int)
    func setShuffling(_ on: Bool)
    func setRepeating(_ on: Bool)
    func seek(to seconds: TimeInterval)
}

/// O que a lista aberta e a pílula fechada mostram: só Claude (como sempre), Claude com música, ou só música.
enum ViewMode: String, CaseIterable, Equatable {
    case claude, mesclado, spotify
    var title: String {
        switch self { case .claude: return "Agentes"; case .mesclado: return "Agora"; case .spotify: return "Música" }
    }
}

/// Faixas extras da lista aberta por causa dos módulos (barra de abas, faixa do player, painel de notas). Entram no cálculo do tamanho da pílula.
struct ListExtras: Equatable {
    var tabs = false
    var strip = false      // aba Mesclado: faixa do player no rodapé, sessões continuam
    var player = false     // aba Spotify: o player ocupa a lista, sem sessões
    var banner = false     // aba Spotify com pedido do Claude esperando: aviso no topo
    var lyrics = false     // aba Spotify com a letra ligada: espaço dos três versos (fixo, haja letra ou não)
    var notes = false      // aba Notas: o painel de notas ocupa o lugar da lista
    var projects = false   // aba Projetos: o painel de projetos ocupa o lugar da lista
    var ticker = false     // faixa de notícias sob a pílula fechada (uma frase de CI/board por vez)
    var ci = false         // aba PRs e CI: o painel de PRs e pipelines ocupa o lugar da lista
    var panelHeight: CGFloat?   // altura que o painel (Projetos, Notas) pede pelo conteúdo; nil = a altura máxima de sempre
    var history: CGFloat = 0   // lista de Agentes com o bloco "Recentes" (conversas antigas): a altura que ele ocupa, com o respiro de cima; 0 = sem bloco
    var usage = false      // rodapé com o uso do Claude (uma linha) na pílula aberta
    var footerMusic = false   // terminal à vista com música: a mesma linha do rodapé leva a música à esquerda (ADR 2026-11-24)
    var terminal = false   // um terminal aberto: ele ocupa a pílula toda, num tamanho próprio
    var terminals = false  // notch novo, aba Terminais: a lista dos terminais abertos ocupa o lugar da lista
    var thinStrip = false  // notch novo: a faixa de música é a fina (uma linha, ⏸ e ⏭), não o cartão do player
    var unified = false    // notch em tela única (ADR 2026-11-16, revisão): Agora, Azure no seu nome e "Abrir", sem abas; a altura vem em `panelHeight`
    static let none = ListExtras()
}

/// Player que nunca toca nada: a interface funciona igual sem música.
struct NoMusicProvider: MusicProvider {
    func snapshot() -> NowPlaying? { nil }
    func playPause() {}
    func next() {}
    func previous() {}
    func setVolume(_ percent: Int) {}
    func setShuffling(_ on: Bool) {}
    func setRepeating(_ on: Bool) {}
    func seek(to seconds: TimeInterval) {}
}
