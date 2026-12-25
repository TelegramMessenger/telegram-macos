import AppKit
import PlatformServices

extension MacWorkspace {
    func inspect(_ object: AnyObject) -> PlatformInspectedElement? { MacInspectedElement(object) }
}

protocol MacInspectedHost: PlatformHost {
    var window: NSWindow? { get }
    var enclosingScrollView: NSScrollView? { get }
    var acceptsFirstResponder: Bool { get }
}

private struct MacInspectedElement: PlatformInspectedElement {
    private let object: NSObject
    private let element: NSAccessibilityProtocol
    private let host: MacInspectedHost?

    init?(_ object: AnyObject) {
        guard let object = object as? NSObject, let element = object as? NSAccessibilityProtocol else {
            return nil
        }
        (self.object, self.element, host) = (object, element, object as? MacInspectedHost)
    }

    var pathStep: [AnyObject] { host != nil || object is NSWindow ? [object] : [] }

    var containers: [AnyObject] {
        var result: [AnyObject] = []
        var host: PlatformHost? = self.host
        if host == nil {
            var parent: Any? = element.accessibilityParent()
            var steps = 0
            while let current = parent as? NSObject, steps < 12 {
                if let found = current as? MacInspectedHost {
                    host = found
                    break
                }
                result.append(current)
                parent = (current as? NSAccessibilityProtocol)?.accessibilityParent()
                steps += 1
            }
        } else {
            result.append(object)
        }
        var steps = 0
        while let current = host, steps < 40 {
            result.append(current)
            host = current.parentHost
            steps += 1
        }
        if let window = self.host?.window ?? (object as? NSWindow) {
            result.append(window)
        }
        return result
    }

    var windowFrame: CGRect? { (object as? NSWindow)?.frame ?? host?.window?.frame }

    var isOnScreen: Bool {
        if let host, host.window == nil || host.isConcealed {
            return false
        }
        return true
    }

    func isVisible(within bounds: CGRect?) -> Bool {
        if let host {
            if host.isHidden || host.alphaValue < 0.01 {
                return false
            }
            if host.window != nil, host.exposedBounds.isEmpty, !(host is NSScrollView) {
                return false
            }
            return true
        }
        if let window = object as? NSWindow {
            return window.isVisible
        }
        if let bounds {
            let frame = element.accessibilityFrame()
            if frame.isEmpty {
                return true
            }
            return frame.intersects(bounds)
        }
        return true
    }

    func isInside(_ ancestor: AnyObject) -> Bool {
        guard let host, let root = ancestor as? MacInspectedHost else {
            return ancestor === object
        }
        return host.isWithin(root)
    }

    var isElement: Bool { element.isAccessibilityElement() }
    var role: String { MacInspectedElement.name(role: element.accessibilityRole(), subrole: element.accessibilitySubrole()) }
    var label: String? { element.accessibilityLabel() }
    var title: String? { element.accessibilityTitle() }
    var value: Any? { element.accessibilityValue() }
    var identifier: String? { element.accessibilityIdentifier() }

    var placeholder: String? {
        if let field = object as? NSTextField, let placeholder = field.placeholderString, !placeholder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return placeholder
        }
        return host != nil || object is NSAccessibilityElement ? element.accessibilityPlaceholderValue() : nil
    }

    var isEnabled: Bool { element.isAccessibilityEnabled() }
    var isSelected: Bool { element.isAccessibilitySelected() }
    var isExpanded: Bool { element.isAccessibilityExpanded() }
    var isFocused: Bool { element.isAccessibilityFocused() }

    var rows: (total: Int, visible: Int)? {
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
        return (total, visible)
    }

    var parent: AnyObject? { element.accessibilityParent() as? NSObject }
    var children: [AnyObject] { (element.accessibilityChildren() ?? []).compactMap { $0 as? NSObject } }

    var actions: [PlatformInspectedAction] {
        (element.accessibilityCustomActions() ?? []).map { found in
            PlatformInspectedAction(found.name) {
                if let handler = found.handler {
                    return handler() ? .done : .failed
                }
                if let target = found.target, let selector = found.selector, target.responds(to: selector) {
                    _ = target.perform(selector, with: found)
                    return .sent
                }
                return .failed
            }
        }
    }

    func press() -> Bool { element.accessibilityPerformPress() }

    func click() -> Bool {
        guard object.responds(to: #selector(NSButton.performClick(_:))) else {
            return false
        }
        _ = object.perform(#selector(NSButton.performClick(_:)), with: nil)
        return true
    }

    func focus() {
        if let host, host.acceptsFirstResponder, let window = host.window, window.makeFirstResponder(object as? NSResponder) {
            return
        }
        element.setAccessibilityFocused(true)
    }

    func setNumber(_ number: Double) -> Bool {
        element.setAccessibilityValue(NSNumber(value: number))
        return true
    }

    func replaceText(with value: String) -> Bool {
        if let textView = object as? NSTextView {
            let range = NSRange(location: 0, length: (textView.string as NSString).length)
            guard textView.isEditable else {
                return false
            }
            if textView.shouldChangeText(in: range, replacementString: value) {
                textView.replaceCharacters(in: range, with: value)
                textView.didChangeText()
            }
            return true
        }
        if let field = object as? NSTextField {
            guard field.isEditable else {
                return false
            }
            field.stringValue = value
            NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
            return true
        }
        element.setAccessibilityValue(value)
        return true
    }

    func scroll(_ direction: PlatformScrollDirection?) -> PlatformScrollOutcome {
        guard let scrollView = (object as? NSScrollView) ?? (host?.enclosingScrollView) ?? (host?.subhosts.compactMap { $0 as? NSScrollView }.first) else {
            if let area = pagedScrollArea() {
                return MacInspectedElement.page(area, direction: direction)
            }
            return .unavailable
        }
        let clip = scrollView.contentView
        guard let document = scrollView.documentView else {
            return .empty
        }
        let page = max(40, clip.bounds.height * 0.85)
        let maxY = max(0, document.frame.height - clip.bounds.height)
        let flipped = document.isFlipped
        var origin = clip.bounds.origin
        switch direction {
        case .down:
            origin.y = flipped ? min(maxY, origin.y + page) : max(0, origin.y - page)
        case .up:
            origin.y = flipped ? max(0, origin.y - page) : min(maxY, origin.y + page)
        case .top:
            origin.y = flipped ? 0 : maxY
        case .bottom:
            origin.y = flipped ? maxY : 0
        case nil:
            return .unknownDirection
        }
        guard origin != clip.bounds.origin else {
            return .unmoved
        }
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
        return .moved
    }

    private static let pageUp = NSAccessibility.Action(rawValue: "AXScrollUpByPage")
    private static let pageDown = NSAccessibility.Action(rawValue: "AXScrollDownByPage")

    private func pagedScrollArea() -> NSObject? {
        func pages(_ o: NSObject) -> Bool {
            guard (o as? NSAccessibilityProtocol)?.accessibilityRole() == .scrollArea else { return false }
            let names = o.accessibilityActionNames()
            return names.contains(MacInspectedElement.pageUp) && names.contains(MacInspectedElement.pageDown)
        }
        var current: NSObject? = object
        while let o = current {
            if pages(o) { return o }
            current = (o as? NSAccessibilityProtocol)?.accessibilityParent() as? NSObject
        }
        if host != nil {
            return (element.accessibilityChildren() ?? []).lazy.compactMap { $0 as? NSObject }.first(where: pages)
        }
        return nil
    }

    private static func page(_ area: NSObject, direction: PlatformScrollDirection?) -> PlatformScrollOutcome {
        let position = { ((area as? NSAccessibilityProtocol)?.accessibilityValue() as? NSNumber)?.doubleValue }
        let action: NSAccessibility.Action
        let repeats: Int
        switch direction {
        case .down: action = pageDown; repeats = 1
        case .up: action = pageUp; repeats = 1
        case .bottom: action = pageDown; repeats = 500
        case .top: action = pageUp; repeats = 500
        case nil: return .unknownDirection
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
            return .atEnd
        }
        return .moved
    }

    private static func name(role: NSAccessibility.Role?, subrole: NSAccessibility.Subrole?) -> String {
        if let subrole {
            switch subrole {
            case .secureTextField:
                return "secure_field"
            case .searchField:
                return "search_field"
            case .switch, .toggle:
                return "switch"
            case NSAccessibility.Subrole(rawValue: "AXTabButton"):
                return "tab"
            case .closeButton, .minimizeButton, .zoomButton, .fullScreenButton:
                return "window_button"
            case .dialog, .systemDialog, .floatingWindow, .systemFloatingWindow:
                return "dialog"
            default:
                break
            }
        }
        guard let role else {
            return "other"
        }
        switch role {
        case .button:
            return "button"
        case .checkBox:
            return "checkbox"
        case .radioButton:
            return "radio"
        case .tabGroup:
            return "tabs"
        case .textField, .textArea, .comboBox:
            return "text_field"
        case .row:
            return "row"
        case .cell:
            return "cell"
        case .link:
            return "link"
        case .slider:
            return "slider"
        case .incrementor:
            return "stepper"
        case .popUpButton, .menuButton:
            return "popup"
        case .menuItem, .menuBarItem:
            return "menu_item"
        case .menu, .menuBar:
            return "menu"
        case .staticText:
            return "text"
        case NSAccessibility.Role(rawValue: "AXHeading"):
            return "heading"
        case .image:
            return "image"
        case .list:
            return "list"
        case .table, .outline, .grid, .browser:
            return "table"
        case .group, .splitGroup, .layoutArea, .layoutItem, .matte:
            return "group"
        case .scrollArea:
            return "scroll"
        case .sheet, .popover, .drawer:
            return "dialog"
        case .window:
            return "window"
        case .disclosureTriangle:
            return "disclosure"
        case .progressIndicator, .busyIndicator, .levelIndicator, .valueIndicator, .relevanceIndicator:
            return "progress"
        case .toolbar:
            return "toolbar"
        case .radioGroup:
            return "radio_group"
        case .scrollBar, .splitter, .growArea, .handle, .ruler, .rulerMarker, .column:
            return "chrome"
        default:
            let raw = role.rawValue.hasPrefix("AX") ? String(role.rawValue.dropFirst(2)) : role.rawValue
            return raw.lowercased()
        }
    }
}
