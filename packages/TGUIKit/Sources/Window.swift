import AppKit
import LoomNavigation

public enum SwipeState {
    case start(controller: ViewController)
    case swiping(delta: CGFloat, controller: ViewController)
    case success(delta: CGFloat, controller: ViewController)
    case failed(delta: CGFloat, controller: ViewController)

    public var delta: CGFloat {
        switch self {
        case let .swiping(delta, _), let .success(delta, _), let .failed(delta, _):
            return delta
        default:
            return 0
        }
    }
    var controller: ViewController {
        switch self {
        case let .start(controller):
            return controller
        case let .success(_, controller), let .failed(_, controller), let .swiping(_, controller):
            return controller
        }
    }
}

public enum SwipeDirection {
    case left(SwipeState)
    case right(SwipeState)
    case none

    func withAdditionalDelta(_ deltaX: CGFloat, _ force: Bool = false) -> SwipeDirection {
        switch self {
        case let .left(state):
            switch state {
            case let .swiping(delta, controller):
                return .left(.swiping(delta: force ? deltaX : delta + deltaX, controller: controller))
            case let .start(controller):
                return .left(.swiping(delta: 0, controller: controller))
            default:
                return self
            }
        case let .right(state):
            switch state {
            case let .swiping(delta, controller):
                return .right(.swiping(delta: force ? deltaX : delta - deltaX, controller: controller))
            case let .start(controller):
                return .right(.swiping(delta: 0, controller: controller))
            default:
                return self
            }
        default:
            return self
        }
    }

    public var delta: CGFloat {
        switch self {
        case let .left(state), let .right(state):
            return state.delta
        case .none:
            return 0
        }
    }

    func withUpdatedSuccessOrFail(_ width: CGFloat) -> SwipeDirection {
        switch self {
        case let .left(state):
            return .left(abs(state.delta) > width / 4 ? .success(delta: state.delta, controller: state.controller) : .failed(delta: state.delta, controller: state.controller))
        case let .right(state):
            return .right(abs(state.delta) > width / 4 ? .success(delta: state.delta, controller: state.controller) : .failed(delta: state.delta, controller: state.controller))
        default:
            return self
        }
    }
}

public enum SwipeHandlerResult {
    case success(ViewController)
    case failed
    case nothing
    case deltaUpdated(available: CGFloat)
}

class SwipeHandler : Comparable {
    let handler:(SwipeDirection, Bool)->SwipeHandlerResult
    let object:WeakReference<NSView>
    let priority:HandlerPriority
    let prefersEasySwipe: () -> Bool

    init(_ handler:@escaping(SwipeDirection, Bool)->SwipeHandlerResult, _ object:NSView, _ priority:HandlerPriority, _ prefersEasySwipe: @escaping () -> Bool) {
        self.prefersEasySwipe = prefersEasySwipe
        self.handler = handler
        self.object = WeakReference(value: object)
        self.priority = priority
    }
}
func ==(lhs: SwipeHandler, rhs: SwipeHandler) -> Bool {
    return lhs.priority == rhs.priority
}
func <(lhs: SwipeHandler, rhs: SwipeHandler) -> Bool {
    return lhs.priority < rhs.priority
}

public typealias SwipeIdentifier = String

private final class NavigationSwipeRouting: WindowSwipeRouting {
    private var swipeHandlers: [SwipeIdentifier: SwipeHandler] = [:]
    private var swipeState: [SwipeIdentifier: SwipeDirection] = [:]
    private var pendingSwipeStart = false

    var hasHandlers: Bool { !swipeHandlers.isEmpty }

    func removeHandlers(for object: NSObject) {
        swipeHandlers = swipeHandlers.filter {
            $0.value.object.value !== object && $0.value.object.value != nil
        }
    }

    func removeReleasedHandlers() {
        swipeHandlers = swipeHandlers.filter { $0.value.object.value != nil }
    }

    func blocksNavigationSwipe(in window: Window) -> Bool {
        (window.contentView != nil && hasPopover(window)) || contextMenuOnScreen()
    }

    func handleScroll(_ event: NSEvent, blocksNavigation: Bool) {
        switch event.phase {
        case NSEvent.Phase.began:
            pendingSwipeStart = true
            startSwiping(event, blocksNavigation: blocksNavigation)
        case NSEvent.Phase.stationary:
            break
        case NSEvent.Phase.changed:
            if swipeState.isEmpty && pendingSwipeStart {
                startSwiping(event, blocksNavigation: blocksNavigation)
            }
            proccessSwiping(event)
        case NSEvent.Phase.ended:
            pendingSwipeStart = false
            stopSwiping(event)
        case NSEvent.Phase.cancelled:
            pendingSwipeStart = false
            stopSwiping(event)
        case NSEvent.Phase.mayBegin:
            break
        default:
            break
        }

    }

    func handleRightMouseDown(_ event: NSEvent) {
        if !swipeState.isEmpty {
            stopSwiping(event)
        }
    }

    func add(swipe handler:@escaping(SwipeDirection, Bool) -> SwipeHandlerResult, with object:NSView, identifier: SwipeIdentifier, priority:HandlerPriority = .low, prefersEasySwipe: @escaping () -> Bool) -> Void {
        swipeHandlers[identifier] = SwipeHandler(handler, object, priority, prefersEasySwipe)
    }

    private func scrollDeltaXAfterInvertion(_ value: CGFloat) -> CGFloat {
        var deltaX: CGFloat = 0
        let isInverted: Bool = System.isScrollInverted

        if !isInverted {
            deltaX = -value
        } else {
            deltaX = value
        }
        return deltaX
    }

    private func startSwiping(_ event: NSEvent, blocksNavigation: Bool) {
        let absX = abs(event.scrollingDeltaX)
        let absY = abs(event.scrollingDeltaY)
        if absX == 0 && absY == 0 {
            return
        }
        pendingSwipeStart = false
        let isStrict = event.phase == .began && absY == 0
        let isEasy = absX > absY * 1.5 && absX >= 1
        if isStrict || isEasy {
            for (key, swipe) in swipeHandlers.sorted(by: { $0.value.priority > $1.value.priority }) {
                if let view = swipe.object.value, view._mouseInside(), isStrict || swipe.prefersEasySwipe() {
                    if blocksNavigation, view is LoomNavigationStage { continue }
                    if scrollDeltaXAfterInvertion(event.scrollingDeltaX) > 0 {
                        let result = swipe.handler(.left(.start(controller: ViewController())), true)
                        switch result {
                        case let .success(controller):
                            swipeState[key] = .left(.start(controller: controller))
                            (view as? LoomNavigationStage)?.startTrackingSwipe(at: event.timestamp)
                            break
                        default:
                            break
                        }
                    } else {
                        let result = swipe.handler(.right(.start(controller: ViewController())), true)
                        switch result {
                        case let .success(controller):
                            swipeState[key] = .right(.start(controller: controller))
                            break
                        default:
                            break
                        }
                    }
                }
            }
        }

    }
    private func stopSwiping(_ event: NSEvent) {
        for (key, swipe) in swipeState {
            if let handler = swipeHandlers[key], let view = handler.object.value {
                if let stage = view as? LoomNavigationStage, !stage.swipeBackUsesDistanceThreshold, case let .left(state) = swipe {
                    let cancelled = event.phase.contains(.cancelled)
                    let commit = stage.shouldCommitSwipe(distance: state.delta, at: event.timestamp, cancelled: cancelled)
                        || (!cancelled && handler.prefersEasySwipe() && state.delta > min(160, view.frame.width / 4))
                    let result: SwipeState = commit ? .success(delta: state.delta, controller: state.controller) : .failed(delta: state.delta, controller: state.controller)
                    _ = handler.handler(.left(result), true)
                } else {
                    _ = handler.handler(swipe.withUpdatedSuccessOrFail(view.frame.width), true)
                }
            }
        }
        swipeState.removeAll()
    }

    private func proccessSwiping(_ event: NSEvent) -> Void {
        let copy = self.swipeState
        for (key, swipe) in copy {
            if let handler = swipeHandlers[key], let value = handler.object.value, value._mouseInside() {
                let deltaX: CGFloat = scrollDeltaXAfterInvertion(event.scrollingDeltaX)
                if case .left = swipe {
                    (value as? LoomNavigationStage)?.trackSwipe(delta: deltaX, at: event.timestamp)
                }

                let newState = swipe.withAdditionalDelta(deltaX)
                let result = handler.handler(newState, true)
                switch result {
                case let .deltaUpdated(available):
                    swipeState[key] = swipe.withAdditionalDelta(available, true)
                default:
                    swipeState[key] = newState
                }
                break
            }
        }
    }

    func abortSwiping() -> Void {
        pendingSwipeStart = false
        let copy = self.swipeState
        for (key, swipe) in copy {
            switch swipe {
            case let .left(state):
                let swipe: SwipeDirection = .left(.failed(delta: state.delta, controller: state.controller))
                if let handler = swipeHandlers[key] {
                    _ = handler.handler(swipe, false)
                }
                self.swipeState.removeValue(forKey: key)
            case let .right(state):
                let swipe: SwipeDirection = .right(.failed(delta: state.delta, controller: state.controller))
                if let handler = swipeHandlers[key] {
                    _ = handler.handler(swipe, false)
                }
            default:
                break
            }
        }
        self.swipeState.removeAll()
    }

    var inLiveSwiping: Bool {
        return !swipeState.isEmpty
    }

}

public extension Window {
    var titleView: NSView? {
        return self.standardWindowButton(.closeButton)?.superview
    }

    func add(swipe handler: @escaping (SwipeDirection, Bool) -> SwipeHandlerResult, with object: NSView, identifier: SwipeIdentifier, priority: HandlerPriority = .low, prefersEasySwipe: @escaping () -> Bool = { false }) {
        let routing: NavigationSwipeRouting
        if let current = swipeRouting as? NavigationSwipeRouting {
            routing = current
        } else {
            routing = NavigationSwipeRouting()
            swipeRouting = routing
        }
        routing.add(swipe: handler, with: object, identifier: identifier, priority: priority, prefersEasySwipe: prefersEasySwipe)
    }
}
