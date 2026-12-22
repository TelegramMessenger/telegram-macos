import Foundation

public final class DocumentReceivedPDFSurfaceLease<Surface> {
    private let lock = NSLock()
    private let lifetime: TimeInterval
    private var surface: Surface?
    private var request: Int64?
    private var acknowledged = false
    private var generation: UInt64 = 0
    private var expiry: DispatchWorkItem?

    public init(lifetime: TimeInterval = 1) {
        self.lifetime = lifetime
    }

    deinit { expiry?.cancel() }

    public func store(_ surface: Surface, request: Int64) {
        lock.lock()
        generation &+= 1
        let generation = self.generation
        expiry?.cancel()
        self.surface = surface
        self.request = request
        acknowledged = false
        let expiry = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            if self.generation == generation {
                self.surface = nil
                self.request = nil
                self.acknowledged = false
                self.expiry = nil
            }
            self.lock.unlock()
        }
        self.expiry = expiry
        lock.unlock()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + lifetime, execute: expiry)
    }

    public func acknowledge(request: Int64) {
        lock.lock()
        if self.request == request { acknowledged = true }
        lock.unlock()
    }

    public func take(if available: (Surface) -> Bool) -> Surface? {
        lock.lock()
        defer { lock.unlock() }
        guard acknowledged, let surface, available(surface) else { return nil }
        generation &+= 1
        expiry?.cancel()
        expiry = nil
        self.surface = nil
        request = nil
        acknowledged = false
        return surface
    }

    public func clear() {
        lock.lock()
        generation &+= 1
        expiry?.cancel()
        expiry = nil
        surface = nil
        request = nil
        acknowledged = false
        lock.unlock()
    }
}
