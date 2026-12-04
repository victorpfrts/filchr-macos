import Foundation
import Combine

/// As abas de arquivo da tela cheia (ADR 2026-10-28). Cada aba tem o próprio `FileViewerStore`: o texto não salvo de uma aba sobrevive à troca para outra.
/// Clique simples abre uma aba de PRÉVIA, que o próximo clique simples reaproveita; clique duplo, ou começar a editar, FIXA a aba.
@MainActor
final class ViewerTabs: ObservableObject {
    struct Tab: Identifiable {
        let id = UUID()
        let store: FileViewerStore
        var pinned: Bool
    }

    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var activeID: Tab.ID?

    /// O visualizador sem arquivo: o que `viewer` devolve quando não há aba (assim quem só lê o estado não precisa tratar nil).
    let placeholder = FileViewerStore()
    private let makeStore: @MainActor () -> FileViewerStore
    private var watching: [Tab.ID: AnyCancellable] = [:]

    init(makeStore: @escaping @MainActor () -> FileViewerStore = { FileViewerStore() }) { self.makeStore = makeStore }

    var active: Tab? { tabs.first { $0.id == activeID } }
    var viewer: FileViewerStore { active?.store ?? placeholder }
    var isEmpty: Bool { tabs.isEmpty }
    var anyDirty: Bool { tabs.contains { $0.store.isDirty } }
    var firstDirty: Tab? { tabs.first { $0.store.isDirty } }

    // MARK: abrir

    /// Abre o arquivo: uma aba que já o tem só ganha o foco; senão reaproveita a aba de prévia (sem alterações); senão abre uma aba nova.
    func open(_ target: FileTarget, pin: Bool = false) {
        if let i = tabs.firstIndex(where: { $0.store.target == target }) {
            activeID = tabs[i].id
            if pin { tabs[i].pinned = true }
            return
        }
        if !pin, let i = tabs.firstIndex(where: { !$0.pinned && !$0.store.isDirty }) {
            tabs[i].store.open(target); activeID = tabs[i].id
            return
        }
        let tab = Tab(store: makeStore(), pinned: pin)
        tab.store.open(target)
        tabs.append(tab); activeID = tab.id
        watching[tab.id] = tab.store.objectWillChange.sink { [weak self, id = tab.id] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.storeChanged(id) } }
        }
    }

    /// O arquivo mudou (carregou, foi editado, salvo): a barra de abas redesenha, e editar fixa a aba de prévia.
    private func storeChanged(_ id: Tab.ID) {
        if let i = tabs.firstIndex(where: { $0.id == id }), !tabs[i].pinned, tabs[i].store.isDirty { tabs[i].pinned = true }
        objectWillChange.send()
    }

    func activate(_ id: Tab.ID) { if tabs.contains(where: { $0.id == id }) { activeID = id } }
    func pin(_ id: Tab.ID) { if let i = tabs.firstIndex(where: { $0.id == id }) { tabs[i].pinned = true } }

    /// ⌃Tab entre as abas, dando a volta.
    func cycle(_ step: Int) {
        guard tabs.count > 1, let i = tabs.firstIndex(where: { $0.id == activeID }) else { return }
        activeID = tabs[(i + step + tabs.count) % tabs.count].id
    }

    // MARK: fechar

    /// Fecha a aba. Com alterações não salvas, o aviso aparece nela (a aba ganha o foco) e só fecha se você descartar ou salvar.
    func requestClose(_ id: Tab.ID, then: (() -> Void)? = nil) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        if tab.store.isDirty { activeID = id }
        tab.store.requestClose(then: { [weak self] in self?.remove(id); then?() })
    }

    /// Sem perguntar (testes e o fim da sessão): fecha todas as abas.
    func closeAll() {
        tabs.forEach { $0.store.close() }
        tabs = []; activeID = nil; watching = [:]
    }

    private func remove(_ id: Tab.ID) {
        guard let i = tabs.firstIndex(where: { $0.id == id }) else { return }
        tabs.remove(at: i); watching[id] = nil
        if activeID == id { activeID = tabs.isEmpty ? nil : tabs[min(i, tabs.count - 1)].id }
    }
}
