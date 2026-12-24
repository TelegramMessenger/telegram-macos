public final class CallWindowTransition {
    private var cancellation: (() -> Void)?

    private init(cancel: @escaping () -> Void) {
        cancellation = cancel
    }

    @discardableResult
    public static func begin(animate: (@escaping () -> Void) -> Void, cancel: @escaping () -> Void,
                             completion: @escaping () -> Void) -> CallWindowTransition? {
        let transition = CallWindowTransition(cancel: cancel)
        animate {
            guard transition.cancellation != nil else { return }
            transition.cancellation = nil
            completion()
        }
        return transition.cancellation == nil ? nil : transition
    }

    public static func dismiss(animate: (@escaping () -> Void) -> Void, follow: () -> Void,
                               hide: () -> Void, completion: @escaping () -> Void) {
        var hidden = false
        var finished = false
        animate {
            guard !finished else { return }
            finished = true
            if hidden { completion() }
        }
        if !finished { follow() }
        hide()
        hidden = true
        if finished { completion() }
    }

    public func cancel() {
        let stop = cancellation
        cancellation = nil
        stop?()
    }
}
