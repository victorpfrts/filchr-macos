import AppKit
import Carbon.HIToolbox
import Combine

/// O que um atalho global faz com o pedido da vez. Puro, para testar sem teclado.
enum ApprovalHotkeyAction: Equatable {
    case approve(String), deny(String), expand, none

    /// Aprovar segue a regra da mini: comando perigoso (ou pergunta do Claude) não é aprovado às cegas, o atalho abre a lista para ler.
    static func resolve(approve: Bool, pending: [AgentSession]) -> ApprovalHotkeyAction {
        guard let p = pending.first else { return .none }          // a fila é FIFO: o da vez é o que a mini mostra
        if !approve { return p.manual ? .expand : .deny(p.id) }
        return p.manual || Risk.isRisky(p) ? .expand : .approve(p.id)
    }
}

/// ⌥⌘Y aprova e ⌥⌘N nega o pedido da vez, de qualquer app. Os atalhos só existem enquanto há pedido aberto (e o ajuste está ligado):
/// o resto do tempo essas teclas são do app em primeiro plano. Carbon `RegisterEventHotKey` não pede permissão de acessibilidade.
@MainActor
final class ApprovalHotkeys {
    private enum Key: UInt32 { case approve = 1, deny = 2 }
    private let store: SessionStore
    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?
    private var bag = Set<AnyCancellable>()
    private(set) var isRegistered = false

    init(store: SessionStore) { self.store = store }

    func start(enabled: AnyPublisher<Bool, Never>) {
        Publishers.CombineLatest(store.$sessions.map { $0.contains { $0.status == .waitingApproval } }.removeDuplicates(), enabled.removeDuplicates())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pending, on in pending && on ? self?.register() : self?.unregister() }
            .store(in: &bag)
    }

    private func register() {
        guard !isRegistered else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let me = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let this = Unmanaged<ApprovalHotkeys>.fromOpaque(userData).takeUnretainedValue()
            DispatchQueue.main.async { this.fire(id.id) }
            return noErr
        }, 1, &spec, me, &handler)
        let mods = UInt32(cmdKey | optionKey)
        for (key, code) in [(Key.approve, kVK_ANSI_Y), (Key.deny, kVK_ANSI_N)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), mods, EventHotKeyID(signature: OSType(0x464C4348), id: key.rawValue), GetApplicationEventTarget(), 0, &ref)   // 'FLCH'
            refs.append(ref)
        }
        isRegistered = true
    }

    private func unregister() {
        guard isRegistered else { return }
        refs.forEach { if let r = $0 { UnregisterEventHotKey(r) } }
        refs = []
        if let h = handler { RemoveEventHandler(h); handler = nil }
        isRegistered = false
    }

    private func fire(_ id: UInt32) {
        switch ApprovalHotkeyAction.resolve(approve: id == Key.approve.rawValue, pending: store.pending) {
        case .approve(let sid): store.decide(sid, approve: true, via: .hotkey)
        case .deny(let sid): store.decide(sid, approve: false, via: .hotkey)
        case .expand: store.isExpanded = true
        case .none: break
        }
    }
}
