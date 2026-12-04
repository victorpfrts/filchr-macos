import SwiftUI

/// O mini player da tela cheia, no canto direito da barra de abas. Em repouso só a capa, o título e o artista: nada de botões.
/// Passando o mouse (com meio segundo de espera) ou clicando, abre um cartão com os botões, o progresso e a letra.
struct MiniPlayerModel: Equatable {
    var pinned = false          // clicou: o cartão fica aberto até clicar de novo
    var overRest = false
    var overCard = false
    var opened = false          // aberto pelo mouse (depois da espera)

    var isOpen: Bool { pinned || opened }

    enum Event { case enterRest, leaveRest, enterCard, leaveCard, click, clickOutside, openTimerFired, closeTimerFired, escape }

    /// Uma espera curta para abrir (para não abrir ao cruzar o canto sem querer: 500 ms parecia travado) e um instante para fechar (o mouse pode estar indo para o cartão).
    static let openDelay: Duration = .milliseconds(150)
    static let closeDelay: Duration = .milliseconds(200)

    mutating func apply(_ e: Event) {
        switch e {
        case .enterRest: overRest = true
        case .leaveRest: overRest = false
        case .enterCard: overCard = true
        case .leaveCard: overCard = false
        case .click: pinned.toggle(); if !pinned && !overRest && !overCard { opened = false }
        case .clickOutside: if pinned || opened { pinned = false; opened = false }
        case .openTimerFired: if overRest { opened = true }
        case .closeTimerFired: if !overRest && !overCard { opened = false }
        case .escape: pinned = false; opened = false
        }
    }
    /// O que a tela deve agendar depois de um evento.
    var wantsOpenTimer: Bool { overRest && !opened }
    var wantsCloseTimer: Bool { !overRest && !overCard && opened && !pinned }
}

struct MiniPlayer: View {
    @ObservedObject var music: MusicStore
    let openMusicTab: () -> Void
    @State private var model = MiniPlayerModel()
    @State private var timer: Task<Void, Never>?

    var body: some View {
        if music.hasMusic, let now = music.nowPlaying {
            rest(now)
                .hoverTracking(pointer: true) { send($0 ? .enterRest : .leaveRest) }
                .onTapGesture { send(.click) }
                .overlay(alignment: .topTrailing) {
                    if model.isOpen { card(now).offset(y: 34).transition(.opacity) }
                }
                .animation(.easeOut(duration: 0.12), value: model.isOpen)
                .zIndex(5)
                .background(ClickOutsideMonitor(active: model.isOpen) { model.overRest || model.overCard } onOutside: { send(.clickOutside) })
        }
    }

    private func rest(_ now: NowPlaying) -> some View {
        HStack(spacing: 8) {
            Group {
                if let img = music.artwork?.image { Image(nsImage: img).resizable().aspectRatio(contentMode: .fill) } else { Color.white.opacity(0.14) }
            }
            .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: Radius.control))
            VStack(alignment: .leading, spacing: 0) {
                Text(now.track.title).font(.system(size: Typo.body, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(now.track.artist).font(.system(size: Typo.caption)).foregroundStyle(.white.opacity(Ink.tertiary)).lineLimit(1)
            }
            .frame(maxWidth: 190, alignment: .leading)
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(Color.white.opacity(model.isOpen ? 0.1 : 0), in: RoundedRectangle(cornerRadius: Radius.card))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tocando: \(now.track.title), \(now.track.artist)")
    }

    private func card(_ now: NowPlaying) -> some View {
        VStack(spacing: 6) {
            MusicStrip(music: music, now: now)
            Button(action: { openMusicTab(); send(.escape) }) {
                Text("Abrir a aba Música ›").font(.system(size: Typo.meta)).foregroundStyle(Color.claude).frame(maxWidth: .infinity, alignment: .center).frame(height: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).pointerCursor()
        }
        .padding(8)
        .frame(width: 470)
        .background(Color(white: 0.11), in: RoundedRectangle(cornerRadius: Radius.panel))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel).stroke(.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 18, y: 8)
        .hoverTracking { send($0 ? .enterCard : .leaveCard) }
    }

    private func send(_ e: MiniPlayerModel.Event) {
        model.apply(e)
        timer?.cancel()
        if model.wantsOpenTimer {
            timer = Task { try? await Task.sleep(for: MiniPlayerModel.openDelay); if !Task.isCancelled { model.apply(.openTimerFired) } }
        } else if model.wantsCloseTimer {
            timer = Task { try? await Task.sleep(for: MiniPlayerModel.closeDelay); if !Task.isCancelled { model.apply(.closeTimerFired) } }
        }
    }
}


/// Avisa quando há um clique do mouse FORA do que `isInside` diz (o mini player e o cartão). Um monitor local pega o clique antes de ele chegar
/// ao que está embaixo, e o deixa seguir (o clique também vale para o outro botão). Só fica ligado enquanto o cartão está aberto.
struct ClickOutsideMonitor: NSViewRepresentable {
    let active: Bool
    let isInside: () -> Bool
    let onOutside: () -> Void

    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.stop()
        guard active else { return }
        context.coordinator.start(isInside: isInside, onOutside: onOutside)
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.stop() }

    final class Coordinator {
        private var monitor: Any?
        func start(isInside: @escaping () -> Bool, onOutside: @escaping () -> Void) {
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
                if !isInside() { DispatchQueue.main.async { onOutside() } }
                return event
            }
        }
        func stop() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
        deinit { stop() }
    }
}
