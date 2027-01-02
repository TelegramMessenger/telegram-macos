import Foundation
import PlatformServices

public final class StandInAccessibility: PlatformAccessibility {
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

    public var caretBlinkInterval: TimeInterval?
    public let reduceMotion = false, reduceTransparency = false, voiceOverEnabled = false, switchControlEnabled = false

    public init() {}

    public func announce(_ text: String) {}
    public func observeDisplayOptions(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    public func observeAssistiveTechnology(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    public static func labels(_ elements: [Any]) -> [String] { elements.map { ($0 as? Node)?.label ?? "?" } }
}
