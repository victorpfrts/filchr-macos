import AppKit
import Combine
import EventKit

/// O calendário (fatia 1, só leitura): lê os compromissos de hoje e de amanhã das agendas que já estão no app Calendário do Mac,
/// pelo EventKit, sem login nem cópia. A permissão só é pedida quando o módulo é ligado nos Ajustes.
@MainActor
final class CalendarStore: ObservableObject {
    enum Access: Equatable { case off, notAsked, denied, granted }

    @Published private(set) var access: Access = .off
    @Published var events: [CalendarEvent] = []          // lidos do EventKit (os testes põem os seus)
    /// Muda a cada 30 s com um compromisso perto ou em andamento: quem mostra a contagem ("em 25 min") se redesenha.
    @Published private(set) var tick = Date()

    /// Os compromissos que você dispensou (marcou como visto): saem da faixa, do ponto do ícone, da asa e do rodapé; continuam na lista do dia.
    @Published private(set) var dismissed: Set<String>
    private let defaults: UserDefaults
    static let dismissedKey = "filchr.calendar.dismissed.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        dismissed = Set(defaults.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    /// O que ainda conta como aviso: os compromissos menos os dispensados.
    var upcoming: [CalendarEvent] { events.filter { !dismissed.contains($0.key) } }

    func dismiss(_ e: CalendarEvent) {
        dismissed.insert(e.key)
        // guarda só o que ainda importa: some a chave de quem já acabou há mais de um dia
        let limit = Int(now().addingTimeInterval(-86_400).timeIntervalSince1970)
        dismissed = dismissed.filter { (Int($0.split(separator: "|").last ?? "") ?? Int.max) > limit }
        defaults.set(Array(dismissed), forKey: Self.dismissedKey)
    }

    /// Os compromissos do mês aberto no notch (a grade inteira, com os dias dos meses vizinhos). Só se lê com o mês aberto; fechado, fica vazio.
    @Published private(set) var monthEvents: [CalendarEvent] = []
    private var monthAnchor: Date?

    private let store = EKEventStore()
    private var changes: AnyCancellable?
    private var timer: Timer?
    private var lastLoad = Date.distantPast
    var now: () -> Date = Date.init

    /// Liga ou desliga o módulo. Ligado, pede a permissão (uma vez; depois o macOS lembra) e começa a ler.
    func setEnabled(_ on: Bool) {
        guard on else { stop(); return }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: start()
        case .notDetermined:
            access = .notAsked
            store.requestFullAccessToEvents { [weak self] granted, _ in
                DispatchQueue.main.async { if granted { self?.start() } else { self?.access = .denied } }
            }
        default: access = .denied
        }
    }

    private func start() {
        access = .granted
        load()
        // O próprio macOS avisa quando uma agenda muda (convite novo, horário mudou): relê na hora.
        changes = NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: DispatchQueue.main).sink { [weak self] _ in self?.load() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.beat() } }
    }

    private func stop() {
        access = .off; events = []; monthEvents = []; monthAnchor = nil; changes = nil; timer?.invalidate(); timer = nil
    }

    /// A cada 30 s: relê a cada 5 min (ou quando o dia vira) e, com um compromisso perto, avisa quem mostra a contagem.
    private func beat() {
        let t = now()
        if t.timeIntervalSince(lastLoad) > 300 || !Calendar.current.isDate(t, inSameDayAs: lastLoad) { load() }
        if CalendarDay.moment(upcoming, now: t).showsStrip || tick.timeIntervalSince(t) < -300 { tick = t }
    }

    /// Os 7 dias a partir de hoje (a semana do calendário no notch; o EventKit lê do banco local do Mac). Convite recusado não entra.
    func load() {
        guard access == .granted else { return }
        let cal = Calendar.current, t = now()
        let from = cal.startOfDay(for: t)
        guard let to = cal.date(byAdding: .day, value: 7, to: from) else { return }
        events = read(from: from, to: to)
        lastLoad = t; tick = t
        if let monthAnchor { loadMonth(containing: monthAnchor) }
    }

    /// Lê a grade do mês de `anchor` (chamado ao abrir o mês, ao trocar de mês e quando a agenda muda).
    func loadMonth(containing anchor: Date) {
        guard access == .granted else { return }
        monthAnchor = anchor
        let range = CalendarDay.gridRange(anchor: anchor)
        monthEvents = read(from: range.from, to: range.to)
    }

    /// Fechou o mês: solta o que leu.
    func closeMonth() { monthAnchor = nil; monthEvents = [] }

    private func read(from: Date, to: Date) -> [CalendarEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
            .filter { e in !(e.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false) && e.status != .canceled }
            .map(Self.event(from:))
    }

    static func event(from e: EKEvent) -> CalendarEvent {
        CalendarEvent(id: e.eventIdentifier ?? UUID().uuidString, title: e.title?.isEmpty == false ? e.title! : "(sem título)", start: e.startDate, end: e.endDate,
                      isAllDay: e.isAllDay, colorHex: e.calendar.flatMap { hex($0.cgColor) }, calendar: e.calendar?.title ?? "",
                      joinURL: CalendarDay.joinURL(in: [e.url?.absoluteString, e.location, e.notes]))
    }

    private static func hex(_ c: CGColor?) -> String? {
        guard let c, let rgb = NSColor(cgColor: c)?.usingColorSpace(.sRGB) else { return nil }
        return String(format: "%02X%02X%02X", Int(rgb.redComponent * 255), Int(rgb.greenComponent * 255), Int(rgb.blueComponent * 255))
    }

    /// Abre os Ajustes do Sistema na página da permissão de Calendários.
    static func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") { NSWorkspace.shared.open(url) }
    }

}

/// O compromisso perto na asa da pílula fechada: a partir de 10 min antes e enquanto acontece. Informativo (sem estado), na segunda posição
/// da tabela de prioridade (logo depois de um pedido de aprovação).
@MainActor
final class CalendarAlertSource: AlertSource {
    private let calendar: CalendarStore
    init(calendar: CalendarStore) { self.calendar = calendar }

    var alerts: [Alert] {
        let now = calendar.now()
        let m = CalendarDay.moment(calendar.upcoming, now: now)
        guard let e = m.event else { return [] }
        let close: Bool
        switch m { case .soon(_, let s): close = s <= CalendarDay.wingWindow; case .now: close = true; default: close = false }
        guard close else { return [] }
        return [Alert(id: "calendar.next.\(e.id)", module: .calendar, type: .meeting, state: nil, source: "Calendário", title: e.title,
                      detail: CalendarDay.time(e.start), wing: WingSummary(glyph: "calendar", text: CalendarDay.wingText(m)), since: e.start, expiresAt: e.end)]
    }
}
