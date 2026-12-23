package enum ModelPreviewBubbleInput {
    case press(control: Bool)
    case release(control: Bool, clickCount: Int)
    case magnify

    package enum Action: Equatable {
        case passThrough, consume, deliver, fetch, fallback
    }

    package func action(hasSource: Bool, failed: Bool, activate: () -> Bool) -> Action {
        switch self {
        case .press(false):
            return activate() && !failed ? .deliver : .consume
        case let .release(false, clickCount) where clickCount <= 1:
            guard hasSource else { return .fetch }
            return failed ? .fallback : .consume
        case .magnify:
            return activate() ? .deliver : .passThrough
        default:
            return .passThrough
        }
    }
}

package struct ModelPreviewHover {
    package enum Event {
        case entered, exited(interacting: Bool), interactionEnded, windowDetached
    }

    package enum Action: Equatable {
        case attach, detach, keep
    }

    package private(set) var isInside = false

    package init() {}

    package mutating func update(_ event: Event) -> Action {
        switch event {
        case .entered:
            isInside = true
            return .attach
        case let .exited(interacting):
            isInside = false
            return interacting ? .keep : .detach
        case .interactionEnded:
            return isInside ? .keep : .detach
        case .windowDetached:
            isInside = false
            return .detach
        }
    }
}

package final class ModelPreviewLiveOwner<Owner: AnyObject> {
    private weak var current: Owner?

    package init() {}

    package func transfer(to owner: Owner, detach: (Owner) -> Void) {
        if let current, current !== owner { detach(current) }
        current = owner
    }

    package func release(_ owner: Owner) -> Bool {
        guard current === owner else { return false }
        current = nil
        return true
    }
}
