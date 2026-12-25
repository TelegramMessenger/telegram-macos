import Foundation

public enum MediaDecodePrefetched<Element> {
    case value(Element)
    case waiting
    case end
    case failed(MediaDecodeError)
}

public final class MediaDecodePrefetch<Element, Position> {
    private let lock = NSLock()
    private let capacity: Int
    private let read: (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void
    private let seekInput: (Position, @escaping (Bool) -> Void) -> Void
    private var values: [Element] = []
    private var active = false
    private var pending = false
    private var ended = false
    private var failure: MediaDecodeError?
    private var generation: UInt64 = 0
    private var seekTime: Position?
    private let retries = MediaDecodeRetry(initial: 0.002)

    public init(capacity: Int, read: @escaping (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void, seek: @escaping (Position, @escaping (Bool) -> Void) -> Void) {
        self.capacity = max(1, min(32, capacity))
        self.read = read
        self.seekInput = seek
    }

    deinit {
        retries.work?.cancel()
    }

    public func start() {
        lock.lock()
        if failure == nil { active = true }
        lock.unlock()
        pump()
    }

    public func take() -> MediaDecodePrefetched<Element> {
        lock.lock()
        let result: MediaDecodePrefetched<Element>
        if !values.isEmpty { result = .value(values.removeFirst()) }
        else if let failure { result = .failed(failure) }
        else if ended { result = .end }
        else { result = .waiting }
        lock.unlock()
        pump()
        return result
    }

    public func seek(to time: Position) {
        lock.lock()
        guard active else { lock.unlock(); return }
        generation &+= 1
        values.removeAll()
        failure = nil
        ended = false
        seekTime = time
        retries.reset()
        let work = retries.invalidate()
        lock.unlock()
        work?.cancel()
        pump()
    }

    public func close() {
        lock.lock()
        active = false
        generation &+= 1
        values.removeAll()
        seekTime = nil
        failure = .closed
        retries.reset()
        let work = retries.invalidate()
        lock.unlock()
        work?.cancel()
    }

    private func pump() {
        lock.lock()
        guard active, !pending, failure == nil else { lock.unlock(); return }
        let current = generation
        if let time = seekTime {
            seekTime = nil
            let work = retries.invalidate()
            pending = true
            lock.unlock()
            work?.cancel()
            seekInput(time) { [weak self] accepted in
                guard let self else { return }
                self.lock.lock()
                self.pending = false
                if current == self.generation, !accepted { self.failure = .rejected }
                self.lock.unlock()
                self.pump()
            }
            return
        }
        guard retries.work == nil, !ended, values.count < capacity else { lock.unlock(); return }
        pending = true
        lock.unlock()
        read { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            self.pending = false
            if current == self.generation, self.active, case .failure(.busy) = result {
                self.retries.scheduleAndUnlock(self, lock: self.lock) { $0.pump() }
                return
            }
            self.retries.reset()
            if current == self.generation, self.active {
                switch result {
                case let .success(value?): self.values.append(value)
                case .success(nil): self.ended = true
                case let .failure(error): self.failure = error
                }
            }
            self.lock.unlock()
            self.pump()
        }
    }
}
