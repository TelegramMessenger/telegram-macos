import Foundation

public final class ImageDecodeTask {
    private let lock = NSLock()
    private var cancellation: (() -> Void)?

    init(cancellation: @escaping () -> Void) {
        self.cancellation = cancellation
    }

    public func cancel() {
        lock.lock()
        let cancellation = self.cancellation
        self.cancellation = nil
        lock.unlock()
        cancellation?()
    }

    func detach() -> (() -> Void)? {
        lock.lock()
        defer { lock.unlock() }
        let cancellation = self.cancellation
        self.cancellation = nil
        return cancellation
    }

    deinit { cancel() }
}
