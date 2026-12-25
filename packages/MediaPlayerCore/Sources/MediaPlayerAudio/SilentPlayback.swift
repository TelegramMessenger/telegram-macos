import Foundation
import PlatformServices

struct OutputRetry {
    static let longestWait = 60.0
    private var wait = 2.0
    private var opened = -Double.infinity

    mutating func isDue(at now: Double) -> Bool {
        guard now - opened >= wait else { return false }
        wait = min(wait * 2, Self.longestWait)
        return true
    }

    mutating func hasOpened(at now: Double) { opened = now }

    mutating func hurry() { wait = 1 }
}

final class SilentPlayback {
    static let tick = 0.1
    private(set) static var count = 0
    private let timer: DispatchSourceTimer

    init(queue: DispatchQueue, tick: @escaping () -> Void) {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.tick, leeway: .milliseconds(10))
        timer.setEventHandler(handler: tick)
        timer.resume()
        Self.count += 1
    }

    deinit {
        timer.cancel()
        Self.count -= 1
    }
}

final class OutputAttempt: PlatformPCMSource {
    var missedChange = false
    private let lock = NSLock()
    private var source: PlatformPCMSource?

    func play(_ source: PlatformPCMSource) { lock.withLock { self.source = source } }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        if let source = lock.withLock({ source }) { return source.render(into: &bytes, count: count) }
        for index in 0 ..< min(count, bytes.count) { bytes[index] = 0 }
        return 0
    }
}
