import Foundation
import CoreMedia

public enum MediaDecodePrefetched<Element> {
    case value(Element)
    case waiting
    case end
    case failed(MediaDecodeError)
}

public final class MediaDecodePrefetch<Element> {
    private let lock = NSLock()
    private let capacity: Int
    private let read: (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void
    private let seekInput: (CMTime, @escaping (Bool) -> Void) -> Void
    private var values: [Element] = []
    private var active = false
    private var pending = false
    private var ended = false
    private var failure: MediaDecodeError?
    private var generation: UInt64 = 0
    private var seekTime: CMTime?
    private var busy = MediaDecodeBackoff(initial: 0.002, maximum: 0.032)

    public init(capacity: Int, read: @escaping (@escaping (Result<Element?, MediaDecodeError>) -> Void) -> Void, seek: @escaping (CMTime, @escaping (Bool) -> Void) -> Void) {
        self.capacity = max(1, min(32, capacity))
        self.read = read
        self.seekInput = seek
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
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

    public func seek(to time: CMTime) {
        lock.lock()
        guard active else { lock.unlock(); return }
        generation &+= 1
        values.removeAll()
        failure = nil
        ended = false
        seekTime = time
        lock.unlock()
        pump()
    }

    public func close() {
        lock.lock()
        active = false
        generation &+= 1
        values.removeAll()
        seekTime = nil
        failure = .closed
        lock.unlock()
    }

    private func pump() {
        lock.lock()
        guard active, !pending, failure == nil else { lock.unlock(); return }
        let current = generation
        if let time = seekTime {
            seekTime = nil
            pending = true
            lock.unlock()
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
        guard !ended, values.count < capacity else { lock.unlock(); return }
        pending = true
        lock.unlock()
        read { [weak self] result in
            guard let self else { return }
            self.lock.lock()
            if current == self.generation, self.active, case .failure(.busy) = result {
                let delay = self.busy.next()
                self.lock.unlock()
                DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    self.lock.lock()
                    self.pending = false
                    self.lock.unlock()
                    self.pump()
                }
                return
            }
            self.pending = false
            self.busy.reset()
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
