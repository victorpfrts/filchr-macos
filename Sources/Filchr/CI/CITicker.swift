import Foundation
import SwiftUI

/// Uma frase da faixa de notícias da pílula fechada: o que acabou de acontecer no board, num PR ou num pipeline.
struct TickerItem: Identifiable, Equatable {
    let id: String
    let text: String
    let tone: CITone
    let symbol: String
    let area: CIArea
    let critical: Bool

    /// A frase curta de um aviso de CI: cabe numa faixa de ~38 caracteres (o meio é cortado).
    static func from(_ alert: CIAlert) -> TickerItem {
        let tone: CITone
        switch alert.kind {
        case .newItem: tone = .info
        case .ready: tone = .ok
        case .buildFailed, .checkFailed: tone = .bad
        default: tone = .warn
        }
        return TickerItem(id: alert.id, text: shorten(alert.title, to: 44), tone: tone, symbol: alert.kind.symbol, area: alert.kind.area, critical: tone == .bad)
    }

    static func shorten(_ s: String, to limit: Int) -> String {
        guard s.count > limit else { return s }
        let head = (limit - 1) * 2 / 3, tail = limit - 1 - head
        return String(s.prefix(head)) + "…" + String(s.suffix(tail))
    }
}

/// A faixa de notícias: uma frase por vez (4 s), em fila, sem repetir. O mouse em cima a segura; se a pílula não está à vista (aberta, ou com um pedido
/// do Claude), ela espera. No máximo `maxInRow` frases seguidas; as demais viram "+N" e só ficam na asa e na aba.
@MainActor
final class CITicker: ObservableObject {
    @Published private(set) var current: TickerItem?
    @Published private(set) var more = 0                       // quantas ainda esperam, para o "+N"
    private var queue: [TickerItem] = []
    private var shownInRow = 0
    private var seen = Set<String>()
    private var hovering = false, visible = true
    private var timer: Task<Void, Never>?
    var duration: TimeInterval = 4
    var maxInRow = 3
    var isEnabled: () -> Bool = { true }

    func enqueue(_ item: TickerItem) {
        guard isEnabled(), !seen.contains(item.id), current?.id != item.id, !queue.contains(where: { $0.id == item.id }) else { return }
        seen.insert(item.id)
        if current == nil { show(item) } else { queue.append(item); more = queue.count }
    }

    /// A causa do aviso sumiu: ele pode passar de novo se voltar.
    func forget(_ id: String) { seen.remove(id) }

    func setHovering(_ on: Bool) { hovering = on; if !on, current != nil { restartTimer() } else { timer?.cancel() } }
    func setVisible(_ on: Bool) { visible = on; if on, current != nil { restartTimer() } else { timer?.cancel() } }

    /// Passa para a próxima frase (ou recolhe a faixa). O relógio chama isto; os testes também.
    func tick() {
        shownInRow += 1
        if shownInRow >= maxInRow || queue.isEmpty { current = nil; queue.removeAll(); more = 0; shownInRow = 0; timer?.cancel(); return }
        let next = queue.removeFirst()
        more = queue.count
        current = next
        restartTimer()
    }

    func dismiss() { current = nil; queue.removeAll(); more = 0; shownInRow = 0; timer?.cancel() }

    private func show(_ item: TickerItem) { current = item; more = 0; shownInRow = 0; restartTimer() }

    private func restartTimer() {
        timer?.cancel()
        guard !hovering, visible, current != nil else { return }
        let d = duration
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(d))
            if !Task.isCancelled { self?.tick() }
        }
    }
}

/// A faixa desenhada sob o notch.
struct TickerStrip: View {
    @ObservedObject var ticker: CITicker
    var onTap: (TickerItem) -> Void

    var body: some View {
        if let item = ticker.current {
            Button { onTap(item) } label: {
                HStack(spacing: 6) {
                    Image(systemName: item.symbol).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(item.tone.color)
                    Text(item.text).font(.system(size: 10.5, weight: .medium)).foregroundStyle(.white.opacity(0.92)).lineLimit(1)
                    if ticker.more > 0 { Text("+\(ticker.more)").font(.system(size: 9.5, design: .monospaced)).foregroundStyle(.white.opacity(0.5)) }
                }
                .frame(maxWidth: .infinity).frame(height: NotchLayout.tickerHeight).contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointerCursor()
            .onHover { ticker.setHovering($0) }
            .onAppear { ticker.setVisible(true) }
            .onDisappear { ticker.setVisible(false); ticker.setHovering(false) }
            .id(item.id)
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityLabel(item.text)
        }
    }
}
