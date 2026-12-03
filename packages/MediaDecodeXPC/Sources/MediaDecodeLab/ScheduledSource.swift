import Foundation
import MediaDecodeXPC

final class MediaLabScheduledSource<Element> {
    private final class Wake {
        let condition = NSCondition()
        var revision: UInt64 = 0

        func signal() {
            condition.lock()
            revision &+= 1
            condition.broadcast()
            condition.unlock()
        }
    }

    private let wake: Wake
    private let buffer: MediaDecodePrefetch<Element>

    init(capacity: Int, read: @escaping (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void) {
        let wake = Wake()
        self.wake = wake
        self.buffer = MediaDecodePrefetch(capacity: capacity, read: { completion in
            read { result in
                completion(result)
                wake.signal()
            }
        }, seek: { _, completion in completion(false) })
        buffer.start()
    }

    func next() throws -> Element? {
        precondition(!Thread.isMainThread)
        let deadline = Date(timeIntervalSinceNow: 30)
        while true {
            wake.condition.lock()
            let revision = wake.revision
            wake.condition.unlock()
            switch buffer.take() {
            case let .value(value): return value
            case .end: return nil
            case let .failed(error): throw error
            case .waiting:
                wake.condition.lock()
                let changed = revision != wake.revision || wake.condition.wait(until: deadline)
                wake.condition.unlock()
                guard changed else { throw MediaLabFailure.message("Scheduled decode deadline") }
            }
        }
    }

    func close() {
        buffer.close()
        wake.signal()
    }
}
