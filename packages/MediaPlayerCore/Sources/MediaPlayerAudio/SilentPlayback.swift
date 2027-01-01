import Foundation
import PlatformServices

final class SilentPlayback {
    private(set) static var count = 0
    private let timer: DispatchSourceTimer

    init(queue: DispatchQueue, interval: Double, tick: @escaping () -> Void) {
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: interval, leeway: .milliseconds(10))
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
