import Foundation
import FocusFilterCore
import MacExtensionServices

public protocol FocusFilterChangeChannel {
    func observe(_ changed: @escaping () -> Void) -> any FocusFilterObservation
    func postChange()
}

public final class DistributedFocusFilterChanges: FocusFilterChangeChannel {
    private let name: Notification.Name

    public init(name: String) {
        self.name = Notification.Name(name)
    }

    public func observe(_ changed: @escaping () -> Void) -> any FocusFilterObservation {
        FocusFilterObservationToken(MacExtensionServices.observe(name, changed: changed))
    }

    public func postChange() {
        MacExtensionServices.post(name)
    }
}

public final class FocusFilterObservationToken: FocusFilterObservation {
    private let lock = NSLock()
    private var cancellation: (() -> Void)?

    public init(_ cancellation: @escaping () -> Void) {
        self.cancellation = cancellation
    }

    public func invalidate() {
        lock.lock()
        let cancellation = self.cancellation
        self.cancellation = nil
        lock.unlock()
        cancellation?()
    }

    deinit {
        invalidate()
    }
}
