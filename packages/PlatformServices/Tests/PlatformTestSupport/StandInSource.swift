import Foundation
import PlatformServices

open class StandInSource<State> {
    public var state: State, beforeObserving: (() -> Void)?, duringRead: (() -> Void)?
    public private(set) var cancelled = 0
    private var handlers: [() -> Void] = []

    public init(_ state: State) { self.state = state }

    public func read() -> State {
        let snapshot = state, change = duringRead
        duringRead = nil
        change?()
        return snapshot
    }

    public func observe(_ handler: @escaping () -> Void) -> PlatformObservation {
        beforeObserving?()
        handlers.append(handler)
        return PlatformBlockObservation { [weak self] in self?.cancelled += 1 }
    }

    public func emitChange(_ updated: State? = nil) {
        if let updated { state = updated }
        handlers.forEach { $0() }
    }
}

open class StandInAccessibilitySource: StandInSource<DesktopAccessibilityState> {
    public final class Node: PlatformAccessibilityNode {
        public let label: String?
        public let role: PlatformAccessibilityRole
        public let value: Any?
        public let isElement: Bool
        public let screenFrame: CGRect
        public let parent: Any? = nil
        public var makeChildren: () -> [Any]
        public var children: [Any]? { makeChildren() }

        public init(_ label: String?, _ role: PlatformAccessibilityRole = .group, value: Any? = nil, isElement: Bool = true,
                    screenFrame: CGRect = .zero, children: @escaping () -> [Any] = { [] }) {
            self.label = label
            self.role = role
            self.value = value
            self.isElement = isElement
            self.screenFrame = screenFrame
            makeChildren = children
        }
    }

    public private(set) var announcements: [String] = []

    public override init(_ state: DesktopAccessibilityState = DesktopAccessibilityState()) { super.init(state) }

    public func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation { observe(handler) }
    public func announce(_ text: String) { announcements.append(text) }
    public static func labels(_ elements: [Any]) -> [String] { elements.map { ($0 as? Node)?.label ?? "?" } }
}

public final class StandInAccessibility: StandInAccessibilitySource, DesktopAccessibilitySource {
    public func currentState() -> DesktopAccessibilityState { read() }
}

open class StandInDisplaySource<Monitor>: StandInSource<[Monitor]> {
    public func currentMonitors() -> [Monitor] { read() }
    public func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation { observe(handler) }
}
