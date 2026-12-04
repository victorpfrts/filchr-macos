import Foundation
import Darwin

/// Uma medida de saúde do próprio app: memória, CPU média no intervalo e quantas threads.
struct HealthSample: Equatable {
    let at: Date
    let residentMB: Double
    let cpuPercent: Double
    let threads: Int
}

/// Lê a memória e a CPU do processo e vigia a tendência: o app roda dias seguidos, então um vazamento lento só aparece olhando a curva.
enum HealthProbe {
    static func residentMB() -> Double {
        var info = mach_task_basic_info(); var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
    /// Tempo de CPU (usuário + sistema) acumulado, em segundos.
    static func cpuSeconds() -> Double {
        var u = rusage(); getrusage(RUSAGE_SELF, &u)
        func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000 }
        return s(u.ru_utime) + s(u.ru_stime)
    }
    static func threadCount() -> Int {
        var list: thread_act_array_t?; var n = mach_msg_type_number_t(0)
        guard task_threads(mach_task_self_, &list, &n) == KERN_SUCCESS, let list else { return 0 }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(n) * MemoryLayout<thread_act_t>.size))
        return Int(n)
    }
}

enum HealthTrend {
    enum Verdict: Equatable { case ok, growingMemory(from: Double, to: Double), busy(Double) }

    /// Memória que cresce de forma contínua (vazamento provável) ou CPU alta e sustentada. Precisa de pelo menos `minSamples` medidas.
    static func assess(_ s: [HealthSample], minSamples: Int = 12, growthFactor: Double = 1.5, minMB: Double = 250, busyPercent: Double = 20) -> Verdict {
        guard s.count >= minSamples else { return .ok }
        let recent = Array(s.suffix(minSamples))
        if let first = recent.first, let last = recent.last, last.residentMB >= minMB, last.residentMB >= first.residentMB * growthFactor,
           zip(recent, recent.dropFirst()).filter({ $1.residentMB >= $0.residentMB }).count >= minSamples - 2 {
            return .growingMemory(from: first.residentMB, to: last.residentMB)
        }
        let avg = recent.map(\.cpuPercent).reduce(0, +) / Double(recent.count)
        return avg >= busyPercent ? .busy(avg) : .ok
    }
}

/// O monitor: mede a cada `interval`, guarda as últimas medidas e escreve no registro. A memória de medidas é limitada (um dia a cada 5 min).
@MainActor
final class HealthMonitor: ObservableObject {
    @Published private(set) var samples: [HealthSample] = []
    private var timer: Timer?
    private var lastCPU = HealthProbe.cpuSeconds(), lastAt = Date()
    private let log: AppLog
    let startedAt = Date()
    static let capacity = 288

    init(log: AppLog = .shared) { self.log = log }

    func start(interval: TimeInterval = 300) {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.sample() } }
    }

    @discardableResult
    func sample(now: Date = Date()) -> HealthSample {
        let cpu = HealthProbe.cpuSeconds(), dt = max(now.timeIntervalSince(lastAt), 0.001)
        let s = HealthSample(at: now, residentMB: HealthProbe.residentMB(), cpuPercent: min(max((cpu - lastCPU) / dt * 100, 0), 800), threads: HealthProbe.threadCount())
        lastCPU = cpu; lastAt = now
        samples.append(s); if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
        log.write(.health, String(format: "memória %.0f MB · CPU %.1f%% · %d threads · ativo há %@", s.residentMB, s.cpuPercent, s.threads, Self.duration(now.timeIntervalSince(startedAt))))
        switch HealthTrend.assess(samples) {
        case .ok: break
        case .growingMemory(let a, let b): log.warn(String(format: "a memória vem crescendo: %.0f MB → %.0f MB nas últimas medidas", a, b))
        case .busy(let p): log.warn(String(format: "CPU alta e sustentada: %.0f%% em média", p))
        }
        return s
    }

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60); return m < 60 ? "\(m) min" : (m < 1_440 ? "\(m / 60) h \(m % 60) min" : "\(m / 1_440) d \(m % 1_440 / 60) h")
    }
}
