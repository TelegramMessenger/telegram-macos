import Localization
import AppKit

public struct AXAgentRoot {
    public let object: NSObject
    public let screen: [String]

    public init(_ object: NSObject, screen: [String] = []) {
        self.object = object
        self.screen = screen
    }
}

public struct AXAgentOptions {
    public var maxNodes: Int
    public var maxChars: Int
    public var maxVisits: Int
    public var maxDepth: Int
    public var excluded: [NSObject]
    public var extraWords: [String]

    public init(maxNodes: Int = 150, maxChars: Int = 12_000, maxVisits: Int = 6_000, maxDepth: Int = 60, excluded: [NSObject] = [], extraWords: [String] = []) {
        self.maxNodes = maxNodes
        self.maxChars = maxChars
        self.maxVisits = maxVisits
        self.maxDepth = maxDepth
        self.excluded = excluded
        self.extraWords = extraWords
    }
}

public struct AXAgentNode {
    public let id: String
    public let role: String
    public let label: String?
    public let value: String?
    public let states: [String]
    public let actions: [String]
    public let custom: [String]
    public let depth: Int
    public let hint: String?
    public let blocked: String?

    public var line: String {
        var text = String(repeating: "  ", count: min(depth, 12)) + "[\(id)] \(role)"
        if let label, !label.isEmpty {
            text += " “\(label)”"
        }
        if let value, !value.isEmpty {
            text += " = \(value)"
        }
        if !states.isEmpty {
            text += " (" + states.joined(separator: ", ") + ")"
        }
        if let hint {
            text += " — " + hint
        }
        let all = actions + custom.map { "action: \($0)" }
        if let blocked {
            text += " {blocked: \(blocked)}"
        } else if !all.isEmpty {
            text += " {" + all.joined(separator: ", ") + "}"
        }
        return text
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["id": id, "role": role, "depth": depth]
        if let label {
            object["label"] = label
        }
        if let value {
            object["value"] = value
        }
        if !states.isEmpty {
            object["states"] = states
        }
        if !actions.isEmpty {
            object["actions"] = actions
        }
        if !custom.isEmpty {
            object["custom_actions"] = custom
        }
        if let hint {
            object["hint"] = hint
        }
        if let blocked {
            object["blocked"] = blocked
        }
        return object
    }
}

public struct AXAgentSnapshot {
    public let generation: Int
    public let nodes: [AXAgentNode]
    public let truncated: Bool
    public let visited: Int
    public let milliseconds: Double

    public var outline: String {
        return nodes.map(\.line).joined(separator: "\n")
    }
}

public enum AXAgentError: Error, Equatable {
    case stale(String)
    case invalid(String)
    case unsupported(String)
    case refused(String)
    case failed(String)

    public var text: String {
        switch self {
        case let .stale(text), let .invalid(text), let .unsupported(text), let .refused(text), let .failed(text):
            return text
        }
    }
}

public struct AXAgentTarget {
    public let id: String
    public let object: NSObject
    public let info: AXAgentElementInfo
    public let custom: [String]
    public let enabled: Bool
}

public final class AXAgentEngine {
    public static let shared = AXAgentEngine()

    private final class Entry {
        weak var object: NSObject?
        let role: String
        let label: String?
        let screen: [String]

        init(object: NSObject, role: String, label: String?, screen: [String]) {
            self.object = object
            self.role = role
            self.label = label
            self.screen = screen
        }
    }

    public private(set) var generation = 0
    private var entries: [Int: Entry] = [:]

    public init() {}

    public static func className(_ object: AnyObject) -> String {
        return String(reflecting: type(of: object))
    }

    static func placeholder(_ object: NSObject) -> String? {
        if let field = object as? NSTextField, let placeholder = text(field.placeholderString) {
            return placeholder
        }
        if let view = object as? NSView {
            return text(view.accessibilityPlaceholderValue())
        }
        if let element = object as? NSAccessibilityElement {
            return text(element.accessibilityPlaceholderValue())
        }
        return nil
    }

    public static func text(_ value: Any?) -> String? {
        let raw: String?
        switch value {
        case let string as String:
            raw = string
        case let attributed as NSAttributedString:
            raw = attributed.string
        case let number as NSNumber:
            raw = number.stringValue
        default:
            raw = nil
        }
        guard let raw else {
            return nil
        }
        let trimmed = raw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return trimmed.count > 240 ? String(trimmed.prefix(240)) + "…" : trimmed
    }

    public static func classes(of object: NSObject) -> [String] {
        var result: [String] = []
        var view: NSView? = object as? NSView
        if view == nil, let element = object as? NSAccessibilityProtocol {
            var parent: Any? = element.accessibilityParent()
            var steps = 0
            while let current = parent as? NSObject, steps < 12 {
                if let found = current as? NSView {
                    view = found
                    break
                }
                result.append(className(current))
                parent = (current as? NSAccessibilityProtocol)?.accessibilityParent()
                steps += 1
            }
        } else {
            result.append(className(object))
        }
        var steps = 0
        while let current = view, steps < 40 {
            result.append(className(current))
            view = current.superview
            steps += 1
        }
        if let window = (object as? NSView)?.window ?? (object as? NSWindow) {
            result.append(className(window))
        }
        return result
    }

    private func isExcluded(_ object: NSObject, options: AXAgentOptions) -> Bool {
        return options.excluded.contains { $0 === object }
    }

    private static func visible(_ object: NSObject, within bounds: NSRect?) -> Bool {
        if let view = object as? NSView {
            if view.isHidden || view.alphaValue < 0.01 {
                return false
            }
            if view.window != nil, view.visibleRect.isEmpty, !(view is NSScrollView) {
                return false
            }
            return true
        }
        if let window = object as? NSWindow {
            return window.isVisible
        }
        if let bounds, let element = object as? NSAccessibilityProtocol {
            let frame = element.accessibilityFrame()
            if frame.isEmpty {
                return true
            }
            return frame.intersects(bounds)
        }
        return true
    }

    private static func tableHint(_ object: NSObject) -> String? {
        let table: NSTableView?
        if let found = object as? NSTableView {
            table = found
        } else if let scroll = object as? NSScrollView {
            table = scroll.documentView as? NSTableView
        } else {
            table = nil
        }
        guard let table else {
            return nil
        }
        let total = table.numberOfRows
        let visible = table.rows(in: table.visibleRect).length
        guard total > 0 else {
            return L.axAgent.engineEmptyList
        }
        return total > visible ? L.axAgent.engineVisibleRows(total, visible) : L.axAgent.engineRows(total)
    }

    private static func states(_ element: NSAccessibilityProtocol, role: String, value: Any?) -> [String] {
        var states: [String] = []
        if ["switch", "checkbox", "radio"].contains(role), let number = value as? NSNumber {
            states.append(number.intValue == 0 ? L.axAgent.engineOff : L.axAgent.engineOn)
        }
        if element.isAccessibilitySelected() {
            states.append(L.axAgent.engineSelected)
        }
        if role == "disclosure" || element.isAccessibilityExpanded() {
            states.append(element.isAccessibilityExpanded() ? L.axAgent.engineExpanded : L.axAgent.engineCollapsed)
        }
        if element.isAccessibilityFocused() {
            states.append(L.axAgent.engineFocused)
        }
        if !element.isAccessibilityEnabled() {
            states.append(L.axAgent.engineDisabled)
        }
        return states
    }

    private static func actions(role: String, enabled: Bool, scrollable: Bool) -> [String] {
        guard enabled else {
            return []
        }
        var actions: [String] = []
        if AXAgentRole.pressable.contains(role) {
            actions.append("press")
        }
        if role == "text_field" || role == "search_field" {
            actions += ["set_value", "focus"]
        }
        if role == "slider" || role == "stepper" {
            actions += ["set_value"]
        }
        if role == "switch" || role == "checkbox" {
            actions.append("set_value")
        }
        if scrollable {
            actions.append("scroll")
        }
        return actions
    }

    public func snapshot(_ roots: [AXAgentRoot], options: AXAgentOptions = AXAgentOptions()) -> AXAgentSnapshot {
        let start = CFAbsoluteTimeGetCurrent()
        generation += 1
        entries.removeAll()
        let generation = self.generation
        var nodes: [AXAgentNode] = []
        var chars = 0
        var visits = 0
        var truncated = false
        var protectedShown = false

        func emit(_ object: NSObject, role: String, label: String?, value: String?, states: [String], actions: [String], custom: [String], depth: Int, hint: String?, blocked: String?, screen: [String]) -> Bool {
            guard nodes.count < options.maxNodes else {
                truncated = true
                return false
            }
            let index = nodes.count + 1
            let node = AXAgentNode(id: "s\(generation)e\(index)", role: role, label: label, value: value, states: states, actions: actions, custom: custom, depth: depth, hint: hint, blocked: blocked)
            let length = node.line.count + 1
            guard chars + length <= options.maxChars else {
                truncated = true
                return false
            }
            chars += length
            nodes.append(node)
            entries[index] = Entry(object: object, role: role, label: label, screen: screen)
            return true
        }

        func walk(_ object: NSObject, depth: Int, path: [String], screen: [String], bounds: NSRect?, parentLabel: String?, listParent: Bool) {
            guard !truncated || nodes.count < options.maxNodes else {
                return
            }
            visits += 1
            guard visits <= options.maxVisits, depth <= options.maxDepth else {
                truncated = true
                return
            }
            guard !isExcluded(object, options: options), AXAgentEngine.visible(object, within: bounds) else {
                return
            }
            guard let element = object as? NSAccessibilityProtocol else {
                return
            }
            var path = path
            if object is NSView || object is NSWindow {
                path.append(AXAgentEngine.className(object))
                if path.count > 48 {
                    path.removeFirst(path.count - 48)
                }
            }
            let role = AXAgentRole.name(role: element.accessibilityRole(), subrole: element.accessibilitySubrole())
            if role == "chrome" || role == "window_button" {
                return
            }
            let hint = AXAgentEngine.tableHint(object)
            var label = AXAgentEngine.text(element.accessibilityLabel()) ?? AXAgentEngine.text(element.accessibilityTitle())
            let rawValue = element.accessibilityValue()
            var value = ["switch", "checkbox", "radio"].contains(role) ? nil : AXAgentEngine.text(rawValue)
            if (role == "text" || role == "heading"), label == nil {
                label = value
                value = nil
            }
            if (role == "text_field" || role == "search_field"), label == nil {
                label = AXAgentEngine.placeholder(object)
            }
            let info = AXAgentElementInfo(role: role, label: label, value: value, identifier: element.accessibilityIdentifier(), classes: path.reversed(), screen: screen, listItem: listParent)
            if !AXAgentSafety.canRead(info) {
                if role == "secure_field" {
                    _ = emit(object, role: role, label: label, value: nil, states: [], actions: [], custom: [], depth: depth, hint: nil, blocked: L.axAgent.enginePasswordField, screen: screen)
                } else if !protectedShown {
                    protectedShown = true
                    _ = emit(object, role: "protected", label: L.axAgent.engineProtectedScreenNotice, value: nil, states: [], actions: [], custom: [], depth: depth, hint: nil, blocked: L.axAgent.engineProtectedScreen, screen: screen)
                }
                return
            }
            var emitted = false
            let isElement = element.isAccessibilityElement() || hint != nil
            if isElement {
                let isText = role == "text" || role == "heading"
                let duplicate = isText && (label.flatMap { text in parentLabel.map { $0.contains(text) } } ?? false)
                let meaningful = !duplicate && ((label?.isEmpty == false) || AXAgentRole.actionable.contains(role) || hint != nil)
                if meaningful {
                    let enabled = element.isAccessibilityEnabled()
                    let custom = (element.accessibilityCustomActions() ?? []).map(\.name).filter { !$0.isEmpty }
                    let verdict = AXAgentSafety.classify(info, action: .press, extraWords: options.extraWords)
                    let blocked = verdict.level == .deny && (AXAgentRole.actionable.contains(role) || !custom.isEmpty) ? L.axAgent.engineDedicatedActionRequired : nil
                    emitted = emit(object, role: hint != nil ? "list" : role, label: label, value: value, states: AXAgentEngine.states(element, role: role, value: rawValue), actions: AXAgentEngine.actions(role: role, enabled: enabled, scrollable: hint != nil || role == "scroll"), custom: enabled ? custom : [], depth: depth, hint: hint, blocked: blocked, screen: screen)
                    if !emitted && truncated {
                        return
                    }
                }
            }
            let children = element.accessibilityChildren() ?? []
            for child in children {
                guard let child = child as? NSObject else {
                    continue
                }
                walk(child, depth: emitted ? depth + 1 : depth, path: path, screen: screen, bounds: bounds, parentLabel: emitted ? label : parentLabel, listParent: emitted ? AXAgentEngine.isList(role: role, hint: hint) : listParent)
                if truncated && nodes.count >= options.maxNodes {
                    break
                }
            }
        }

        for root in roots {
            let bounds: NSRect? = (root.object as? NSWindow)?.frame ?? (root.object as? NSView)?.window?.frame
            walk(root.object, depth: 0, path: [], screen: root.screen, bounds: bounds, parentLabel: nil, listParent: false)
        }
        let milliseconds = (CFAbsoluteTimeGetCurrent() - start) * 1000
        return AXAgentSnapshot(generation: generation, nodes: nodes, truncated: truncated, visited: visits, milliseconds: milliseconds)
    }

    public static func parse(_ id: String) -> (generation: Int, index: Int)? {
        let trimmed = id.trimmingCharacters(in: CharacterSet(charactersIn: "[] \n"))
        guard trimmed.hasPrefix("s"), let e = trimmed.firstIndex(of: "e") else {
            return nil
        }
        guard let generation = Int(trimmed[trimmed.index(after: trimmed.startIndex) ..< e]), let index = Int(trimmed[trimmed.index(after: e)...]) else {
            return nil
        }
        return (generation, index)
    }

    public func target(_ id: String) -> Result<AXAgentTarget, AXAgentError> {
        guard let (generation, index) = AXAgentEngine.parse(id) else {
            return .failure(.invalid(L.axAgent.engineInvalidElementId(id)))
        }
        guard generation == self.generation else {
            return .failure(.stale(L.axAgent.engineOutdatedSnapshot(id)))
        }
        guard let entry = entries[index], let object = entry.object else {
            return .failure(.stale(L.axAgent.engineElementNoLongerVisible(id)))
        }
        if let view = object as? NSView, view.window == nil || view.isHiddenOrHasHiddenAncestor {
            return .failure(.stale(L.axAgent.engineElementNoLongerVisible(id)))
        }
        guard let element = object as? NSAccessibilityProtocol else {
            return .failure(.stale(L.axAgent.engineElementNoLongerVisible(id)))
        }
        let role = AXAgentRole.name(role: element.accessibilityRole(), subrole: element.accessibilitySubrole())
        let label = AXAgentEngine.text(element.accessibilityLabel()) ?? AXAgentEngine.text(element.accessibilityTitle())
        guard role == entry.role || entry.role == "list" else {
            return .failure(.stale(L.axAgent.engineElementChanged(id)))
        }
        let value = role == "secure_field" ? nil : AXAgentEngine.text(element.accessibilityValue())
        let info = AXAgentElementInfo(role: role, label: label ?? entry.label, value: value, identifier: element.accessibilityIdentifier(), classes: AXAgentEngine.classes(of: object), screen: entry.screen, listItem: AXAgentEngine.isListItem(object))
        let custom = (element.accessibilityCustomActions() ?? []).map(\.name)
        return .success(AXAgentTarget(id: id, object: object, info: info, custom: custom, enabled: element.isAccessibilityEnabled()))
    }

    static func isList(role: String, hint: String?) -> Bool {
        return hint != nil || ["list", "table", "outline"].contains(role)
    }

    static func isListItem(_ object: NSObject) -> Bool {
        var current = (object as? NSAccessibilityProtocol)?.accessibilityParent() as? NSObject
        var steps = 0
        while let ancestor = current, steps < 40 {
            steps += 1
            guard let element = ancestor as? NSAccessibilityProtocol else {
                return false
            }
            let role = AXAgentRole.name(role: element.accessibilityRole(), subrole: element.accessibilitySubrole())
            if isList(role: role, hint: tableHint(ancestor)) {
                return true
            }
            if element.isAccessibilityElement(), text(element.accessibilityLabel()) ?? text(element.accessibilityTitle()) != nil {
                return false
            }
            current = element.accessibilityParent() as? NSObject
        }
        return false
    }

    public func invalidate() {
        generation += 1
        entries.removeAll()
    }

    public static func describe(_ target: AXAgentTarget) -> String {
        let label = target.info.label.map { L.axAgent.engineQuotedLabel($0) } ?? L.axAgent.engineUnlabeledControl
        return "\(label) (\(target.info.role.replacingOccurrences(of: "_", with: " ")))"
    }

    public func perform(_ action: AXAgentAction, on target: AXAgentTarget, name: String? = nil, value: String? = nil, direction: String? = nil) -> Result<String, AXAgentError> {
        guard let element = target.object as? NSAccessibilityProtocol else {
            return .failure(.stale(L.axAgent.engineElementNoLongerVisible(target.id)))
        }
        guard target.enabled || action == .scroll || action == .focus else {
            return .failure(.unsupported(L.axAgent.engineControlDisabled(AXAgentEngine.describe(target))))
        }
        switch action {
        case .press:
            guard AXAgentRole.pressable.contains(target.info.role) || target.info.role == "list" else {
                return .failure(.unsupported(L.axAgent.engineControlNotPressable(AXAgentEngine.describe(target))))
            }
            if element.accessibilityPerformPress() {
                return .success("pressed")
            }
            if target.object.responds(to: #selector(NSButton.performClick(_:))) {
                _ = target.object.perform(#selector(NSButton.performClick(_:)), with: nil)
                return .success("pressed")
            }
            return .failure(.failed(L.axAgent.enginePressFailed(AXAgentEngine.describe(target))))
        case .action:
            guard let name, let found = (element.accessibilityCustomActions() ?? []).first(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) else {
                let available = target.custom.isEmpty ? "none" : target.custom.joined(separator: ", ")
                return .failure(.invalid(L.axAgent.engineUnknownAction(AXAgentEngine.describe(target), name ?? "", available)))
            }
            if let handler = found.handler {
                return handler() ? .success(L.axAgent.enginePerformed(found.name)) : .failure(.failed(L.axAgent.engineActionFailed(found.name)))
            }
            if let target = found.target, let selector = found.selector, target.responds(to: selector) {
                _ = target.perform(selector, with: found)
                return .success("performed \(found.name)")
            }
            return .failure(.failed(L.axAgent.engineActionFailed(found.name)))
        case .setValue:
            guard let value else {
                return .failure(.invalid(L.axAgent.engineValueRequired))
            }
            return setValue(value, target: target, element: element)
        case .scroll:
            return scroll(target, direction: direction ?? "down")
        case .focus:
            if let view = target.object as? NSView, view.acceptsFirstResponder, let window = view.window, window.makeFirstResponder(view) {
                return .success("focused")
            }
            element.setAccessibilityFocused(true)
            return .success("focused")
        }
    }

    private func setValue(_ value: String, target: AXAgentTarget, element: NSAccessibilityProtocol) -> Result<String, AXAgentError> {
        switch target.info.role {
        case "switch", "checkbox":
            let desired: Bool
            switch AXAgentSafety.normalized(value) {
            case "on", "true", "1", "yes":
                desired = true
            case "off", "false", "0", "no":
                desired = false
            default:
                return .failure(.invalid(L.axAgent.engineInvalidSwitchValue))
            }
            let current = (element.accessibilityValue() as? NSNumber)?.intValue ?? 0
            guard (current != 0) != desired else {
                return .success("already \(desired ? "on" : "off")")
            }
            return element.accessibilityPerformPress() ? .success(desired ? L.axAgent.engineTurnedOn : L.axAgent.engineTurnedOff) : .failure(.failed(L.axAgent.engineSwitchFailed))
        case "slider", "stepper":
            guard let number = Double(value) else {
                return .failure(.invalid(L.axAgent.engineInvalidSliderValue))
            }
            element.setAccessibilityValue(NSNumber(value: number))
            return .success("set to \(value)")
        case "text_field", "search_field":
            if let textView = target.object as? NSTextView {
                let range = NSRange(location: 0, length: (textView.string as NSString).length)
                guard textView.isEditable else {
                    return .failure(.unsupported(L.axAgent.engineTextNotEditable))
                }
                if textView.shouldChangeText(in: range, replacementString: value) {
                    textView.replaceCharacters(in: range, with: value)
                    textView.didChangeText()
                }
                return .success("typed")
            }
            if let field = target.object as? NSTextField {
                guard field.isEditable else {
                    return .failure(.unsupported(L.axAgent.engineTextNotEditable))
                }
                field.stringValue = value
                NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
                return .success("typed")
            }
            element.setAccessibilityValue(value)
            return .success("typed")
        default:
            return .failure(.unsupported(L.axAgent.engineValueUnsupported(AXAgentEngine.describe(target))))
        }
    }

    private func scroll(_ target: AXAgentTarget, direction: String) -> Result<String, AXAgentError> {
        let view = target.object as? NSView
        guard let scrollView = (target.object as? NSScrollView) ?? (view?.enclosingScrollView) ?? (view?.subviews.compactMap { $0 as? NSScrollView }.first) else {
            if let area = AXAgentEngine.pagedScrollArea(target.object) {
                return AXAgentEngine.page(area, direction: direction)
            }
            return .failure(.unsupported(L.axAgent.engineControlNotScrollable(AXAgentEngine.describe(target))))
        }
        let clip = scrollView.contentView
        guard let document = scrollView.documentView else {
            return .failure(.unsupported(L.axAgent.engineNothingToScroll))
        }
        let page = max(40, clip.bounds.height * 0.85)
        let maxY = max(0, document.frame.height - clip.bounds.height)
        let flipped = document.isFlipped
        var origin = clip.bounds.origin
        switch AXAgentSafety.normalized(direction) {
        case "down":
            origin.y = flipped ? min(maxY, origin.y + page) : max(0, origin.y - page)
        case "up":
            origin.y = flipped ? max(0, origin.y - page) : min(maxY, origin.y + page)
        case "top":
            origin.y = flipped ? 0 : maxY
        case "bottom":
            origin.y = flipped ? maxY : 0
        default:
            return .failure(.invalid(L.axAgent.engineInvalidScrollDirection))
        }
        guard origin != clip.bounds.origin else {
            return .success("already at the \(direction == "up" || direction == "top" ? "top" : "bottom")")
        }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        return .success("scrolled \(direction)")
    }

    private static let pageUp = NSAccessibility.Action(rawValue: "AXScrollUpByPage")
    private static let pageDown = NSAccessibility.Action(rawValue: "AXScrollDownByPage")

    private static func pagedScrollArea(_ object: NSObject) -> NSObject? {
        func pages(_ o: NSObject) -> Bool {
            guard (o as? NSAccessibilityProtocol)?.accessibilityRole() == .scrollArea else { return false }
            let names = o.accessibilityActionNames()
            return names.contains(pageUp) && names.contains(pageDown)
        }
        var current: NSObject? = object
        while let o = current {
            if pages(o) { return o }
            current = (o as? NSAccessibilityProtocol)?.accessibilityParent() as? NSObject
        }
        if let view = object as? NSView {
            return (view.accessibilityChildren() ?? []).lazy.compactMap { $0 as? NSObject }.first(where: pages)
        }
        return nil
    }

    private static func page(_ area: NSObject, direction: String) -> Result<String, AXAgentError> {
        let position = { ((area as? NSAccessibilityProtocol)?.accessibilityValue() as? NSNumber)?.doubleValue }
        let normalized = AXAgentSafety.normalized(direction)
        let action: NSAccessibility.Action
        let repeats: Int
        switch normalized {
        case "down": action = pageDown; repeats = 1
        case "up": action = pageUp; repeats = 1
        case "bottom": action = pageDown; repeats = 500
        case "top": action = pageUp; repeats = 500
        default: return .failure(.invalid(L.axAgent.engineInvalidScrollDirection))
        }
        let start = position()
        var last = start
        for _ in 0..<repeats {
            area.accessibilityPerformAction(action)
            let now = position()
            if repeats > 1, now == last { break }
            last = now
        }
        if let start, start == last {
            return .success("already at the \(normalized == "up" || normalized == "top" ? "top" : "bottom")")
        }
        return .success("scrolled \(direction)")
    }
}
