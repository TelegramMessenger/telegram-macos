import Foundation

final class MediaDecodeReadQueue<Element, Position> {
    typealias Reply = (Result<Element?, MediaDecodeError>) -> Void
    let lock = NSLock()
    private let capacity: Int
    private let readInput: (@escaping Reply) -> Void
    private let seekInput: (Position, @escaping (Bool) -> Void) -> Void
    private let retries: MediaDecodeRetry
    private let clearsValuesOnFailure: Bool
    var values: [Element] = []
    var active = false
    private var pending = false
    var ended = false
    var failure: MediaDecodeError?
    var generation: UInt64 = 0
    var seekRequest: (Position, ((Bool) -> Void)?)?

    init(capacity: Int, initialRetry: TimeInterval, clearsValuesOnFailure: Bool, read: @escaping (@escaping Reply) -> Void, seek: @escaping (Position, @escaping (Bool) -> Void) -> Void) {
        (self.capacity, self.clearsValuesOnFailure, self.readInput, self.seekInput) = (capacity, clearsValuesOnFailure, read, seek)
        retries = MediaDecodeRetry(initial: initialRetry)
    }

    deinit { retries.work?.cancel() }

    func resetForSeek(to time: Position, completion: ((Bool) -> Void)?, clearsFailure: Bool, activates: Bool) -> (DispatchWorkItem?, ((Bool) -> Void)?) {
        generation &+= 1
        let retry = retries.invalidate()
        retries.reset()
        values.removeAll()
        if clearsFailure { failure = nil }
        ended = false
        if activates { active = true }
        let previous = seekRequest?.1
        seekRequest = (time, completion)
        return (retry, previous)
    }

    func invalidate(_ error: MediaDecodeError, deactivates: Bool, clearsValues: Bool) -> (DispatchWorkItem?, ((Bool) -> Void)?) {
        if deactivates { active = false }
        generation &+= 1
        retries.reset()
        let retry = retries.invalidate()
        failure = error
        if clearsValues { values.removeAll() }
        let seek = seekRequest?.1
        seekRequest = nil
        return (retry, seek)
    }

    func pump(onSeekFailed: (() -> Void)? = nil, onChangeLocked: (() -> (() -> Void)?)? = nil) {
        lock.lock()
        guard active, !pending, failure == nil else { lock.unlock(); return }
        let expected = generation
        if let seek = seekRequest {
            seekRequest = nil
            let retry = retries.invalidate()
            retries.reset()
            pending = true
            lock.unlock()
            retry?.cancel()
            seekInput(seek.0) { [weak self] accepted in
                guard let self else { seek.1?(false); return }
                self.lock.lock()
                self.pending = false
                let current = self.generation == expected && self.active && self.failure == nil
                if current, !accepted, onSeekFailed == nil { self.failure = .rejected }
                self.lock.unlock()
                if current, !accepted { onSeekFailed?() }
                seek.1?(current && accepted)
                self.pump(onSeekFailed: onSeekFailed, onChangeLocked: onChangeLocked)
            }
            return
        }
        guard !ended, retries.work == nil, values.count < capacity else { lock.unlock(); return }
        pending = true
        lock.unlock()
        readInput { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            if expected == self.generation, self.active, self.failure == nil, case .failure(.busy) = result {
                self.pending = false
                self.retries.scheduleAndUnlock(self, lock: self.lock) { $0.pump(onSeekFailed: onSeekFailed, onChangeLocked: onChangeLocked) }
                return
            }
            self.pending = false
            self.retries.reset()
            var deliver: (() -> Void)?
            if expected == self.generation, self.active, self.failure == nil {
                switch result {
                case let .success(value?): self.values.append(value)
                case .success(nil): self.ended = true
                case let .failure(error):
                    self.failure = error
                    if self.clearsValuesOnFailure { self.values.removeAll() }
                }
                deliver = onChangeLocked?()
            }
            self.lock.unlock()
            self.pump(onSeekFailed: onSeekFailed, onChangeLocked: onChangeLocked)
            deliver?()
        }
    }
}

final class MediaDecodeBufferedReader<Element, Position> {
    typealias Reply = (Result<Element?, MediaDecodeError>) -> Void
    private let queue: MediaDecodeReadQueue<Element, Position>
    private var waiter: Reply?

    init(capacity: Int, read: @escaping (@escaping Reply) -> Void, seek: @escaping (Position, @escaping (Bool) -> Void) -> Void) {
        queue = MediaDecodeReadQueue(capacity: max(1, min(4, capacity)), initialRetry: 0.001, clearsValuesOnFailure: true, read: read, seek: seek)
    }

    func start() { queue.lock.lock(); queue.active = true; queue.lock.unlock(); pump() }

    private func takeLocked() -> Result<Element?, MediaDecodeError>? {
        if let failure = queue.failure { return .failure(failure) }
        if !queue.values.isEmpty { return .success(queue.values.removeFirst()) }
        return queue.ended ? .success(nil) : nil
    }

    func takeCached() -> Result<Element?, MediaDecodeError>? {
        queue.lock.lock(); let value = takeLocked(); queue.lock.unlock()
        pump()
        return value
    }

    func read(_ reply: @escaping Reply) {
        queue.lock.lock()
        queue.active = true
        if let value = takeLocked() { queue.lock.unlock(); reply(value) }
        else if waiter != nil { queue.lock.unlock(); reply(.failure(.busy)) }
        else { waiter = reply; queue.lock.unlock() }
        pump()
    }

    func seek(to time: Position, completion: @escaping (Bool) -> Void) {
        queue.lock.lock()
        guard queue.failure == nil else { queue.lock.unlock(); completion(false); return }
        let (retry, previous) = queue.resetForSeek(to: time, completion: completion, clearsFailure: false, activates: true)
        queue.lock.unlock()
        retry?.cancel(); previous?(false)
        pump()
    }

    func fail(_ error: MediaDecodeError) {
        queue.lock.lock()
        let (retry, seek) = queue.invalidate(error, deactivates: false, clearsValues: true)
        let reply = waiter; waiter = nil
        queue.lock.unlock()
        retry?.cancel(); reply?(.failure(error)); seek?(false)
    }

    func close() { fail(.closed) }

    private func pump() {
        queue.pump(onSeekFailed: { [weak self] in self?.fail(.rejected) }, onChangeLocked: { [weak self] in
            guard let self, let waiter = self.waiter, let value = self.takeLocked() else { return nil }
            self.waiter = nil
            return { waiter(value) }
        })
    }
}
