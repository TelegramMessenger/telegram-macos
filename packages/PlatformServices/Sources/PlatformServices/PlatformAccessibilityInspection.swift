import Foundation

public struct PlatformInspectedAction {
    public enum Outcome { case done, sent, failed }

    public let name: String
    public let perform: () -> Outcome

    public init(_ name: String, perform: @escaping () -> Outcome) {
        (self.name, self.perform) = (name, perform)
    }
}

public enum PlatformScrollDirection: String { case up, down, top, bottom }

public enum PlatformScrollOutcome { case unavailable, empty, unknownDirection, moved, unmoved, atEnd }

public protocol PlatformInspectedElement {
    var pathStep: [AnyObject] { get }
    var containers: [AnyObject] { get }
    var windowFrame: CGRect? { get }
    var isOnScreen: Bool { get }
    func isVisible(within bounds: CGRect?) -> Bool
    func isInside(_ ancestor: AnyObject) -> Bool
    var isElement: Bool { get }
    var role: String { get }
    var label: String? { get }
    var title: String? { get }
    var value: Any? { get }
    var identifier: String? { get }
    var placeholder: String? { get }
    var isEnabled: Bool { get }
    var isSelected: Bool { get }
    var isExpanded: Bool { get }
    var isFocused: Bool { get }
    var rows: (total: Int, visible: Int)? { get }
    var parent: AnyObject? { get }
    var children: [AnyObject] { get }
    var actions: [PlatformInspectedAction] { get }
    func press() -> Bool
    func click() -> Bool
    func focus()
    func setNumber(_ number: Double) -> Bool
    func replaceText(with text: String) -> Bool
    func scroll(_ direction: PlatformScrollDirection?) -> PlatformScrollOutcome
}

public extension PlatformAccessibility {
    func inspect(_ object: AnyObject) -> PlatformInspectedElement? { (object as? PlatformAccessibilityNode).map(InspectedNode.init) }
}

private struct InspectedNode: PlatformInspectedElement {
    static let maximumContainers = 128

    let node: PlatformAccessibilityNode

    var pathStep: [AnyObject] { node.parent is PlatformHost ? containers.reversed() : [node] }

    var containers: [AnyObject] {
        var chain: [AnyObject] = [node]
        while chain.count < Self.maximumContainers, let next = chain.last.flatMap(container) { chain.append(next) }
        return chain
    }

    private func container(of object: AnyObject) -> AnyObject? {
        if let node = object as? PlatformAccessibilityNode { return node.parent.map { $0 as AnyObject } }
        guard let host = object as? PlatformHost else { return nil }
        return host.parentHost ?? host.hostWindow
    }

    private var hosts: [PlatformHost] { containers.compactMap { $0 as? PlatformHost } }
    var windowFrame: CGRect? { hosts.first?.hostWindow?.frame }
    var isOnScreen: Bool { hosts.first.map { $0.hostWindow != nil && !$0.isConcealed } ?? true }

    func isVisible(within bounds: CGRect?) -> Bool {
        if let host = node.parent as? PlatformHost {
            guard !host.isConcealed, host.hostWindow == nil || !NSIsEmptyRect(host.exposedBounds), hosts.allSatisfy({ $0.alphaValue >= 0.01 }) else { return false }
        }
        let frame = node.screenFrame.normalized
        guard let bounds, !NSIsEmptyRect(frame) else { return true }
        return NSIntersectsRect(frame, bounds)
    }

    func isInside(_ ancestor: AnyObject) -> Bool {
        let chain = containers
        return chain.count == Self.maximumContainers || chain.contains { $0 === ancestor }
    }

    var isElement: Bool { node.isElement }

    var role: String {
        if node.isSecure { return "secure_field" }
        switch node.role {
        case .busyIndicator: return "progress"
        case .button: return "button"
        case .checkBox: return "checkbox"
        case .group: return "group"
        case .image: return "image"
        case .incrementor: return "stepper"
        case .link: return "link"
        case .radioButton: return "radio"
        case .slider: return "slider"
        case .staticText: return "text"
        }
    }

    var label: String? { node.label }
    var title: String? { nil }
    var value: Any? { node.isSecure ? nil : node.value }
    var identifier: String? { nil }
    var placeholder: String? { nil }
    var isEnabled: Bool { node.isEnabled }
    var isSelected: Bool { node.isSelected }
    var isExpanded: Bool { false }
    var isFocused: Bool { node.isFocused }
    var rows: (total: Int, visible: Int)? { nil }
    var parent: AnyObject? { container(of: node) }
    var children: [AnyObject] { node.children?.compactMap { $0 as? PlatformAccessibilityNode } ?? [] }

    var actions: [PlatformInspectedAction] {
        node.actions?.map { action in PlatformInspectedAction(action.name) { action.perform() ? .done : .failed } } ?? []
    }

    func press() -> Bool { node.commands.contains(.press) && node.perform(.press) }
    func click() -> Bool { false }
    func focus() { node.focusChanged(true) }
    func setNumber(_ number: Double) -> Bool { false }
    func replaceText(with text: String) -> Bool { false }
    func scroll(_ direction: PlatformScrollDirection?) -> PlatformScrollOutcome { .unavailable }
}
