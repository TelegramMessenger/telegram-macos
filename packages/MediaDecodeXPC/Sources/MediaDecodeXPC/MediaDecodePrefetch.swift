import Foundation

public enum MediaDecodePrefetched<Element> {
    case value(Element)
    case waiting
    case end
    case failed(MediaDecodeError)
}

public final class MediaDecodePrefetch<Element, Position> {
    private let queue: MediaDecodeReadQueue<Element, Position>

    public init(capacity: Int, read: @escaping (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void, seek: @escaping (Position, @escaping (Bool) -> Void) -> Void) {
        queue = MediaDecodeReadQueue(capacity: max(1, min(32, capacity)), initialRetry: 0.002, clearsValuesOnFailure: false, read: read, seek: seek)
    }

    public func start() {
        queue.lock.lock(); if queue.failure == nil { queue.active = true }; queue.lock.unlock()
        queue.pump()
    }

    public func take() -> MediaDecodePrefetched<Element> {
        queue.lock.lock()
        let result: MediaDecodePrefetched<Element>
        if !queue.values.isEmpty { result = .value(queue.values.removeFirst()) }
        else if let failure = queue.failure { result = .failed(failure) }
        else if queue.ended { result = .end }
        else { result = .waiting }
        queue.lock.unlock()
        queue.pump()
        return result
    }

    public func seek(to time: Position) {
        queue.lock.lock()
        guard queue.active else { queue.lock.unlock(); return }
        let (retry, _) = queue.resetForSeek(to: time, completion: nil, clearsFailure: true, activates: false)
        queue.lock.unlock()
        retry?.cancel()
        queue.pump()
    }

    public func close() {
        queue.lock.lock()
        let (retry, _) = queue.invalidate(.closed, deactivates: true, clearsValues: true)
        queue.lock.unlock()
        retry?.cancel()
    }
}
