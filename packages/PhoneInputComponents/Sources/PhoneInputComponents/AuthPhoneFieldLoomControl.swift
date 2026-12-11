import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import PhoneNumberUtils
import TelegramCore
import TGUIKit

public final class AuthPhoneFields {
    static let codeID = "phoneCode"
    static let numberID = "phoneNumber"

    public let model = AuthPhoneInputModel()
    public private(set) weak var codeControl: AuthPhoneFieldLoomControl?
    public private(set) weak var numberControl: AuthPhoneFieldLoomControl?
    public private(set) var typed = false
    private var cachedCountryMenu: [LoomCore.Value]?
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

    public var submissionValue: String {
        model.number.isEmpty ? "" : model.readyValue
    }

    public var countryMenu: [LoomCore.Value] {
        if let cachedCountryMenu {
            return cachedCountryMenu
        }
        let menu = model.manager.list.filter { !$0.hidden }.map { (country: Country) -> LoomCore.Value in
            .record(["id": .string(country.id), "title": .string(country.fullName)])
        }
        cachedCountryMenu = menu
        return menu
    }

    public func stateValues() -> [String: LoomCore.Value] {
        [
            "countryMenu": .list(countryMenu),
            "countryName": model.countryName.map(LoomCore.Value.string) ?? .null,
            "codeWidth": .double(Double(codeWidth)),
            "typed": .bool(typed),
        ]
    }

    public func setCountries(_ countries: [Country]) {
        cachedCountryMenu = nil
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

    fileprivate func control(_ field: AuthPhoneField) -> AuthPhoneFieldLoomControl? {
        field == .code ? codeControl : numberControl
    }

    fileprivate func codeEdited(_ text: String) {
        apply(model.codeEdited(text))
    }

    fileprivate func numberEdited(_ text: String, caret: Int?) {
        apply(model.numberEdited(text, caret: caret))
    }

    fileprivate func returnPressed(in field: AuthPhoneField) {
        switch field {
        case .code:
            focus(.number, selectsAll: true)
        case .number:
            if !model.number.isEmpty {
                submit()
            }
            numberControl?.setCaret(nil)
        }
    }

    fileprivate func backspace(selection: NSRange) -> Bool {
        if model.number.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.focus(.code, selectsAll: false)
            }
            return false
        }
        guard selection.length == 0, selection.location == (model.number as NSString).length, model.removeTrailingSeparator() else { return false }
        refresh()
        numberControl?.setCaret(nil)
        return true
    }

    fileprivate func focus(_ field: AuthPhoneField, selectsAll: Bool) {
        control(field)?.focus(selectsAll: selectsAll)
    }

    private func apply(_ change: AuthPhoneInputChange?) {
        guard let change else { return }
        if let reported = change.reported {
            typed = !reported.isEmpty
        }
        refresh()
        if let focus = change.focus {
            self.focus(focus, selectsAll: change.focusSelectsAll)
        }
        if let caret = change.numberCaret {
            numberControl?.setCaret(caret)
        }
    }
}

final class AuthPhoneGhostView: NSView {
    var text: NSAttributedString? {
        didSet {
            needsDisplay = true
        }
    }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityElement() -> Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        guard let text, let context = NSGraphicsContext.current?.cgContext else { return }
        let smooth = context.convertToDeviceSpace(CGSize(width: 1, height: 1)).width == 1
        context.saveGState()
        context.setAllowsFontSmoothing(smooth)
        context.setShouldSmoothFonts(smooth)
        text.draw(at: .zero)
        context.restoreGState()
    }
}

private final class AuthPhoneFieldView: NSView {
    var arranged: (() -> Void)?
    var attached: (() -> Void)?

    override var isFlipped: Bool { true }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        super.resizeSubviews(withOldSize: oldSize)
        arranged?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            attached?()
        }
    }
}

public final class AuthPhoneFieldLoomControl: NSObject, LoomNativeTextInput, NSTextFieldDelegate {
    enum Role {
        case code
        case number

        init?(id: String) {
            switch id {
            case AuthPhoneFields.codeID: self = .code
            case AuthPhoneFields.numberID: self = .number
            default: return nil
            }
        }

        var field: AuthPhoneField {
            self == .code ? .code : .number
        }
    }

    let role: Role
    private let fields: AuthPhoneFields
    private let container = AuthPhoneFieldView(frame: .zero)
    private let field = NSTextField()
    private let ghost = AuthPhoneGhostView(frame: .zero)
    private var secondary = NSColor.gray
    private var applying = false
    private var appliedInk: NSColor?
    private var appliedPlaceholder: String?
    private var appliedPlaceholderColor: NSColor?
    private var appliedGhost: (text: String, hidden: Int, color: NSColor)?

    public var view: NSView { container }
    public var responder: NSResponder? { field.currentEditor() ?? field }
    public var onSubmit: ((String) -> Void)?

    public static func environment(_ base: LoomUIEnvironment, fields: AuthPhoneFields) -> LoomUIEnvironment {
        base.derived {
            var context = base.refreshTheme()
            let make = context.makeNativeControl
            let preview = context.previewNativeControl
            context.nativeControls.insert(.textField)
            if let preview {
                context.previewNativeControl = { element, size, scale in
                    if element.kind == .textField, Role(id: element.style.id) != nil { return nil }
                    return preview(element, size, scale)
                }
            }
            context.makeNativeControl = { element, changed in
                if element.kind == .textField, let role = Role(id: element.style.id) {
                    return AuthPhoneFieldLoomControl(role: role, fields: fields)
                }
                return make?(element, changed)
            }
            return context
        }
    }

    private init(role: Role, fields: AuthPhoneFields) {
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
        if role == .number {
            container.addSubview(ghost)
        }
        container.addSubview(field)
        container.arranged = { [weak self] in
            self?.arrange()
        }
        container.attached = { [weak self] in
            self?.focusIfPreferred()
        }
        fields.attach(self)
        sync()
    }

    public func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let style = element.style
        let font = NSFont.code(.title)
        if field.font != font {
            field.font = font
            appliedGhost = nil
        }
        let ink = NSColor(cgColor: theme.color(element.effectiveForeground, default: "text"))
        if appliedInk != ink {
            appliedInk = ink
            field.textColor = ink
        }
        let secondary = NSColor(cgColor: theme.color(nil, default: "secondary")) ?? .gray
        if self.secondary != secondary {
            self.secondary = secondary
        }
        let editable = !style.disabled
        field.isEditable = editable
        (field.currentEditor() as? NSTextView)?.isEditable = editable
        field.cell?.setAccessibilityLabel(style.accessibilityLabel)
        switch role {
        case .code:
            if appliedPlaceholder != style.placeholder || appliedPlaceholderColor != secondary {
                appliedPlaceholder = style.placeholder
                appliedPlaceholderColor = secondary
                field.placeholderAttributedString = NSAttributedString(string: style.placeholder, attributes: [
                    .font: NSFont.normal(.header),
                    .foregroundColor: secondary,
                ])
            }
        case .number:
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
        guard role == .number else { return }
        let ghostState = fields.model.ghost(placeholder: fields.placeholder)
        if let applied = appliedGhost, applied.text == ghostState.text, applied.hidden == ghostState.hidden, applied.color == secondary {
            return
        }
        appliedGhost = (ghostState.text, ghostState.hidden, secondary)
        let attributed = NSMutableAttributedString(string: ghostState.text, attributes: [
            .font: NSFont.code(.title),
            .foregroundColor: secondary,
        ])
        if ghostState.hidden > 0 {
            attributed.addAttribute(.foregroundColor, value: NSColor.clear, range: NSRange(location: 0, length: ghostState.hidden))
        }
        ghost.text = attributed
        arrange()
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
        guard !fields.locked else {
            sync()
            return
        }
        let text = field.stringValue
        switch role {
        case .code:
            fields.codeEdited(text)
        case .number:
            fields.numberEdited(text, caret: field.currentEditor()?.selectedRange.location)
        }
    }

    public func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
        !fields.locked
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertNewline(_:)):
            fields.returnPressed(in: role.field)
            return true
        case #selector(NSResponder.deleteBackward(_:)):
            guard role == .number else { return false }
            return fields.backspace(selection: textView.selectedRange)
        case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)):
            fields.focus(role == .code ? .number : .code, selectsAll: true)
            return true
        default:
            return false
        }
    }

    private func arrange() {
        field.frame = container.bounds
        guard role == .number else { return }
        let height = ceil(ghost.text?.size().height ?? 0)
        ghost.frame = NSRect(x: 2, y: 2, width: max(0, container.bounds.width - 2), height: height)
    }

    private func focusIfPreferred() {
        guard fields.model.preferredField == role.field else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.container.window, window.firstResponder === window || window.firstResponder == nil else { return }
            window.makeFirstResponder(self.field)
        }
    }
}
