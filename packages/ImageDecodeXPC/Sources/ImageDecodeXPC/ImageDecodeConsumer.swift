import Foundation

public final class ImageDecodeConsumer {
    private let lock = NSLock()
    private var release: (() -> Void)?

    init(release: @escaping () -> Void) { self.release = release }

    public func invalidate() {
        lock.lock()
        let release = self.release
        self.release = nil
        lock.unlock()
        release?()
    }

    deinit { invalidate() }
}
