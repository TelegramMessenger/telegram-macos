import Foundation
import TelegramRust

public enum MediaDecodePrefetched<Element> {
    case value(Element)
    case waiting
    case end
    case failed(MediaDecodeError)
}

public final class MediaDecodePrefetch<Element, Position> {
    typealias Reply = (Result<Element?, MediaDecodeError>) -> Void
    private enum Event: UInt64 { case start, take, seek, close, pump, frame, end, failed, busy, sought, refused, timer, subscribe }
    private enum Action: UInt64 { case idle, read, seek, value, end, failed, accept, retry, keepValues, waiting, busy }
    private let lock = NSLock()
    private let capacity: Int
    private let readInput: (@escaping Reply) -> Void
    private let seekInput: (Position, @escaping (Bool) -> Void) -> Void
    private var buffered = false
    private var values: [Element] = []
    private var failure: MediaDecodeError?
    private var waiter: Reply?
    private var seekRequest: (Position, ((Bool) -> Void)?)?
    private var retry: DispatchWorkItem?
    private var state = (generation: UInt64(0), attempt: Int64(0), flags: UInt64(0), action: UInt64(0), work: UInt64(0), delay: 0.0)

    public init(capacity: Int, read: @escaping (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void, seek: @escaping (Position, @escaping (Bool) -> Void) -> Void) {
        (self.capacity, readInput, seekInput) = (capacity, read, seek)
    }

    convenience init(buffering capacity: Int, read: @escaping (@escaping Reply) -> Void, seek: @escaping (Position, @escaping (Bool) -> Void) -> Void) {
        self.init(capacity: capacity, read: read, seek: seek)
        buffered = true
    }

    deinit { retry?.cancel() }

    @discardableResult
    private func step(_ event: Event, _ seen: UInt64 = 0) -> Action {
        let jitter = event == .busy ? Double.random(in: 0 ... 1) : 0
        var input = (state.generation, state.attempt, state.flags, event.rawValue, seen, Int64(capacity), Int64(values.count),
                     buffered ? Int64(1) : 0, jitter)
        guard telegram_media_valid_planes(8, &input, 72, &state, 48) == TELEGRAM_RUST_DONE,
              let action = Action(rawValue: state.action) else {
            state.action = Action.failed.rawValue
            state.work = Action.idle.rawValue
            failure = .unavailable
            return .failed
        }
        return action
    }

    public func start() {
        lock.lock()
        step(.start)
        runAndUnlock()
    }

    public func take() -> MediaDecodePrefetched<Element> {
        lock.lock()
        guard state.action != Action.waiting.rawValue else { lock.unlock(); return .waiting }
        defer { runAndUnlock() }
        switch step(.take) {
        case .value: return .value(values.removeFirst())
        case .failed: return .failed(failure ?? .unavailable)
        case .end: return .end
        default: return .waiting
        }
    }

    private func takeLocked(_ event: Event) -> Result<Element?, MediaDecodeError>? {
        switch step(event) {
        case .value: return .success(values.removeFirst())
        case .failed: return .failure(failure ?? .unavailable)
        case .busy: return .failure(.busy)
        case .end: return .success(nil)
        default: return nil
        }
    }

    func takeCached() -> Result<Element?, MediaDecodeError>? {
        lock.lock()
        guard state.action != Action.waiting.rawValue else { lock.unlock(); return nil }
        defer { runAndUnlock() }
        return takeLocked(.take)
    }

    func read(_ reply: @escaping Reply) {
        lock.lock()
        if let value = takeLocked(.subscribe) {
            lock.unlock()
            reply(value)
            pump()
        } else {
            waiter = reply
            runAndUnlock()
        }
    }

    public func seek(to time: Position) { seek(to: time, completion: nil) }

    func seek(to time: Position, completion: ((Bool) -> Void)?) {
        lock.lock()
        guard step(.seek) == .accept else {
            lock.unlock()
            completion?(false)
            return
        }
        let (work, previous) = (retry, seekRequest?.1)
        retry = nil
        failure = nil
        values.removeAll()
        seekRequest = (time, completion)
        lock.unlock()
        work?.cancel()
        previous?(false)
        pump()
    }

    func fail(_ error: MediaDecodeError) {
        lock.lock()
        step(.close)
        let (work, seek, reply) = (retry, seekRequest?.1, waiter)
        retry = nil
        seekRequest = nil
        waiter = nil
        failure = error
        values.removeAll()
        lock.unlock()
        work?.cancel()
        reply?(.failure(error))
        seek?(false)
    }

    public func close() { fail(.closed) }

    private func pump() {
        lock.lock()
        step(.pump)
        runAndUnlock()
    }

    private func runAndUnlock() {
        let seen = state.generation
        switch Action(rawValue: state.work) {
        case .seek:
            guard let seek = seekRequest else {
                lock.unlock()
                return
            }
            seekRequest = nil
            lock.unlock()
            seekInput(seek.0) { [weak self] accepted in
                guard let self else {
                    seek.1?(false)
                    return
                }
                self.lock.lock()
                let result = self.step(accepted ? .sought : .refused, seen)
                if result == .keepValues || result == .failed { self.failure = .rejected }
                self.lock.unlock()
                if result == .failed { self.fail(.rejected) }
                seek.1?(result == .accept)
                self.pump()
            }
        case .read:
            lock.unlock()
            readInput { [weak self] in self?.finish($0, seen) }
        default: lock.unlock()
        }
    }

    private func finish(_ result: Result<Element?, MediaDecodeError>, _ seen: UInt64) {
        lock.lock()
        let event: Event
        switch result {
        case .success(.some): event = .frame
        case .success(nil): event = .end
        case .failure(.busy): event = .busy
        case .failure: event = .failed
        }
        let action = step(event, seen)
        if action == .retry {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                guard self.step(.timer, seen) == .accept else {
                    self.lock.unlock()
                    return
                }
                self.retry = nil
                self.lock.unlock()
                self.pump()
            }
            let delay = state.delay
            retry = work
            lock.unlock()
            DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay, execute: work)
            return
        }
        guard action != .idle else {
            runAndUnlock()
            return
        }
        if action == .value, waiter == nil, case let .success(value?) = result {
            values.append(value)
            runAndUnlock()
            return
        }
        let reply = waiter
        waiter = nil
        if case let .failure(error) = result {
            failure = error
            if action == .failed { values.removeAll() }
        }
        let answer = failure.map { Result<Element?, MediaDecodeError>.failure($0) } ?? result
        runAndUnlock()
        reply?(answer)
    }
}
