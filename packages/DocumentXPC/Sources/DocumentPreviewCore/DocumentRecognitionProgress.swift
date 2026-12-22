import Foundation

public final class DocumentRecognitionProgress {
    private let lock = NSLock()
    private let now: () -> UInt64
    private let deliver: (Double) -> Void
    private var lastTime: UInt64?
    private var lastFraction: Double?

    public init(now: @escaping () -> UInt64 = { DispatchTime.now().uptimeNanoseconds }, deliver: @escaping (Double) -> Void) {
        self.now = now
        self.deliver = deliver
    }

    public func update(_ fraction: Double) {
        guard fraction.isFinite, fraction >= 0, fraction <= 1 else { return }
        lock.lock()
        defer { lock.unlock() }
        guard fraction != lastFraction else { return }
        let time = now()
        if fraction != 1, let lastTime, time < lastTime || time - lastTime < 16_666_667 { return }
        lastTime = time
        lastFraction = fraction
        deliver(fraction)
    }
}
