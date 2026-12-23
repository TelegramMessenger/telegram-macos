import Foundation

public final class PlatformReply<Answer> {
    private let fallback: Answer
    private let lock = NSLock()
    private var send: ((Answer) -> Void)?

    public init(fallback: Answer, _ send: @escaping (Answer) -> Void) {
        (self.fallback, self.send) = (fallback, send)
    }

    deinit { self(fallback) }

    public func callAsFunction(_ answer: Answer) {
        let send = lock.withLock {
            defer { self.send = nil }
            return self.send
        }
        guard let send else { return }
        if Thread.isMainThread { send(answer) } else { DispatchQueue.main.async { send(answer) } }
    }
}
