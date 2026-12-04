import AppKit
import EventKit

/// SPIKE B (Fase 0): confirma que um `.app` local assinado com certificado próprio recebe a permissão de calendário
/// e lembretes, e que ela sobrevive a uma nova compilação. Escreve o resultado em /tmp/filchr-spike-calendar.txt.
enum CalendarSpike {
    static let out = "/tmp/filchr-spike-calendar.txt"

    static func name(_ s: EKAuthorizationStatus) -> String {
        switch s {
        case .notDetermined: return "ainda não perguntou"
        case .restricted: return "restrito"
        case .denied: return "negado"
        case .fullAccess: return "acesso total"
        case .writeOnly: return "só escrita"
        @unknown default: return "desconhecido (\(s.rawValue))"
        }
    }

    static func run() -> Never {
        NSApplication.shared.setActivationPolicy(.accessory)
        let store = EKEventStore()
        var log = "app: \(Bundle.main.bundlePath)\n"
        log += "calendário antes: \(name(EKEventStore.authorizationStatus(for: .event)))\n"
        log += "lembretes antes: \(name(EKEventStore.authorizationStatus(for: .reminder)))\n"
        func finish() {
            log += "calendário depois: \(name(EKEventStore.authorizationStatus(for: .event)))\n"
            log += "lembretes depois: \(name(EKEventStore.authorizationStatus(for: .reminder)))\n"
            try? log.write(toFile: out, atomically: true, encoding: .utf8)
            exit(0)
        }
        store.requestFullAccessToEvents { granted, error in
            log += "pediu calendário: concedido=\(granted) erro=\(error.map { "\($0)" } ?? "nenhum")\n"
            if granted {
                let cal = Calendar.current, start = cal.startOfDay(for: Date())
                let end = cal.date(byAdding: .day, value: 1, to: start)!
                log += "eventos hoje (só a contagem): \(store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil)).count)\n"
            }
            store.requestFullAccessToReminders { granted2, error2 in
                log += "pediu lembretes: concedido=\(granted2) erro=\(error2.map { "\($0)" } ?? "nenhum")\n"
                DispatchQueue.main.async { finish() }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { log += "TEMPO ESGOTADO: ninguém respondeu ao pedido\n"; finish() }
        NSApplication.shared.run()
        exit(0)
    }
}
