import Colors; import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import TelegramCore

public final class AuthPhoneFields {
    static let codeID = "phoneCode"
    static let numberID = "phoneNumber"

    public let model = AuthPhoneInputModel()
    public private(set) weak var codeControl: AuthPhoneFieldLoomControl?
    public private(set) weak var numberControl: AuthPhoneFieldLoomControl?
    public private(set) var typed = false
    public var locked = false
    public var placeholder = ""
    public var onChange: (() -> Void)?
    public var onSubmit: ((String) -> Void)?

    public init() {}

    private static let measurer: NSTextField = {
        let field = NSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        return field
    }()

    public var codeWidth: CGFloat {
        let field = Self.measurer
        field.font = LoomFont.code(.title)
        field.stringValue = model.code
        field.sizeToFit()
        return field.frame.width
    }

    public var preferredID: String {
        model.preferredField == .code ? Self.codeID : Self.numberID
    }

    public func setCountries(_ countries: [Country]) {
        model.setCountries(countries)
    }

    public func selectCountry(id: String) {
        if model.selectCountry(id: id) {
            refresh()
        }
    }

    public func setExternal(_ value: String) {
        apply(model.setExternal(value))
    }

    public func submit() {
        guard !locked else { return }
        let value = model.readyValue
        if let onSubmit {
            onSubmit(value)
        } else {
            numberControl?.onSubmit?(value)
        }
    }

    public func refresh() {
        codeControl?.sync()
        numberControl?.sync()
        onChange?()
    }

    fileprivate func attach(_ control: AuthPhoneFieldLoomControl) {
        switch control.role {
        case .code: codeControl = control
        case .number: numberControl = control
        }
    }

    fileprivate func handle(_ event: AuthPhoneInputEvent) -> Bool {
        let change = model.handle(event, locked: locked)
        guard change?.followsNativeEdit == true else {
            apply(change)
            return change != nil
        }
        DispatchQueue.main.async { [weak self] in
            self?.apply(change)
        }
        return false
    }

    private func apply(_ change: AuthPhoneInputChange?) {
        guard let change else { return }
        if let reported = change.reported {
            typed = !reported.isEmpty
        }
        if change.refreshes {
            refresh()
        }
        if change.submits {
            submit()
        }
        if let focus = change.focus {
            (focus == .code ? codeControl : numberControl)?.focus(selectsAll: change.focusSelectsAll)
        }
        if let caret = change.numberCaret {
            numberControl?.setCaret(caret)
        }
    }
}

private extension AuthPhoneField {
    init?(id: String) {
        switch id {
        case AuthPhoneFields.codeID: self = .code
        case AuthPhoneFields.numberID: self = .number
        default: return nil
        }
    }
}

public final class AuthPhoneFieldLoomControl: NSObject, LoomNativeTextInput, NSTextFieldDelegate {
    fileprivate let role: AuthPhoneField
    private let fields: AuthPhoneFields
    private let field = NSTextField()
    private var windowObservation: NSKeyValueObservation?
    private var applying = false
    private var appliedInk: PlatformColor?
    private var appliedPlaceholder: String?
    private var appliedPlaceholderColor: PlatformColor?

    public var view: NSView { field }
    public var responder: NSResponder? { field.currentEditor() ?? field }
    public var onSubmit: ((String) -> Void)?

    public static func environment(_ base: LoomUIEnvironment, fields: AuthPhoneFields) -> LoomUIEnvironment {
        base.derived {
            var context = base.refreshTheme()
            context.theme.nativeFonts["authPhone"] = .code(.title)
            let make = context.makeNativeControl
            let preview = context.previewNativeControl
            context.nativeControls.insert(.textField)
            if let preview {
                context.previewNativeControl = { element, size, scale in
                    if element.kind == .textField, AuthPhoneField(id: element.style.id) != nil { return nil }
                    return preview(element, size, scale)
                }
            }
            context.makeNativeControl = { element, changed in
                if element.kind == .textField, let role = AuthPhoneField(id: element.style.id) {
                    return AuthPhoneFieldLoomControl(role: role, fields: fields)
                }
                return make?(element, changed)
            }
            return context
        }
    }

    private init(role: AuthPhoneField, fields: AuthPhoneFields) {
        self.role = role
        self.fields = fields
        super.init()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self
        windowObservation = field.observe(\.window, options: .new) { [weak self] field, _ in
            if field.window != nil { self?.focusIfPreferred() }
        }
        fields.attach(self)
        sync()
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = element.style
        let font = LoomFont.code(.title)
        if field.font != font {
            field.font = font
        }
        let ink = PlatformColor(theme.color(element.effectiveForeground, default: "text"))
        if appliedInk != ink {
            appliedInk = ink
            field.textColor = ink.nsColor
        }
        let editable = !style.disabled
        field.isEditable = editable
        (field.currentEditor() as? NSTextView)?.isEditable = editable
        field.cell?.setAccessibilityLabel(style.accessibilityLabel)
        if role == .code {
            let secondary = PlatformColor(theme.color(nil, default: "secondary"))
            if appliedPlaceholder != style.placeholder || appliedPlaceholderColor != secondary {
                appliedPlaceholder = style.placeholder
                appliedPlaceholderColor = secondary
                LoomCoreTextBackend.Label(style.placeholder, font: .normal(.header), color: secondary.cgColor).applyPlaceholder(to: field)
            }
        } else {
            fields.placeholder = style.placeholder
        }
        sync()
    }

    func sync() {
        applying = true
        defer { applying = false }
        let text = role == .code ? fields.model.code : fields.model.number
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    func setCaret(_ location: Int?) {
        guard let editor = field.currentEditor() else { return }
        let length = (field.stringValue as NSString).length
        editor.selectedRange = NSRange(location: min(location ?? length, length), length: 0)
    }

    func focus(selectsAll: Bool) {
        guard let window = field.window, window.makeFirstResponder(field) else { return }
        if !selectsAll {
            setCaret(nil)
        }
    }

    public func shake() {
        field.shake()
    }

    public func shake(silent: Bool) {
        field.shake(beep: !silent)
    }

    public func controlTextDidChange(_ notification: Notification) {
        guard !applying, let input = notification.object as? NSTextField, input === field else { return }
        if !fields.handle(.edit(role, text: field.stringValue, caret: field.currentEditor()?.selectedRange.location)) {
            sync()
        }
    }

    public func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
        !fields.locked
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            return fields.handle(.submit(role))
        case #selector(NSResponder.deleteBackward(_:)):
            return role == .number && fields.handle(.backspace(selection: textView.selectedRange))
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            return fields.handle(.tab(role))
        default:
            return false
        }
    }

    private func focusIfPreferred() {
        guard fields.model.preferredField == role else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.field.window, window.firstResponder === window || window.firstResponder == nil else { return }
            window.makeFirstResponder(self.field)
        }
    }
}
