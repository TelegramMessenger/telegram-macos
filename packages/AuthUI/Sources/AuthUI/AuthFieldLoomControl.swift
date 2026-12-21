import Cocoa
import InputDataUI
import LoomCore
import LoomUI

final class AuthFieldLoomControl: NSObject, LoomSecretInput, NSTextFieldDelegate {
    private let plain: NSTextField
    private let secure: NSSecureTextField?
    private var field: NSTextField
    private let changed: (Value) -> Void
    private var value = ""
    private var locked = false
    private var applying = false

    var view: NSView { field }
    var responder: NSResponder? { field.currentEditor() ?? field }
    var onSubmit: ((String) -> Void)?

    static func environment(_ base: LoomUIEnvironment, fields: Set<String>) -> LoomUIEnvironment {
        base.derived {
            var context = base.refreshTheme()
            let make = context.makeNativeControl
            context.nativeControls.insert(.textField)
            context.makeNativeControl = { element, changed in
                if element.kind == .textField, fields.contains(element.style.id) {
                    return AuthFieldLoomControl(id: element.style.id, changed: changed)
                }
                return make?(element, changed)
            }
            return context
        }
    }

    private init(id: String, changed: @escaping (Value) -> Void) {
        let plain = NSTextField()
        let secure = id == "password" ? NSSecureTextField() : nil
        self.plain = plain
        self.secure = secure
        self.field = secure ?? plain
        self.changed = changed
        super.init()
        for input in [plain] + (secure.map { [$0 as NSTextField] } ?? []) {
            input.isBordered = false
            input.isBezeled = false
            input.drawsBackground = false
            input.backgroundColor = .clear
            input.focusRingType = .none
            input.usesSingleLineMode = true
            input.delegate = self
            if #available(macOS 11.0, *) {
                if id == "password" { input.contentType = .password }
                if id == "email" { input.contentType = .username }
            }
        }
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = element.style
        let next = style.secure ? (secure ?? plain) : plain
        let previous = field
        let editor = previous.currentEditor()
        let window = previous.window
        let wasFocused = previous !== next && (editor != nil || window?.firstResponder === previous)
        let selection = wasFocused ? editor?.selectedRange : nil

        applying = true
        defer { applying = false }
        locked = style.disabled
        let secret = !style.secretField.isEmpty
        next.setAccessibilitySubrole(secret ? .secureTextField : nil)
        if !secret { value = style.text }

        next.font = .normal(theme.font(element.effectiveFont).pointSize)
        next.textColor = NSColor(cgColor: theme.color(element.effectiveForeground, default: "text"))
        LoomCoreTextBackend.Label(style.placeholder, font: .normal(.text), color: NSColor(cgColor: theme.color(nil, default: "secondary")) ?? .gray)
            .applyPlaceholder(to: next)
        next.cell?.setAccessibilityLabel(style.accessibilityLabel)
        (next.currentEditor() as? NSTextView)?.isEditable = !locked
        if previous !== next {
            next.stringValue = value
            next.frame = previous.frame
            previous.superview?.replaceSubview(previous, with: next)
            field = next
            if wasFocused, window?.makeFirstResponder(next) == true, let selection {
                next.currentEditor()?.selectedRange = selection
            }
            previous.stringValue = ""
        } else if !secret, next.stringValue != value {
            next.stringValue = value
        }
    }

    var secretText: String { field.stringValue }

    func setSecretText(_ text: String) {
        let wasApplying = applying
        applying = true
        defer { applying = wasApplying }
        value = text
        field.stringValue = text
    }

    func submitSecretText() {
        if !locked { onSubmit?(field.stringValue) }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard !applying, let input = notification.object as? NSTextField, input === field else { return }
        guard !locked else {
            field.stringValue = value
            return
        }
        value = field.stringValue
        changed(.string(value))
    }

    func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
        !locked
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        if command == #selector(NSResponder.insertNewline(_:)) {
            submitSecretText()
            return true
        }
        return false
    }

    func shake() {
        field.shake()
    }

    func shake(silent: Bool) {
        field.shake(beep: !silent)
    }
}
