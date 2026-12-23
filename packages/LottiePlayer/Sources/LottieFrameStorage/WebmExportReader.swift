import Foundation

package struct WebmExportReader {
    package enum Frame: Equatable {
        case pixels([UInt8], fromCache: Bool)
        case end
        case unavailable
    }

    package enum Read<Sample> {
        case sample(Sample)
        case waiting
        case end
        case failed
    }

    package let fps: Int
    private var decode: (() -> Frame)?

    package init(fps: Int, decode: (() -> Frame)? = nil) {
        self.fps = min(30, fps)
        self.decode = decode
    }

    package init<Sample>(layout: WebmFrameLayout, fps: Int, timeout: DispatchTimeInterval = .seconds(10),
                         read: @escaping () -> Read<Sample>, onAvailable: (@escaping () -> Void) -> Void,
                         convert: @escaping (Sample, Int, Int, Int) -> Data?) {
        let available = DispatchSemaphore(value: 0)
        onAvailable { _ = available.signal() }
        self.init(fps: fps) {
            let deadline = DispatchTime.now() + timeout
            while true {
                switch read() {
                case let .sample(sample):
                    guard let pixels = layout.pixels({ convert(sample, $0, $1, $2) }) else { return .unavailable }
                    return .pixels(pixels, fromCache: false)
                case .waiting:
                    guard !Thread.isMainThread, DispatchTime.now() < deadline,
                          available.wait(timeout: deadline) == .success else { return .unavailable }
                case .end:
                    return .end
                case .failed:
                    return .unavailable
                }
            }
        }
    }

    package static func open<Source: AnyObject>(
        timeout: DispatchTimeInterval = .seconds(10),
        start: (_ isCancelled: @escaping () -> Bool, _ completion: @escaping (Source?) -> Void) -> Void
    ) -> Source? {
        guard !Thread.isMainThread else { return nil }
        let reply = WebmExportOpenReply<Source>()
        let deadline = DispatchTime.now() + timeout
        start({ reply.isCancelled }, { reply.complete($0) })
        return reply.wait(until: deadline)
    }

    package func frame(cached: [UInt8]?, finished: @autoclosure () -> Bool) -> Frame {
        if let cached { return .pixels(cached, fromCache: true) }
        if finished() { return .end }
        return decode?() ?? .unavailable
    }

    package mutating func releaseDecoder() { decode = nil }
}

private final class WebmExportOpenReply<Source: AnyObject> {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var source: Source?
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func complete(_ source: Source?) {
        lock.lock()
        defer { lock.unlock() }
        guard !cancelled else { return }
        self.source = source
        ready.signal()
    }

    func wait(until deadline: DispatchTime) -> Source? {
        let arrived = ready.wait(timeout: deadline) == .success
        lock.lock()
        defer { lock.unlock() }
        cancelled = !arrived
        let result = arrived ? source : nil
        source = nil
        return result
    }
}
