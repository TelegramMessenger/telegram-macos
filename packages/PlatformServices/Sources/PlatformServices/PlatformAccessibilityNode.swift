import Foundation

public enum PlatformAccessibilityRole: String {
    case busyIndicator, button, checkBox, group, image, incrementor, link, radioButton, slider, staticText
}

public struct PlatformAccessibilityAction {
    public let name: String
    public let perform: () -> Bool

    public init(_ name: String, perform: @escaping () -> Bool) {
        (self.name, self.perform) = (name, perform)
    }
}

public enum PlatformAccessibilityCommand: CaseIterable { case press, showMenu, increment, decrement, reveal }

public protocol PlatformAccessibilityNode: AnyObject {
    var isElement: Bool { get }
    var role: PlatformAccessibilityRole { get }
    var label: String? { get }
    var value: Any? { get }
    var help: String? { get }
    var isSecure: Bool { get }
    var isEnabled: Bool { get }
    var isSelected: Bool { get }
    var isFocused: Bool { get }
    var screenFrame: CGRect { get }
    var parent: Any? { get }
    var children: [Any]? { get }
    var index: Int { get }
    var actions: [PlatformAccessibilityAction]? { get }
    var commands: [PlatformAccessibilityCommand] { get }
    func perform(_ command: PlatformAccessibilityCommand) -> Bool
    func focusChanged(_ focused: Bool)
}

public extension PlatformAccessibilityNode {
    func accessibilityWrapper() -> AnyObject? {
        let element = Platform.current.accessibility.element(for: self)
        return element === self ? nil : element
    }

    var isElement: Bool { true }
    var label: String? { nil }
    var value: Any? { nil }
    var help: String? { nil }
    var isSecure: Bool { false }
    var isEnabled: Bool { true }
    var isSelected: Bool { false }
    var isFocused: Bool { false }
    var screenFrame: CGRect { CGRect() }
    var children: [Any]? { nil }
    var index: Int { 0 }
    var actions: [PlatformAccessibilityAction]? { nil }
    var commands: [PlatformAccessibilityCommand] { [] }
    func perform(_ command: PlatformAccessibilityCommand) -> Bool { false }
    func focusChanged(_ focused: Bool) {}
}

public extension PlatformAccessibility {
    func element(for node: PlatformAccessibilityNode) -> AnyObject { node }
    func exposed(_ elements: [Any]) -> [Any] { elements }
    func exposedAncestor(of element: Any) -> Any? { element }
    func role(of element: Any) -> PlatformAccessibilityRole? { (element as? PlatformAccessibilityNode)?.role }
    func screenFrame(of element: Any) -> CGRect { (element as? PlatformAccessibilityNode)?.screenFrame ?? CGRect() }
    func spokenText(of element: Any) -> String? { (element as? PlatformAccessibilityNode).flatMap { $0.value as? String ?? $0.label } }
    func children(of element: Any) -> [Any] { (element as? PlatformAccessibilityNode)?.children?.filter { ($0 as? PlatformAccessibilityNode)?.isElement == true } ?? [] }
}
