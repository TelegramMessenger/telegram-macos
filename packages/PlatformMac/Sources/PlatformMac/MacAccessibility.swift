import AppKit
import PlatformServices

private let roles: [PlatformAccessibilityRole: NSAccessibility.Role] = [
    .busyIndicator: .busyIndicator, .button: .button, .checkBox: .checkBox, .group: .group, .image: .image, .incrementor: .incrementor, .link: .link,
    .radioButton: .radioButton, .slider: .slider, .staticText: .staticText
]

private let commandNames: [PlatformAccessibilityCommand: NSAccessibility.Action] = [
    .press: .press, .showMenu: .showMenu, .increment: .increment, .decrement: .decrement, .reveal: .init(rawValue: "AXScrollToVisible")
]

public extension NSAccessibility.Role {
    init(_ role: PlatformAccessibilityRole) { self = roles[role] ?? .group }
}

public extension NSAccessibilityCustomAction {
    convenience init(_ action: PlatformAccessibilityAction) { self.init(name: action.name, handler: action.perform) }
}

extension MacWorkspace {
    func post(_ change: PlatformAccessibilityTextChange, for element: AnyObject) {
        let notification: NSAccessibility.Notification
        switch change {
        case .selectedTextChanged: notification = .selectedTextChanged
        case .valueChanged: notification = .valueChanged
        }
        NSAccessibility.post(element: element, notification: notification)
    }

    func element(for node: PlatformAccessibilityNode) -> AnyObject { MacAccessibilityElement(node) }
    func exposed(_ elements: [Any]) -> [Any] { NSAccessibility.unignoredChildren(from: elements) }
    func exposedAncestor(of element: Any) -> Any? { NSAccessibility.unignoredAncestor(of: element) }
    func role(of element: Any) -> PlatformAccessibilityRole? {
        let role = (element as? NSAccessibilityProtocol)?.accessibilityRole()
        return roles.first { $0.value == role }?.key
    }
    func screenFrame(of element: Any) -> CGRect { (element as? NSAccessibilityProtocol)?.accessibilityFrame() ?? .zero }
    func spokenText(of element: Any) -> String? { (element as? NSAccessibilityProtocol).flatMap { $0.accessibilityValue() as? String ?? $0.accessibilityLabel() } }
    func children(of element: Any) -> [Any] { (element as? NSAccessibilityProtocol)?.accessibilityChildren()?.filter { ($0 as? NSAccessibilityProtocol)?.isAccessibilityElement() == true } ?? [] }
}

private final class MacAccessibilityElement: NSAccessibilityElement {
    private weak var node: PlatformAccessibilityNode?

    init(_ node: PlatformAccessibilityNode) {
        self.node = node
        super.init()
    }

    override func isAccessibilityElement() -> Bool { node?.isElement == true }
    override func accessibilityRole() -> NSAccessibility.Role? { node.map { NSAccessibility.Role($0.role) } }
    override func accessibilityLabel() -> String? { node?.label }
    override func accessibilityValue() -> Any? { node?.value }
    override func accessibilityHelp() -> String? { node?.help }
    override func isAccessibilityEnabled() -> Bool { node?.isEnabled == true }
    override func isAccessibilitySelected() -> Bool { node?.isSelected == true }
    override func isAccessibilityFocused() -> Bool { node?.isFocused == true || super.isAccessibilityFocused() }
    override func accessibilityFrame() -> NSRect { node?.screenFrame ?? .zero }
    override func accessibilityParent() -> Any? { node?.parent }
    override func accessibilityChildren() -> [Any]? { node?.children }
    override func accessibilityIndex() -> Int { node?.index ?? 0 }
    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? { node?.actions?.map(NSAccessibilityCustomAction.init) }
    override func accessibilityPerformPress() -> Bool { node?.perform(.press) == true }
    override func accessibilityPerformShowMenu() -> Bool { node?.perform(.showMenu) == true }
    override func accessibilityPerformIncrement() -> Bool { node?.perform(.increment) == true }
    override func accessibilityPerformDecrement() -> Bool { node?.perform(.decrement) == true }
    override func accessibilityActionNames() -> [NSAccessibility.Action] { node?.commands.compactMap { commandNames[$0] } ?? [] }

    override func setAccessibilityFocused(_ focused: Bool) {
        node?.focusChanged(focused)
        super.setAccessibilityFocused(focused)
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if let command = commandNames.first(where: { $0.value == action })?.key { _ = node?.perform(command) }
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        let command: PlatformAccessibilityCommand
        switch selector {
        case #selector(accessibilityPerformPress): command = .press
        case #selector(accessibilityPerformShowMenu): command = .showMenu
        case #selector(accessibilityPerformIncrement): command = .increment
        case #selector(accessibilityPerformDecrement): command = .decrement
        default: return super.isAccessibilitySelectorAllowed(selector)
        }
        return node?.commands.contains(command) == true && super.isAccessibilitySelectorAllowed(selector)
    }
}
