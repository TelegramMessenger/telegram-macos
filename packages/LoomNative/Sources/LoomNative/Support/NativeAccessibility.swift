import AppKit

public protocol NativeAccessibilityRow: NSView {
    var accessibilityParentForContent: Any { get }
}

public enum TGUIKitAccessibility {
    public static var isEnabled: Bool = true
    public static var modalChildren: ((NSView) -> [NSView]?)?

    public static func removingRepeatedText(_ children: [Any], spoken: [String?]) -> [Any] {
        let spoken = spoken.compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !spoken.isEmpty else {
            return children
        }
        return children.flatMap { child -> [Any] in
            guard let element = child as? NSAccessibilityProtocol, element.accessibilityRole() == .staticText else {
                return [child]
            }
            let text = ((element.accessibilityValue() as? String) ?? element.accessibilityLabel() ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty || !spoken.contains(where: { $0 == text || $0.contains(text) }) {
                return [child]
            }
            guard let textView = child as? TextView else {
                return []
            }
            let links = textView.accessibilityLinkElements
            links.forEach { $0.isLiftedToParent = true }
            return links
        }
    }

    public static func inReadingOrder(_ children: [Any]) -> [Any] {
        guard isEnabled, children.count > 1, children.count <= 64 else {
            return children
        }
        let paneRoles: Set<NSAccessibility.Role> = [.list, .table, .outline, .scrollArea, .browser, .splitGroup, NSAccessibility.Role(rawValue: "AXWebArea")]
        var frames: [CGRect] = []
        for child in children {
            guard let element = child as? NSAccessibilityProtocol else {
                return children
            }
            if let role = element.accessibilityRole(), paneRoles.contains(role) {
                return liftingTopOverlays(children, paneRoles: paneRoles)
            }
            let frame = element.accessibilityFrame()
            guard frame.width >= 1, frame.height >= 1 else {
                return children
            }
            frames.append(frame)
        }
        func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
            return min(a.maxY, b.maxY) - max(a.minY, b.minY) >= min(a.height, b.height) * 0.5
        }
        func sameColumn(_ a: CGRect, _ b: CGRect) -> Bool {
            return min(a.maxX, b.maxX) - max(a.minX, b.minX) >= min(a.width, b.width) * 0.5
        }
        var inverted = false
        outer: for i in frames.indices {
            for j in frames.indices where j > i {
                if frames[j].minY >= frames[i].maxY + 2, sameColumn(frames[i], frames[j]) {
                    inverted = true
                    break outer
                }
            }
        }
        guard inverted else {
            return children
        }
        let order = frames.indices.sorted { lhs, rhs in
            let a = frames[lhs], b = frames[rhs]
            if sameLine(a, b) {
                return a.minX != b.minX ? a.minX < b.minX : lhs < rhs
            }
            return a.midY > b.midY
        }
        return order.map { children[$0] }
    }

    private static func liftingTopOverlays(_ children: [Any], paneRoles: Set<NSAccessibility.Role>) -> [Any] {
        let band: CGFloat = 80
        var result = children
        var index = 0
        while index < result.count {
            guard let pane = result[index] as? NSAccessibilityProtocol, let role = pane.accessibilityRole(), paneRoles.contains(role) else {
                index += 1
                continue
            }
            let paneFrame = pane.accessibilityFrame()
            let lifted = result[(index + 1)...].filter { child in
                guard let element = child as? NSAccessibilityProtocol else {
                    return false
                }
                if let role = element.accessibilityRole(), paneRoles.contains(role) {
                    return false
                }
                let frame = element.accessibilityFrame()
                return frame.width >= 1 && frame.height >= 1 && frame.height <= band
                    && frame.minX >= paneFrame.minX - 1 && frame.maxX <= paneFrame.maxX + 1
                    && frame.maxY <= paneFrame.maxY + 1 && frame.minY >= paneFrame.minY - 1 && paneFrame.maxY - frame.maxY <= band
            }
            guard !lifted.isEmpty else {
                index += 1
                continue
            }
            result.removeAll { child in lifted.contains { $0 as AnyObject === child as AnyObject } }
            result.insert(contentsOf: lifted, at: index)
            index += lifted.count + 1
        }
        return result
    }

    public static func trimmingTrailingChevron(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.last, [">", "›", "→", "❯"].contains(last), result.count > 1 {
            result.removeLast()
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    public static let spokenTextAttribute = NSAttributedString.Key("TGUIKitAccessibilitySpokenText")

    public static func spokenText(_ string: NSAttributedString) -> String {
        let result = NSMutableString(string: string.string)
        var replaced = false
        string.enumerateAttribute(TextInputAttributes.embedded, in: NSMakeRange(0, string.length), options: [.reverse, .longestEffectiveRangeNotRequired]) { value, range, _ in
            if value != nil {
                if let spoken = string.attribute(spokenTextAttribute, at: range.location, effectiveRange: nil) as? String, !string.string.localizedCaseInsensitiveContains(spoken) {
                    result.replaceCharacters(in: range, with: " \(spoken) ")
                    replaced = true
                } else {
                    result.replaceCharacters(in: range, with: "")
                    replaced = true
                }
            }
        }
        var text = result as String
        if replaced {
            text = text.replacingOccurrences(of: "[ \u{2009}\u{200A}\u{202F}]{2,}", with: " ", options: .regularExpression)
            text = text.replacingOccurrences(of: " *\n *", with: "\n", options: .regularExpression)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isVisuallyHidden(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current {
            if candidate.isHidden || candidate.alphaValue <= 0.01 {
                return true
            }
            if let layer = candidate.layer, layer.opacity <= 0.01 {
                return true
            }
            current = candidate.superview
        }
        return false
    }

    public static func parent(of view: NSView, default fallback: () -> Any?) -> Any? {
        guard isEnabled else {
            return nil
        }
        if let row = view.superview as? NativeAccessibilityRow {
            return row.accessibilityParentForContent
        }
        if let row = view.superview as? NSTableRowView {
            return row
        }
        return fallback()
    }
}

public struct AccessibilityIssue: Equatable, CustomStringConvertible {
    public enum Kind: String {
        case unlabeledControl
        case unlabeledImage
        case emptyText
        case unreachableControl
    }

    public let kind: Kind
    public let path: String

    public var description: String {
        return "\(kind.rawValue): \(path)"
    }
}

public enum AccessibilityAudit {
    private static let interactiveRoles: Set<NSAccessibility.Role> = [
        .button, .checkBox, .radioButton, .popUpButton, .menuButton, .link, .slider, .incrementor, .disclosureTriangle,
        .textField, .textArea, .comboBox,
    ]
    private static let minimumImageSide: CGFloat = 12

    public static func audit(_ window: NSWindow) -> [AccessibilityIssue] {
        guard let contentView = window.contentView else {
            return []
        }
        return audit(contentView)
    }

    public static func audit(_ root: NSView) -> [AccessibilityIssue] {
        var issues: [AccessibilityIssue] = []
        var visited = Set<ObjectIdentifier>()
        walkAccessibility(root, path: name(of: root), issues: &issues, visited: &visited, depth: 0)
        walkViews(root, path: name(of: root), representedByAncestor: false, issues: &issues)
        return issues
    }

    public static func elements(_ window: NSWindow) -> [NSAccessibilityProtocol] {
        guard let contentView = window.contentView else {
            return []
        }
        return elements(contentView)
    }

    public static func elements(_ root: NSView) -> [NSAccessibilityProtocol] {
        var result: [NSAccessibilityProtocol] = []
        var visited = Set<ObjectIdentifier>()
        collect(root, into: &result, visited: &visited, depth: 0)
        return result
    }

    private static func collect(_ element: NSAccessibilityProtocol, into result: inout [NSAccessibilityProtocol], visited: inout Set<ObjectIdentifier>, depth: Int) {
        guard depth < 64, visited.insert(ObjectIdentifier(element as AnyObject)).inserted else {
            return
        }
        if element.isAccessibilityElement() {
            result.append(element)
        }
        for child in children(of: element) {
            collect(child, into: &result, visited: &visited, depth: depth + 1)
        }
    }

    private static func walkAccessibility(_ element: NSAccessibilityProtocol, path: String, issues: inout [AccessibilityIssue], visited: inout Set<ObjectIdentifier>, depth: Int) {
        guard depth < 64, visited.insert(ObjectIdentifier(element as AnyObject)).inserted else {
            return
        }
        if element.isAccessibilityElement(), let role = element.accessibilityRole() {
            let label = text(element.accessibilityLabel()) ?? text(element.accessibilityTitle())
            if interactiveRoles.contains(role), label == nil {
                issues.append(AccessibilityIssue(kind: .unlabeledControl, path: path))
            } else if role == .image, label == nil {
                issues.append(AccessibilityIssue(kind: .unlabeledImage, path: path))
            } else if role == .staticText, text(element.accessibilityValue() as? String) == nil, label == nil {
                issues.append(AccessibilityIssue(kind: .emptyText, path: path))
            }
        }
        if element.accessibilityRole() == .scrollBar {
            return
        }
        for child in children(of: element) {
            walkAccessibility(child, path: path + " > " + name(of: child), issues: &issues, visited: &visited, depth: depth + 1)
        }
    }

    private static func walkViews(_ view: NSView, path: String, representedByAncestor: Bool, issues: inout [AccessibilityIssue]) {
        guard !view.isHidden, view.alphaValue > 0 else {
            return
        }
        let isElement = view.isAccessibilityElement()
        if !representedByAncestor, !isElement {
            if let control = view as? Control, control.hasHandlers, control.isEnabled, control.userInteractionEnabled, !control.isAccessibilityDecorative {
                issues.append(AccessibilityIssue(kind: .unreachableControl, path: path))
            } else if let imageView = view as? ImageView, imageView.image != nil, !imageView.isAccessibilityDecorative, imageView.frame.width >= minimumImageSide, imageView.frame.height >= minimumImageSide {
                issues.append(AccessibilityIssue(kind: .unlabeledImage, path: path))
            }
        }
        for subview in view.subviews {
            walkViews(subview, path: path + " > " + name(of: subview), representedByAncestor: representedByAncestor || isElement, issues: &issues)
        }
    }

    private static func children(of element: NSAccessibilityProtocol) -> [NSAccessibilityProtocol] {
        let object = element as AnyObject
        let selector = #selector(NSAccessibilityProtocol.accessibilityChildren)
        guard object.responds(to: selector), let array = object.perform(selector)?.takeUnretainedValue() as? NSArray else {
            return []
        }
        return array.compactMap { $0 as? NSAccessibilityProtocol }
    }

    private static func text(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        return value
    }

    private static func name(of element: Any) -> String {
        let type = String(describing: Swift.type(of: element as AnyObject))
        if let element = element as? NSAccessibilityProtocol, let label = text(element.accessibilityLabel()) {
            return "\(type)(\(label))"
        }
        return type
    }
}
