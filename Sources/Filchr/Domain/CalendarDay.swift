import Foundation

/// Um compromisso como o Filchr o mostra (lido do EventKit na hora, nunca guardado).
struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    var colorHex: String? = nil        // a cor da agenda no app Calendário
    var calendar = ""                  // o nome da agenda ("Trabalho", "Pessoal")
    var joinURL: URL? = nil            // o link da reunião (Meet, Teams, Zoom…), se houver
    /// A chave de "dispensado": o id da agenda mais o início (um evento que se repete tem o mesmo id em todas as datas).
    var key: String { id + "|" + String(Int(start.timeIntervalSince1970)) }
}

/// As regras do calendário no notch (ADR 2026-11-16, decisão 11; desenho B de 2026-11-17). Puras: recebem os compromissos e a hora.
enum CalendarDay {
    /// Faltando isto ou menos, o próximo vira a faixa roxa no topo do notch aberto.
    static let stripWindow: TimeInterval = 3600
    /// Faltando isto ou menos (ou já em andamento), o compromisso entra na asa da pílula fechada.
    static let wingWindow: TimeInterval = 600

    /// Em que pé está o próximo compromisso.
    enum Moment: Equatable {
        case none                                   // nada mais hoje nem amanhã
        case later(CalendarEvent, tomorrow: Bool)   // mais de 1 h: só o rodapé
        case soon(CalendarEvent, seconds: TimeInterval)   // 1 h ou menos: a faixa
        case now(CalendarEvent)                     // em andamento: a faixa, com "até 15:00"

        var event: CalendarEvent? {
            switch self { case .none: return nil; case .later(let e, _), .soon(let e, _), .now(let e): return e }
        }
        var showsStrip: Bool { switch self { case .soon, .now: return true; default: return false } }
    }

    /// O momento agora. Um compromisso em andamento vale, a não ser que o próximo comece em até 10 min (aí a faixa já aponta para ele).
    /// Compromissos de dia inteiro não contam: têm a linha deles na lista do dia.
    static func moment(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> Moment {
        let timed = events.filter { !$0.isAllDay && $0.end > now }.sorted { $0.start < $1.start }
        let running = timed.first { $0.start <= now }
        let next = timed.first { $0.start > now }
        if let next, next.start.timeIntervalSince(now) <= wingWindow { return .soon(next, seconds: next.start.timeIntervalSince(now)) }
        if let running { return .now(running) }
        guard let next else { return .none }
        let wait = next.start.timeIntervalSince(now)
        if wait <= stripWindow { return .soon(next, seconds: wait) }
        return .later(next, tomorrow: !calendar.isDate(next.start, inSameDayAs: now))
    }

    /// Os compromissos do dia de `now`, na ordem: os de dia inteiro à parte, os com hora pelo início (os que já passaram continuam, apagados na tela).
    static func today(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> (allDay: [CalendarEvent], timed: [CalendarEvent]) {
        let day = events.filter { calendar.isDate($0.start, inSameDayAs: now) || ($0.start < now && $0.end > now) }
        return (day.filter(\.isAllDay), day.filter { !$0.isAllDay }.sorted { $0.start < $1.start })
    }

    /// Um dia da semana do calendário no notch: os de dia inteiro e os com hora (pelo início).
    struct Day: Equatable {
        let date: Date
        var allDay: [CalendarEvent]
        var timed: [CalendarEvent]
        var isEmpty: Bool { allDay.isEmpty && timed.isEmpty }
    }

    /// Os 7 dias a partir de hoje, cada um com os seus compromissos (um compromisso de vários dias aparece em cada dia que ele cobre).
    static func week(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> [Day] {
        let start = calendar.startOfDay(for: now)
        return (0..<7).compactMap { i in
            guard let d = calendar.date(byAdding: .day, value: i, to: start), let next = calendar.date(byAdding: .day, value: 1, to: d) else { return nil }
            let mine = events.filter { $0.start < next && $0.end > d }
            return Day(date: d, allDay: mine.filter(\.isAllDay), timed: mine.filter { !$0.isAllDay }.sorted { $0.start < $1.start })
        }
    }

    /// Os compromissos de um dia (um de vários dias aparece em cada dia que cobre).
    static func day(_ events: [CalendarEvent], on date: Date, calendar: Calendar = .current) -> Day {
        let d = calendar.startOfDay(for: date)
        guard let next = calendar.date(byAdding: .day, value: 1, to: d) else { return Day(date: d, allDay: [], timed: []) }
        let mine = events.filter { $0.start < next && $0.end > d }
        return Day(date: d, allDay: mine.filter(\.isAllDay), timed: mine.filter { !$0.isAllDay }.sorted { $0.start < $1.start })
    }

    /// Uma célula da grade do mês.
    struct Cell: Equatable {
        let date: Date
        let inMonth: Bool          // falso nos dias do mês vizinho que completam a primeira e a última semana
        let hasEvents: Bool
    }

    /// O primeiro dia do mês de `date`.
    static func monthStart(_ date: Date, calendar: Calendar = .current) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? calendar.startOfDay(for: date)
    }

    static func addMonths(_ date: Date, _ n: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .month, value: n, to: monthStart(date, calendar: calendar)) ?? date
    }

    /// Do primeiro dia da grade (a segunda-feira da semana do dia 1) ao dia depois do último (o domingo da semana do último dia).
    static func gridRange(anchor: Date, calendar: Calendar = .current) -> (from: Date, to: Date) {
        let first = monthStart(anchor, calendar: calendar)
        let lead = (calendar.component(.weekday, from: first) + 5) % 7          // domingo = 1: segunda = 0 dias de sobra, domingo = 6
        let from = calendar.date(byAdding: .day, value: -lead, to: first) ?? first
        let days = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        let weeks = Int((Double(lead + days) / 7).rounded(.up))
        return (from, calendar.date(byAdding: .day, value: weeks * 7, to: from) ?? from)
    }

    /// A grade do mês de `anchor`: semanas de segunda a domingo, só as que tocam o mês (5 ou 6).
    static func monthGrid(_ events: [CalendarEvent], anchor: Date, calendar: Calendar = .current) -> [[Cell]] {
        let range = gridRange(anchor: anchor, calendar: calendar)
        let total = calendar.dateComponents([.day], from: range.from, to: range.to).day ?? 0
        let cells: [Cell] = (0..<total).compactMap { i in
            guard let d = calendar.date(byAdding: .day, value: i, to: range.from) else { return nil }
            let inMonth = calendar.isDate(d, equalTo: anchor, toGranularity: .month)
            return Cell(date: d, inMonth: inMonth, hasEvents: !day(events, on: d, calendar: calendar).isEmpty)
        }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
    }

    /// "novembro 2026".
    static func monthTitle(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "pt_BR"); f.dateFormat = "LLLL yyyy"
        return f.string(from: d)
    }

    /// O título do dia escolhido: "Hoje · terça, 17 nov", "Amanhã · quarta, 18 nov", "quinta, 19 nov".
    static func dayHeading(_ d: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "Hoje · " + dayTitle(d) }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "Amanhã · " + dayTitle(d) }
        return dayTitle(d)
    }

    /// A abreviação do dia da semana ("ter") e o número do dia ("17").
    static func weekdayShort(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "pt_BR"); f.dateFormat = "EEE"
        return f.string(from: d).replacingOccurrences(of: ".", with: "")
    }

    /// "em 25 min", "em 1 h", "em 1 h 20".
    static func countdown(_ seconds: TimeInterval) -> String {
        let m = max(1, Int((seconds / 60).rounded(.up)))
        if m < 60 { return "em \(m) min" }
        let h = m / 60, r = m % 60
        return r == 0 ? "em \(h) h" : "em \(h) h \(r)"
    }

    /// O texto curto da asa da pílula fechada (cabe em 3 caracteres): "8m", "1m", "já".
    static func wingText(_ m: Moment) -> String {
        switch m {
        case .soon(_, let s): return "\(max(1, Int((s / 60).rounded(.up))))m"
        case .now: return "já"
        default: return ""
        }
    }

    /// Hora no formato do Brasil ("14:00").
    static func time(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "pt_BR"); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }

    /// "terça, 17 nov".
    static func dayTitle(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "pt_BR"); f.dateFormat = "EEEE, d MMM"
        return f.string(from: d).replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "-feira", with: "")
    }

    /// "1 h", "30 min", "1 h 30".
    static func duration(_ e: CalendarEvent) -> String {
        let m = Int(e.end.timeIntervalSince(e.start) / 60)
        if m < 60 { return "\(m) min" }
        return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60)"
    }

    /// Os endereços de reunião que o Filchr reconhece, na ordem em que procura.
    static let joinHosts = ["meet.google.com", "teams.microsoft.com", "teams.live.com", "zoom.us", "whereby.com", "webex.com", "chime.aws", "around.co"]

    /// O link da reunião: o primeiro endereço conhecido no link do evento, no local ou nas notas (convites do Outlook e do Google põem nas notas).
    static func joinURL(in texts: [String?]) -> URL? {
        let pattern = "https?://[^\\s<>\"']+"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        for text in texts.compactMap({ $0 }) {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let r = Range(match.range, in: text) else { continue }
                let raw = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)>]"))
                if let url = URL(string: raw), let host = url.host?.lowercased(), joinHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}
