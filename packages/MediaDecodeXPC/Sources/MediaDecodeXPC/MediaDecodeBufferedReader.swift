import Foundation
import CoreMedia

final class MediaDecodeBufferedReader<Element> {
    typealias Reply = (Result<Element?, MediaDecodeError>) -> Void
    private let lock = NSLock()
    private let capacity: Int
    private let readInput: (@escaping Reply) -> Void
    private let seekInput: (CMTime, @escaping (Bool) -> Void) -> Void
    private var values: [Element] = []
    private var waiter: Reply?
    private var pending = false
    private var started = false
    private var ended = false
    private var failure: MediaDecodeError?
    private var generation: UInt64 = 0
    private var seekRequest: (CMTime, (Bool) -> Void)?
    private var busy = MediaDecodeBackoff(initial: 0.001, maximum: 0.032)

    init(capacity: Int, read: @escaping (@escaping Reply) -> Void, seek: @escaping (CMTime, @escaping (Bool) -> Void) -> Void) {
        self.capacity = max(1, min(4, capacity))
        self.readInput = read
        self.seekInput = seek
    }

    func start() {
        lock.lock(); started = true; lock.unlock()
        pump()
    }

    private func takeLocked() -> Result<Element?, MediaDecodeError>? {
        if let failure { return .failure(failure) }
        if !values.isEmpty { return .success(values.removeFirst()) }
        if ended { return .success(nil) }
        return nil
    }

    func takeCached() -> Result<Element?, MediaDecodeError>? {
        lock.lock()
        let value = takeLocked()
        lock.unlock()
        pump()
        return value
    }

    func read(_ reply: @escaping Reply) {
        lock.lock()
        started = true
        if let value = takeLocked() {
            lock.unlock()
            reply(value)
        } else if waiter != nil {
            lock.unlock()
            reply(.failure(.busy))
        } else {
            waiter = reply
            lock.unlock()
        }
        pump()
    }

    func seek(to time: CMTime, completion: @escaping (Bool) -> Void) {
        lock.lock()
        guard failure == nil else { lock.unlock(); completion(false); return }
        generation &+= 1
        values.removeAll()
        ended = false
        started = true
        let previous = seekRequest
        seekRequest = (time, completion)
        lock.unlock()
        previous?.1(false)
        pump()
    }

    func fail(_ error: MediaDecodeError) {
        lock.lock()
        generation &+= 1
        failure = error
        values.removeAll()
        let reply = waiter
        waiter = nil
        let seek = seekRequest
        seekRequest = nil
        lock.unlock()
        reply?(.failure(error))
        seek?.1(false)
    }

    func close() { fail(.closed) }

    private func pump() {
        lock.lock()
        guard started, !pending, failure == nil else { lock.unlock(); return }
        let expected = generation
        if let seek = seekRequest {
            seekRequest = nil
            pending = true
            lock.unlock()
            seekInput(seek.0) { [weak self] accepted in
                guard let self else { seek.1(false); return }
                self.lock.lock()
                self.pending = false
                let current = self.generation == expected && self.failure == nil
                self.lock.unlock()
                if current, !accepted { self.fail(.rejected) }
                seek.1(current && accepted)
                self.pump()
            }
            return
        }
        guard !ended, values.count < capacity else { lock.unlock(); return }
        pending = true
        lock.unlock()
        readInput { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            if expected == self.generation, self.failure == nil, case .failure(.busy) = result {
                let delay = self.busy.next()
                self.lock.unlock()
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    self.lock.lock(); self.pending = false; self.lock.unlock()
                    self.pump()
                }
                return
            }
            self.pending = false
            self.busy.reset()
            var delivery: (Reply, Result<Element?, MediaDecodeError>)?
            if expected == self.generation, self.failure == nil {
                switch result {
                case let .success(value?): self.values.append(value)
                case .success(nil): self.ended = true
                case let .failure(error): self.failure = error; self.values.removeAll()
                }
                if let waiter = self.waiter, let value = self.takeLocked() {
                    self.waiter = nil
                    delivery = (waiter, value)
                }
            }
            self.lock.unlock()
            self.pump()
            if let delivery { delivery.0(delivery.1) }
        }
    }
}
