import XCTest
import SwiftUI
@testable import Filchr

/// O calendário no notch (fatia 1, desenho B de 2026-11-17): as regras puras de quando aparece a faixa, a asa e o rodapé.
@MainActor
final class CalendarTests: XCTestCase {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Sao_Paulo")!; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 13, minute: 35))! }
    func at(_ h: Int, _ m: Int = 0, day: Int = 17) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))! }
    func ev(_ id: String, _ s: Date, _ e: Date, allDay: Bool = false, link: URL? = nil) -> CalendarEvent {
        CalendarEvent(id: id, title: id, start: s, end: e, isAllDay: allDay, joinURL: link)
    }

    // MARK: o mês (desenho A de 2026-11-18)

    func testMonthGridRunsMondayToSundayAndOnlyTouchesTheMonth() {
        // novembro de 2026 começa num domingo e acaba numa segunda: 6 semanas, de 26/10 a 6/12
        let grid = CalendarDay.monthGrid([], anchor: now, calendar: cal)
        XCTAssertEqual(grid.count, 6)
        XCTAssertTrue(grid.allSatisfy { $0.count == 7 })
        XCTAssertEqual(cal.component(.day, from: grid[0][0].date), 26, "a primeira semana começa na segunda 26/10")
        XCTAssertFalse(grid[0][0].inMonth)
        XCTAssertTrue(grid[0][6].inMonth, "o dia 1 (domingo) fecha a primeira semana")
        XCTAssertEqual(cal.component(.day, from: grid[5][0].date), 30)
        XCTAssertFalse(grid[5][1].inMonth, "1/12 já é do mês seguinte")
        // fevereiro de 2027 (começa numa segunda, 28 dias): 4 semanas exatas
        let feb = cal.date(from: DateComponents(year: 2027, month: 2, day: 10))!
        XCTAssertEqual(CalendarDay.monthGrid([], anchor: feb, calendar: cal).count, 4)
    }

    func testMonthCellsMarkDaysWithEvents() {
        let e = [ev("A", at(10, day: 26), at(11, day: 26)), ev("Fim de semana", at(0, day: 21), at(0, day: 23), allDay: true)]
        let flat = CalendarDay.monthGrid(e, anchor: now, calendar: cal).flatMap { $0 }
        func has(_ d: Int) -> Bool { flat.first { cal.component(.day, from: $0.date) == d && $0.inMonth }!.hasEvents }
        XCTAssertTrue(has(26)); XCTAssertFalse(has(25))
        XCTAssertTrue(has(21)); XCTAssertTrue(has(22)); XCTAssertFalse(has(23), "o fim é exclusivo (meia-noite de 23)")
    }

    func testMonthMathAndHeight() {
        XCTAssertEqual(cal.component(.month, from: CalendarDay.addMonths(now, 1, calendar: cal)), 12)
        XCTAssertEqual(cal.component(.day, from: CalendarDay.addMonths(now, -1, calendar: cal)), 1, "sempre o dia 1")
        XCTAssertEqual(CalendarDay.monthTitle(now), "novembro 2026")
        let grid = CalendarDay.monthGrid([], anchor: now, calendar: cal)
        let m = CalendarNotch.Month(anchor: CalendarDay.monthStart(now, calendar: cal), picked: now, grid: grid, day: CalendarDay.day([], on: now, calendar: cal))
        let rows = CalendarNotch(access: .granted, open: true, week: CalendarDay.week([], now: now, calendar: cal), now: now, month: m).weekRows
        XCTAssertEqual(rows.count, 2 + 6 + 1, "barra, dias da semana, 6 semanas e a linha \"Nada neste dia\"")
    }

    func testTheMomentFollowsHowFarTheNextOneIs() {
        let refine = ev("Refinamento", at(14), at(15))
        XCTAssertEqual(CalendarDay.moment([refine], now: now, calendar: cal), .soon(refine, seconds: 25 * 60), "25 min: a faixa")
        XCTAssertEqual(CalendarDay.moment([refine], now: at(12), calendar: cal), .later(refine, tomorrow: false), "2 h: só o rodapé")
        XCTAssertEqual(CalendarDay.moment([refine], now: at(14, 20), calendar: cal), .now(refine), "em andamento")
        XCTAssertEqual(CalendarDay.moment([refine], now: at(15, 1), calendar: cal), .none, "acabou e não há outro")
        let daily = ev("Daily", at(9, 30, day: 18), at(9, 45, day: 18))
        XCTAssertEqual(CalendarDay.moment([refine, daily], now: at(16), calendar: cal), .later(daily, tomorrow: true), "o dia acabou: o primeiro de amanhã")
    }

    func testTheNextMeetingTakesOverARunningOneTenMinutesBefore() {
        let running = ev("1:1", at(13), at(14)), next = ev("Refinamento", at(14), at(15))
        XCTAssertEqual(CalendarDay.moment([running, next], now: at(13, 40), calendar: cal), .now(running), "20 min antes: ainda vale a que está acontecendo")
        XCTAssertEqual(CalendarDay.moment([running, next], now: at(13, 52), calendar: cal), .soon(next, seconds: 8 * 60), "8 min antes: a faixa aponta para a próxima")
    }

    func testAllDayEventsNeverDriveTheStripButHaveTheirLine() {
        let holiday = ev("Sprint termina", at(0), at(0, day: 18), allDay: true)
        XCTAssertEqual(CalendarDay.moment([holiday], now: now, calendar: cal), .none)
        let day = CalendarDay.today([holiday, ev("Refinamento", at(14), at(15)), ev("Daily", at(9, 30, day: 18), at(9, 45, day: 18))], now: now, calendar: cal)
        XCTAssertEqual(day.allDay.map(\.id), ["Sprint termina"]); XCTAssertEqual(day.timed.map(\.id), ["Refinamento"], "amanhã não entra na lista de hoje")
    }

    func testCountdownAndWingText() {
        XCTAssertEqual(CalendarDay.countdown(25 * 60), "em 25 min")
        XCTAssertEqual(CalendarDay.countdown(30), "em 1 min", "arredonda para cima: nunca \"em 0 min\"")
        XCTAssertEqual(CalendarDay.countdown(80 * 60), "em 1 h 20")
        XCTAssertEqual(CalendarDay.wingText(.soon(ev("x", now, now), seconds: 8 * 60)), "8m")
        XCTAssertEqual(CalendarDay.wingText(.now(ev("x", now, now))), "já")
    }

    func testTheMeetingLinkIsFoundInTheEventLocationOrNotes() {
        XCTAssertEqual(CalendarDay.joinURL(in: [nil, "Sala 3", "Entrar: https://meet.google.com/abc-defg-hij."])?.absoluteString, "https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(CalendarDay.joinURL(in: ["<https://teams.microsoft.com/l/meetup-join/19%3a>"])?.host, "teams.microsoft.com")
        XCTAssertEqual(CalendarDay.joinURL(in: ["https://empresa.zoom.us/j/123"])?.host, "empresa.zoom.us", "subdomínio do Zoom")
        XCTAssertNil(CalendarDay.joinURL(in: ["https://docs.google.com/doc", "Sala 3"]), "link que não é de reunião não vira Entrar")
    }

    func testTheWeekHasSevenDaysWithTheirEvents() {
        let refine = ev("Refinamento", at(14), at(15)), daily = ev("Daily", at(9, 30, day: 18), at(9, 45, day: 18))
        let trip = ev("Viagem", at(0, day: 19), at(0, day: 21), allDay: true)
        let w = CalendarDay.week([refine, daily, trip], now: now, calendar: cal)
        XCTAssertEqual(w.count, 7)
        XCTAssertEqual(w[0].timed.map(\.id), ["Refinamento"]); XCTAssertEqual(w[1].timed.map(\.id), ["Daily"])
        XCTAssertEqual(w[2].allDay.map(\.id), ["Viagem"]); XCTAssertEqual(w[3].allDay.map(\.id), ["Viagem"], "o de vários dias aparece em cada dia")
        XCTAssertTrue(w[4].isEmpty)
    }

    func testTheStripAndTheOpenCalendarSetTheNotchHeight() {
        let refine = ev("Refinamento", at(14), at(15))
        let week = CalendarDay.week([refine], now: now, calendar: cal)
        var c = CalendarNotch(access: .granted, moment: .soon(refine, seconds: 1500), week: week, now: now)
        XCTAssertTrue(c.showsStrip); XCTAssertTrue(c.hasSoon, "ponto roxo no ícone"); XCTAssertFalse(c.showsFooter, "com a faixa, o rodapé não repete")
        func model(_ c: CalendarNotch) -> UnifiedNotchModel {
            UnifiedNotchModel(sessions: [], terminals: [], showAll: false, azureOn: false, azure: AzureSummary(), music: false, query: "", recents: [], results: [], calendar: c)
        }
        let base = model(CalendarNotch()).height
        XCTAssertEqual(model(c).height, base + 30 + 12, "a faixa (30) e o espaço entre os blocos")
        c.open = true
        XCTAssertEqual(model(c).height, 6 + 24 + 42 + 2 + 26 + 6, "aberto, o calendário ocupa o notch sozinho: título, semana e uma linha")
        c.selected = 4
        XCTAssertEqual(model(c).height, 6 + 24 + 42 + 2 + 24 + 6, "um dia vazio: \"Nada neste dia\"")
        let later = CalendarNotch(access: .granted, moment: .later(refine, tomorrow: true), now: now)
        XCTAssertTrue(later.showsFooter); XCTAssertFalse(later.showsStrip); XCTAssertEqual(later.footerDay, 1, "o rodapé de amanhã abre amanhã")
        XCTAssertEqual(model(later).height, base + 12 + 16, "mais de 1 h: só o rodapé")
        XCTAssertTrue(CalendarNotch(access: .denied).showsFooter, "sem permissão: \"sem acesso\" no rodapé")
        XCTAssertFalse(CalendarNotch().showsFooter, "módulo desligado: nada")
        XCTAssertFalse(CalendarNotch(access: .denied, open: true).showsWeek, "sem permissão o calendário não abre")
    }

    func testOpeningTheCalendarPicksADayAndClosingKeepsNothingOpen() {
        let shell = ShellState(notes: NoteStore(dir: FileManager.default.temporaryDirectory.appendingPathComponent("cal-\(UUID().uuidString)")))
        shell.toggleCalendar(day: 1)
        XCTAssertTrue(shell.calendarOpen); XCTAssertEqual(shell.calendarDay, 1)
        shell.toggleCalendar()
        XCTAssertFalse(shell.calendarOpen)
        shell.toggleCalendar()
        XCTAssertEqual(shell.calendarDay, 0, "o ícone abre sempre em hoje")
    }

    func testDismissedEventsLeaveTheStripTheWingAndTheFooterButStayInTheDay() {
        let d = UserDefaults(suiteName: "cal.\(UUID().uuidString)")!
        let store = CalendarStore(defaults: d)
        var clock = at(13, 52)
        store.now = { clock }
        let marmita = ev("Marmita", at(14), at(14, 30)), refine = ev("Refinamento", at(16), at(17))
        store.events = [marmita, refine]
        let source = CalendarAlertSource(calendar: store)
        XCTAssertEqual(source.alerts.first?.wing.text, "8m")
        store.dismiss(marmita)
        XCTAssertTrue(source.alerts.isEmpty, "dispensado: sai da asa da pílula")
        XCTAssertEqual(CalendarDay.moment(store.upcoming, now: clock, calendar: cal), .later(refine, tomorrow: false), "a faixa passa para o próximo")
        XCTAssertEqual(CalendarDay.week(store.events, now: clock, calendar: cal)[0].timed.map(\.id), ["Marmita", "Refinamento"], "continua na lista do dia")
        XCTAssertTrue(CalendarStore(defaults: d).dismissed.contains(marmita.key), "lembrado depois de reabrir o app")
        let daily = ev("Daily", at(9, 30, day: 18), at(9, 45, day: 18))
        XCTAssertNotEqual(daily.key, ev("Daily", at(9, 30, day: 19), at(9, 45, day: 19)).key, "evento que se repete: cada data é uma chave")
        clock = at(13, 52).addingTimeInterval(3 * 86_400); store.dismiss(daily)
        XCTAssertFalse(store.dismissed.contains(marmita.key), "a chave de quem já passou há mais de um dia é descartada")
    }

    func testTheWingShowsTheMeetingOnlyTenMinutesBeforeAndWhileItRuns() {
        let store = CalendarStore()
        var clock = at(13, 35)
        store.now = { clock }
        store.events = [ev("Refinamento", at(14), at(15))]
        let source = CalendarAlertSource(calendar: store)
        XCTAssertTrue(source.alerts.isEmpty, "25 min antes: só a faixa no notch aberto, a asa fica livre")
        clock = at(13, 52)
        XCTAssertEqual(source.alerts.first?.type, .meeting); XCTAssertEqual(source.alerts.first?.wing.text, "8m")
        clock = at(14, 30)
        XCTAssertEqual(source.alerts.first?.wing.text, "já")
        clock = at(15, 1)
        XCTAssertTrue(source.alerts.isEmpty, "acabou")
        let picked = AlertArbiter.select([Alert(id: "d", module: .agents, type: .done, state: .done, title: "", wing: WingSummary(glyph: "done"), since: at(14))] + {
            clock = at(13, 55); return source.alerts }(), now: at(13, 55))
        XCTAssertEqual(picked.primary?.type, .meeting, "compromisso perto vem antes de concluída (tabela de prioridade)")
    }

    func testRenderStripDayAndFootnote() throws {
        guard let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] else { throw XCTSkip("SNAPSHOT_DIR não definido") }
        let meet = URL(string: "https://meet.google.com/abc-defg-hij")
        let daily = CalendarEvent(id: "a", title: "Daily Squad Ambiental", start: at(9, 30), end: at(9, 45), isAllDay: false, colorHex: "4A9FF5")
        let refine = CalendarEvent(id: "b", title: "Refinamento do backlog", start: at(14), end: at(15), isAllDay: false, colorHex: "4A9FF5", joinURL: meet)
        let oneOnOne = CalendarEvent(id: "c", title: "1:1 com a liderança", start: at(16, 30), end: at(17), isAllDay: false, colorHex: "E5A23C")
        let gym = CalendarEvent(id: "d", title: "Academia", start: at(19), end: at(20), isAllDay: false, colorHex: "57AB5A")
        let sprint = CalendarEvent(id: "e", title: "Sprint 23 termina", start: at(0), end: at(0, day: 18), isAllDay: true)
        let soon = CalendarNotch(access: .granted, moment: .soon(refine, seconds: 1500), open: true, week: CalendarDay.week([daily, refine, oneOnOne, gym, sprint], now: now), now: now)
        let monthEvents = [daily, refine, oneOnOne, gym, sprint, ev("Retro", at(10, day: 26), at(11, day: 26))]
        let monthOpen = CalendarNotch(access: .granted, moment: .none, open: true, week: CalendarDay.week(monthEvents, now: now), now: now,
                                      month: CalendarNotch.Month(anchor: CalendarDay.monthStart(now, calendar: cal), picked: now, grid: CalendarDay.monthGrid(monthEvents, anchor: now, calendar: cal),
                                                                 day: CalendarDay.day(monthEvents, on: now, calendar: cal)))
        let running = CalendarNotch(access: .granted, moment: .now(refine), now: at(14, 20))
        let later = CalendarNotch(access: .granted, moment: .later(refine, tomorrow: false), now: at(12))
        let view = VStack(spacing: 12) {
            MeetingStrip(calendar: soon, dismiss: { _ in }) {}
            CalendarWeekPanel(calendar: soon, select: { _ in }, pick: { _ in }, toggleMonth: {}, moveMonth: { _ in }, close: {})
            CalendarWeekPanel(calendar: monthOpen, select: { _ in }, pick: { _ in }, toggleMonth: {}, moveMonth: { _ in }, close: {})
            MeetingStrip(calendar: running, dismiss: { _ in }) {}
            AzureLineRow(line: AzureLine(id: "pr", kind: .pr(3822), number: "PR #3822", title: "[10-2026] Alinha a exportação do grupo", state: "", age: "1 d", level: .broken, url: nil, why: "CI expirou",
                                         mark: AzureMark(tone: .red, alertIDs: ["x"], itemNumber: nil, label: "")), fallback: {})
            AzureLineRow(line: AzureLine(id: "it", kind: .item(1040), number: "#1040", title: "Landing page de apresentação", state: "Homologação", age: "23 min", level: .plain, url: nil,
                                         mark: AzureMark(tone: .blue, alertIDs: ["y"], itemNumber: 1040, label: "novo")), fallback: {})
            HStack { Spacer(); CalendarFootnote(calendar: later) {} }.frame(height: 16)
            HStack { Spacer(); CalendarFootnote(calendar: CalendarNotch(access: .denied)) {} }.frame(height: 16)
        }
        .padding(10).background(Color(white: 0.1))
        let size = CGSize(width: 470, height: 760)
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false); win.contentView = host
        host.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.3)); host.layoutSubtreeIfNeeded()
        let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!; host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/calendar.png"))
    }
}
