import Foundation

public struct PlatformNetworkPath: Equatable {
    public let isConnected, isMetered: Bool

    public init(isConnected: Bool, isMetered: Bool) {
        (self.isConnected, self.isMetered) = (isConnected, isMetered)
    }

    public static let unknown = PlatformNetworkPath(isConnected: true, isMetered: true)
}

public protocol PlatformNetwork: AnyObject {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation
}

final class UnknownNetwork: PlatformNetwork {
    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        let watch = PlatformNetworkWatch(queue: queue, handler: handler)
        watch.refresh { $0(.unknown) }
        return watch
    }
}

public final class PlatformNetworkWatch: PlatformObservation {
    private let queue: DispatchQueue
    private let lock = NSLock()
    private var handler: ((PlatformNetworkPath) -> Void)?
    private var changes: PlatformObservation?
    private var path: PlatformNetworkPath?
    private var lastRequest: UInt64 = 0

    public init(queue: DispatchQueue, handler: @escaping (PlatformNetworkPath) -> Void) {
        self.queue = queue
        self.handler = handler
    }

    deinit { cancel() }

    public func follow(_ changes: PlatformObservation) {
        let unused: PlatformObservation? = lock.withLock {
            guard handler != nil else { return changes }
            defer { self.changes = changes }
            return self.changes
        }
        unused?.cancel()
    }

    public func refresh(_ read: (_ reply: @escaping (PlatformNetworkPath) -> Void) -> Void) {
        let request: UInt64 = lock.withLock {
            lastRequest += 1
            return lastRequest
        }
        read { [weak self, queue] path in
            queue.async { [weak self] in self?.deliver(path, for: request) }
        }
    }

    public func cancel() {
        let changes: PlatformObservation? = lock.withLock {
            defer { (self.changes, handler) = (nil, nil) }
            return self.changes
        }
        changes?.cancel()
    }

    private func deliver(_ path: PlatformNetworkPath, for request: UInt64) {
        let handler: ((PlatformNetworkPath) -> Void)? = lock.withLock {
            guard request == lastRequest, path != self.path else { return nil }
            self.path = path
            return self.handler
        }
        handler?(path)
    }
}
