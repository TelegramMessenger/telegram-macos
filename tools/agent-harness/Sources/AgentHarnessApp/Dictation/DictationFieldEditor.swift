import AppKit
import ApplicationServices
import HarnessCore

protocol DictationEditableField: Sendable {
    func selection() -> CFRange?
    func text(_ range: CFRange) -> String?
    func select(_ range: CFRange) -> Bool
    func insert(_ text: String) -> Bool
}

struct DictationField: DictationEditableField, @unchecked Sendable {
    static let timeout: Float = 0.3
    static let roles: Set<String> = [kAXTextAreaRole as String, kAXTextFieldRole as String, kAXComboBoxRole as String]
    static let webDepth = 40

    let element: AXUIElement

    static func editable(_ element: AXUIElement) -> DictationField? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, DictationKeyRouting.canReachText(pid: pid, own: getpid(), onMain: false) else {
            return nil
        }
        AXUIElementSetMessagingTimeout(element, timeout)
        guard let role = DictationPaster.attribute(element, kAXRoleAttribute), roles.contains(role) else {
            return nil
        }
        guard DictationPaster.attribute(element, kAXSubroleAttribute) != DictationPasteRules.secureSubrole else {
            return nil
        }
        guard settable(element, kAXSelectedTextAttribute), settable(element, kAXSelectedTextRangeAttribute), reads(element) else {
            return nil
        }
        let field = DictationField(element: element)
        guard field.selection() != nil, !insideWeb(element) else {
            return nil
        }
        return field
    }

    static func settable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    static func reads(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyParameterizedAttributeNames(element, &names) == .success, let names = names as? [String] else {
            return false
        }
        return names.contains(kAXStringForRangeParameterizedAttribute as String)
    }

    static func insideWeb(_ element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0 ..< webDepth {
            guard let node = current else {
                return false
            }
            if DictationPaster.attribute(node, kAXRoleAttribute) == "AXWebArea" {
                return true
            }
            current = DictationPaster.element(node, kAXParentAttribute)
        }
        return false
    }

    func selection() -> CFRange? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var range = CFRange()
        guard AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cfRange, &range) else {
            return nil
        }
        return range
    }

    func text(_ range: CFRange) -> String? {
        guard range.length > 0 else {
            return ""
        }
        var query = range
        guard let parameter = AXValueCreate(.cfRange, &query) else {
            return nil
        }
        var value: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, parameter, &value) == .success else {
            return nil
        }
        return value as? String
    }

    func select(_ range: CFRange) -> Bool {
        var range = range
        guard let value = AXValueCreate(.cfRange, &range) else {
            return false
        }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    func insert(_ text: String) -> Bool {
        AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success
    }
}

final class DictationFieldEditor: @unchecked Sendable {
    let field: any DictationEditableField
    private let lock = NSLock()
    private var startValue: Int?
    private var confirmedValue = ""
    private var haltedValue = false
    private var reasonValue: String?

    init(field: any DictationEditableField) {
        self.field = field
    }

    var halted: Bool {
        lock.withLock { haltedValue }
    }

    var confirmed: String {
        lock.withLock { confirmedValue }
    }

    var reason: String? {
        lock.withLock { reasonValue }
    }

    func halt(_ reason: String) {
        lock.withLock {
            if !haltedValue {
                reasonValue = reason
            }
            haltedValue = true
        }
    }

    func apply(_ step: DictationLiveEditStep, before: String, after: String) {
        guard !halted else {
            return
        }
        let outcome = perform(step, before: before, after: after)
        if outcome.applied {
            lock.withLock { confirmedValue = after }
        }
        if let failure = outcome.failure {
            halt(failure)
        }
    }

    private func perform(_ step: DictationLiveEditStep, before: String, after: String) -> (failure: String?, applied: Bool) {
        guard let failure = change(step, before: before, after: after) else {
            return (nil, true)
        }
        return (failure, failure.hasPrefix(DictationFieldEditor.afterward))
    }

    static let afterward = "after the edit, "

    private func change(_ step: DictationLiveEditStep, before: String, after: String) -> String? {
        let span = before.utf16.count
        guard let selection = field.selection() else {
            return "the field stopped answering"
        }
        let start: Int
        if let known = lock.withLock({ startValue }) {
            start = known
            guard selection.location == start + span, selection.length == 0 else {
                return "the cursor moved"
            }
            guard field.text(CFRange(location: start, length: span)) == before else {
                return "the text was changed"
            }
        } else {
            guard span == 0 else {
                return "the text was changed"
            }
            start = selection.location
            lock.withLock { startValue = start }
        }
        let location: Int
        let length: Int
        let text: String
        switch step {
        case let .append(value):
            (location, length, text) = (span, 0, value)
        case let .replace(at, count, value):
            (location, length, text) = (at, count, value)
        }
        if text.isEmpty, length == 0 {
            return nil
        }
        let atCaret = location == span && length == 0
        if !atCaret, !field.select(CFRange(location: start + location, length: length)) {
            return "the field refused the selection"
        }
        guard field.insert(text) else {
            return "the field refused the text"
        }
        let end = start + after.utf16.count
        if location + length != span, !field.select(CFRange(location: end, length: 0)) {
            return DictationFieldEditor.afterward + "the field refused the cursor"
        }
        guard field.text(CFRange(location: start, length: after.utf16.count)) == after else {
            return DictationFieldEditor.afterward + "the field shows different text"
        }
        guard let caret = field.selection(), caret.location == end, caret.length == 0 else {
            return DictationFieldEditor.afterward + "the cursor isn't after the words"
        }
        return nil
    }
}
