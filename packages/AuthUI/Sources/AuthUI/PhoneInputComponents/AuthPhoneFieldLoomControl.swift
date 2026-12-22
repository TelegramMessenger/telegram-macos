import Cocoa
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
        field.font = .code(.title)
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
        case .code:
            codeControl = control
        case .number:
            numberControl = control
        }
    }

    // MARK: - Portable event handling

    fileprivate func handle(
        _ event: AuthPhoneInputEvent,
        afterNativeCommand: Bool = false
    ) -> Bool {

        let change = model.handle(event, locked: locked)

        // Focus changes requested by a native keyboard command
        // are applied after AppKit finishes processing that command.
        if afterNativeCommand, change?.focus != nil {
            DispatchQueue.main.async { [weak self] in
                self?.apply(change)
            }
            return false
        }

        apply(change)
        return change != nil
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
            (focus == .code ? codeControl : numberControl)?
                .focus(selectsAll: change.focusSelectsAll)
        }

        if let caret = change.numberCaret {
            numberControl?.setCaret(caret)
        }
    }
}

private extension AuthPhoneField {
    init?(id: String) {
        switch id {
        case AuthPhoneFields.codeID:
            self = .code
        case AuthPhoneFields.numberID:
            self = .number
        default:
            return nil
        }
    }
}

// MARK: - macOS native input adapter

public final class AuthPhoneFieldLoomControl: NSObject,
    LoomNativeTextInput,
    NSTextFieldDelegate {

    fileprivate let role: AuthPhoneField

    private let fields: AuthPhoneFields
    private let field = NSTextField()

    private var windowObservation: NSKeyValueObservation?
    private var applying = false

    private var appliedInk: NSColor?
    private var appliedPlaceholder: String?
    private var appliedPlaceholderColor: NSColor?

    public var view: NSView {
        field
    }

    public var responder: NSResponder? {
        field.currentEditor() ?? field
    }

    public var onSubmit: ((String) -> Void)?

    // MARK: - Loom environment

    public static func environment(
        _ base: LoomUIEnvironment,
        fields: AuthPhoneFields
    ) -> LoomUIEnvironment {

        base.derived {
            var context = base.refreshTheme()

            context.theme.nativeFonts["authPhone"] = .code(.title)

            let make = context.makeNativeControl
            let preview = context.previewNativeControl

            context.nativeControls.insert(.textField)

            if let preview {
                context.previewNativeControl = {
                    element, size, scale in

                    if element.kind == .textField,
                       AuthPhoneField(id: element.style.id) != nil {
                        return nil
                    }

                    return preview(element, size, scale)
                }
            }

            context.makeNativeControl = {
                element, changed in

                if element.kind == .textField,
                   let role = AuthPhoneField(id: element.style.id) {
                    return AuthPhoneFieldLoomControl(
                        role: role,
                        fields: fields
                    )
                }

                return make?(element, changed)
            }

            return context
        }
    }

    // MARK: - Initialization

    private init(
        role: AuthPhoneField,
        fields: AuthPhoneFields
    ) {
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

        windowObservation = field.observe(
            \.window,
            options: .new
        ) { [weak self] field, _ in

            if field.window != nil {
                self?.focusIfPreferred()
            }
        }

        fields.attach(self)
        sync()
    }

    // MARK: - Updates

    public func update(
        _ element: Element,
        theme: LoomTheme,
        animated: Bool
    ) {
        let style = element.style
        let font = NSFont.code(.title)

        if field.font != font {
            field.font = font
        }

        let ink = NSColor(
            cgColor: theme.color(
                element.effectiveForeground,
                default: "text"
            )
        )

        if appliedInk != ink {
            appliedInk = ink
            field.textColor = ink
        }

        let editable = !style.disabled

        field.isEditable = editable

        // NSTextView mutation stays inside the native input slot.
        (field.currentEditor() as? NSTextView)?.isEditable = editable

        field.cell?.setAccessibilityLabel(
            style.accessibilityLabel
        )

        if role == .code {
            let secondary = NSColor(
                cgColor: theme.color(nil, default: "secondary")
            ) ?? .gray

            if appliedPlaceholder != style.placeholder ||
                appliedPlaceholderColor != secondary {

                appliedPlaceholder = style.placeholder
                appliedPlaceholderColor = secondary

                LoomCoreTextBackend.Label(
                    style.placeholder,
                    font: .normal(.header),
                    color: secondary
                ).applyPlaceholder(to: field)
            }
        } else {
            fields.placeholder = style.placeholder
        }

        sync()
    }

    // MARK: - Synchronization

    func sync() {
        applying = true
        defer {
            applying = false
        }

        let text = role == .code
            ? fields.model.code
            : fields.model.number

        if field.stringValue != text {
            field.stringValue = text
        }
    }

    func setCaret(_ location: Int?) {
        guard let editor = field.currentEditor() else {
            return
        }

        let length = (field.stringValue as NSString).length

        editor.selectedRange = NSRange(
            location: min(location ?? length, length),
            length: 0
        )
    }

    func focus(selectsAll: Bool) {
        guard let window = field.window,
              window.makeFirstResponder(field) else {
            return
        }

        if !selectsAll {
            setCaret(nil)
        }
    }

    // MARK: - Visual feedback

    public func shake() {
        field.shake()
    }

    public func shake(silent: Bool) {
        field.shake(beep: !silent)
    }

    // MARK: - Native text editing

    public func controlTextDidChange(
        _ notification: Notification
    ) {
        guard !applying,
              let input = notification.object as? NSTextField,
              input === field else {
            return
        }

        let caret = field.currentEditor()?.selectedRange.location

        if !fields.handle(
            .edit(
                role,
                text: field.stringValue,
                caret: caret
            )
        ) {
            sync()
        }
    }

    public func control(
        _ control: NSControl,
        textShouldBeginEditing fieldEditor: NSText
    ) -> Bool {
        !fields.locked
    }

    // MARK: - Keyboard commands

    public func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy command: Selector
    ) -> Bool {

        switch command {

        case #selector(NSResponder.insertNewline(_:)):
            return fields.handle(.submit(role))

        case #selector(NSResponder.deleteBackward(_:)):
            guard role == .number else {
                return false
            }

            // Convert AppKit selection into portable model data.
            let range = textView.selectedRange

            let selection = AuthPhoneInputSelection(
                location: range.location,
                length: range.length
            )

            return fields.handle(
                .backspace(selection: selection),
                afterNativeCommand: true
            )

        case #selector(NSResponder.insertTab(_:)),
             #selector(NSResponder.insertBacktab(_:)):

            return fields.handle(.tab(role))

        default:
            return false
        }
    }

    // MARK: - Focus restoration

    private func focusIfPreferred() {
        guard fields.model.preferredField == role else {
            return
        }

        DispatchQueue.main.async { [weak self] in
            guard let self,
                  let window = self.field.window,
                  window.firstResponder === window ||
                  window.firstResponder == nil else {
                return
            }

            window.makeFirstResponder(self.field)
        }
    }
}
