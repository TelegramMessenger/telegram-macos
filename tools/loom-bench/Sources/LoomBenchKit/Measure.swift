import AppKit
import QuartzCore
import LoomBenchSupport

enum Measure {
    static func footprintKB() -> Double { LoomBenchCounters.footprintKB() }

    static func mallocKB() -> Double {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return Double(stats.size_in_use) / 1024
    }

    static func processCPU() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) * 1000 + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1000
    }

    static func mainCPU() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    static func process() -> (instructions: Double, wakeups: Double) {
        var info = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &info) { p in p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) } }
        guard r == 0 else { return (0, 0) }
        return (Double(info.ri_instructions) / 1e6, Double(info.ri_interrupt_wkups + info.ri_pkg_idle_wkups))
    }

    private typealias TransactionCounter = @convention(c) () -> UInt32
    private static let transactionCounter: TransactionCounter? = dlopen(nil, RTLD_NOW)
        .flatMap { dlsym($0, "CAGetTransactionCounter") }
        .map { unsafeBitCast($0, to: TransactionCounter.self) }

    static func commits() -> UInt32 { transactionCounter?() ?? 0 }

    static func layerSet(_ l: CALayer, into set: inout Set<ObjectIdentifier>) {
        set.insert(ObjectIdentifier(l))
        for c in l.sublayers ?? [] { layerSet(c, into: &set) }
    }

    static func counters() -> (instructions: Double, cycles: Double) {
        guard let counts = LoomBenchCounters.counters() else { return (0, 0) }
        return (Double(counts.instructions) / 1e6, Double(counts.cycles) / 1e6)
    }

    static func layers(_ l: CALayer?) -> Int { l.map { 1 + ($0.sublayers ?? []).reduce(0) { $0 + layers($1) } } ?? 0 }
    static func views(_ v: NSView?) -> Int { v.map { 1 + $0.subviews.reduce(0) { $0 + views($1) } } ?? 0 }

    static func hold() {
        guard let s = ProcessInfo.processInfo.environment["LOOMBENCH_HOLD"], let seconds = Double(s) else { return }
        print("hold \(getpid())")
        fflush(stdout)
        pump(seconds)
    }

    static func pump(_ seconds: Double) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    static func finishPass() {
        RunLoop.current.run(mode: .default, before: Date.distantPast)
        CATransaction.flush()
    }

    static func spin(until done: () -> Bool, timeout: Double = 5) -> Bool {
        let limit = Date().addingTimeInterval(timeout)
        while !done() {
            if Date() > limit { return false }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.001))
        }
        return true
    }

    static func median(_ v: [Double]) -> Double {
        guard !v.isEmpty else { return 0 }
        let s = v.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

struct Sample {
    var wall = 0.0, main = 0.0, process = 0.0, instructions = 0.0, cycles = 0.0

    static func take(_ body: () -> Bool) -> (Sample, Bool) {
        let t = CACurrentMediaTime(), m = Measure.mainCPU(), p = Measure.processCPU(), c = Measure.counters()
        let ok = body()
        Measure.finishPass()
        let c1 = Measure.counters()
        return (Sample(wall: (CACurrentMediaTime() - t) * 1000, main: Measure.mainCPU() - m, process: Measure.processCPU() - p, instructions: c1.instructions - c.instructions, cycles: c1.cycles - c.cycles), ok)
    }

    static func settle(_ seconds: Double) -> Sample {
        let m = Measure.mainCPU(), p = Measure.processCPU(), c = Measure.counters()
        Measure.pump(seconds)
        let c1 = Measure.counters()
        return Sample(main: Measure.mainCPU() - m, process: Measure.processCPU() - p, instructions: c1.instructions - c.instructions, cycles: c1.cycles - c.cycles)
    }

    static func + (a: Sample, b: Sample) -> Sample {
        Sample(wall: a.wall + b.wall, main: a.main + b.main, process: a.process + b.process, instructions: a.instructions + b.instructions, cycles: a.cycles + b.cycles)
    }

    func scaled(_ k: Double) -> Sample {
        Sample(wall: wall * k, main: main * k, process: process * k, instructions: instructions * k, cycles: cycles * k)
    }
}
