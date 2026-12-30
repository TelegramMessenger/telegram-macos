import Foundation

public enum PlatformTextAlignment: Hashable { case left, center, right, justified, natural }

public enum PlatformText {
    public static let singleLine = 1 as NSNumber
    public static let spacer = NSAttributedString.Key("CTRunDelegate")
}

public struct PlatformParagraph: Hashable {
    public var alignment = PlatformTextAlignment.natural
    public var firstIndent: CGFloat = 0
    public var indent: CGFloat = 0
    public var spacingBefore: CGFloat = 0
    public var spacingAfter: CGFloat = 0
    public var lineHeightMultiple: CGFloat = 0
    public var truncatesTail = false

    public init() {}
    public var attribute: AnyObject { Platform.current.textStyles.paragraph(self) }
}

public struct PlatformTextShadow: Hashable {
    public static let key = NSAttributedString.Key("NSShadow")
    public let color: PlatformColor
    public let offset: CGSize
    public let blur: CGFloat

    public init(color: PlatformColor, offset: CGSize, blur: CGFloat) { (self.color, self.offset, self.blur) = (color, offset, blur) }
    public var attribute: AnyObject { Platform.current.textStyles.shadow(self) }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.color == rhs.color && NSEqualSizes(lhs.offset, rhs.offset) && lhs.blur == rhs.blur }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(color)
        hasher.combine(offset.width)
        hasher.combine(offset.height)
        hasher.combine(blur)
    }
}

public protocol PlatformTextStyles: AnyObject {
    func shadow(_ shadow: PlatformTextShadow) -> AnyObject
    func native(_ image: PlatformImage) -> AnyObject?
    func ink(_ color: PlatformColor) -> AnyObject
    func color(of ink: Any?) -> PlatformColor?
    func paragraph(_ style: PlatformParagraph) -> AnyObject
    func font(_ font: AnyObject, bold: Bool?, italic: Bool?, weight: CGFloat?) -> AnyObject
    func isColorGlyphFont(_ font: AnyObject) -> Bool
    func metrics(of line: NSAttributedString) -> TextLineMetrics
    func spacer(width: CGFloat, ascent: CGFloat, descent: CGFloat) -> AnyObject?
    func attachment(_ content: PlatformTextAttachment) -> AnyObject
    func attachment(in value: Any?) -> PlatformTextAttachment?
}

public extension PlatformColor {
    var ink: AnyObject { Platform.current.textStyles.ink(self) }
    static func attribute(_ ink: Any?) -> PlatformColor? { Platform.current.textStyles.color(of: ink) }
}

final class HeadlessTextStyles: PlatformTextStyles {
    func native(_ image: PlatformImage) -> AnyObject? { nil }
    private final class Style<Value: Hashable>: Hashable {
        let value: Value
        init(_ value: Value) { self.value = value }
        static func == (lhs: Style, rhs: Style) -> Bool { lhs.value == rhs.value }
        func hash(into hasher: inout Hasher) { hasher.combine(value) }
    }

    private static func stored(_ value: AnyObject) -> AnyObject { [value] as NSArray }
    private static func value(in stored: Any?) -> Any? { (stored as? NSArray)?.firstObject }

    func ink(_ color: PlatformColor) -> AnyObject { Self.stored(Style(color)) }
    func shadow(_ shadow: PlatformTextShadow) -> AnyObject { Self.stored(Style(shadow)) }
    func color(of ink: Any?) -> PlatformColor? { (Self.value(in: ink) as? Style<PlatformColor>)?.value }
    func paragraph(_ style: PlatformParagraph) -> AnyObject { Self.stored(Style(style)) }
    func font(_ font: AnyObject, bold _: Bool?, italic _: Bool?, weight _: CGFloat?) -> AnyObject { font }
    func isColorGlyphFont(_: AnyObject) -> Bool { false }
    func metrics(of _: NSAttributedString) -> TextLineMetrics { TextLineMetrics(width: 0, ascent: 0, descent: 0, leading: 0) }
    func spacer(width _: CGFloat, ascent _: CGFloat, descent _: CGFloat) -> AnyObject? { nil }
    func attachment(_ content: PlatformTextAttachment) -> AnyObject { Self.stored(content) }
    func attachment(in value: Any?) -> PlatformTextAttachment? { Self.value(in: value) as? PlatformTextAttachment }
}

public extension PlatformServicing {
    var textStyles: PlatformTextStyles { Platform.hostTextStyles ?? HeadlessTextStyles() }
}

public struct PlatformTextLineRules {
    public typealias Room = (x: CGFloat, width: CGFloat, before: CGFloat, after: CGFloat)

    public static let none = PlatformTextLineRules(block: NSAttributedString.Key("none"), plain: (0, 0, 0, 0), first: (0, 0, 0, 0), following: (0, 0, 0, 0))

    public let block: NSAttributedString.Key
    public let plain: Room
    public let first: Room
    public let following: Room

    public init(block: NSAttributedString.Key, plain: Room, first: Room, following: Room) {
        self.block = block
        self.plain = plain
        self.first = first
        self.following = following
    }

    public func room(at index: Int, opening: Bool, in text: NSAttributedString) -> Room {
        guard index >= 0, index < text.length, text.attribute(block, at: index, effectiveRange: nil) != nil else { return plain }
        let pair = NSRange(location: opening ? index - 1 : index, length: 2)
        guard pair.location >= 0, NSMaxRange(pair) <= text.length else { return first }
        var same = NSRange()
        _ = text.attribute(block, at: index, longestEffectiveRange: &same, in: pair)
        return same.length == 2 ? following : first
    }
}

public struct PlatformTextFragment: Equatable {
    public let range: NSRange
    public let rect: CGRect

    public init(range: NSRange, rect: CGRect) { (self.range, self.rect) = (range, rect) }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.range == rhs.range && NSEqualRects(lhs.rect.normalized, rhs.rect.normalized) }
}

public protocol PlatformTextLayout: AnyObject {
    var text: NSMutableAttributedString { get }
    var size: CGSize { get set }
    var lineLimit: Int { get set }
    var truncatesTail: Bool { get set }
    var linePadding: CGFloat { get set }
    var lineFragments: [(frame: CGRect, text: String)] { get }
    var usedRect: CGRect { get }
    var firstBaseline: CGPoint? { get }
    var lineCount: Int { get }
    var isComplete: Bool { get }
    var canMeasureInPlace: Bool { get }
    func invalidate()
    func complete()
    func covers(_ range: NSRange) -> Bool
    func rect(of range: NSRange) -> CGRect
    func lines(in range: NSRange) -> [PlatformTextFragment]
    func lineBounds(of range: NSRange) -> CGRect
    func highlights(of range: NSRange) -> [CGRect]
    func range(in rect: CGRect) -> NSRange
    func index(at point: CGPoint) -> Int
    func setInk(_ color: PlatformColor?, in range: NSRange)
    func draw(_ range: NSRange, at origin: CGPoint)
}

public struct PlatformTextMenuItem {
    public var title = ""
    public var action: String?
    public var command: String?
    public var isChecked: Bool?
    public var icon: Any?
    public var symbol: String?
    public var children: [PlatformTextMenuItem] = []

    public init(title: String, action: String? = nil, command: String? = nil, isChecked: Bool? = nil, icon: Any? = nil, symbol: String? = nil, children: [PlatformTextMenuItem] = []) {
        (self.title, self.action, self.command, self.isChecked) = (title, action, command, isChecked)
        (self.icon, self.symbol, self.children) = (icon, symbol, children)
    }

    public static let separator = PlatformTextMenuItem(title: "")
    public var isSeparator: Bool { title.isEmpty && action == nil && children.isEmpty }
}

public struct PlatformTextMenu {
    public var removed: [Int] = []
    public var insertions: [(index: Int, items: [PlatformTextMenuItem])] = []
    public var formats: PlatformTextMenuItem?
    public var translate: (item: PlatformTextMenuItem, replaced: Int?)?
    public let settings: PlatformTextMenuItem?

    public init(settings: PlatformTextMenuItem? = nil) { self.settings = settings }
}

public protocol PlatformTextEditingHost: AnyObject {
    func allowsEditorChange(in range: NSRange, replacement: String) -> Bool
    func filterEditorSelection(_ proposed: NSRange, from current: NSRange) -> NSRange
    func editorTextChanged()
    func editorSelectionChanged()
    func editorHistoryApplied()
}

public struct PlatformTextCommand {
    public enum Kind: Equatable { case correction(String), ignoreSpelling, learnSpelling, cut, copy, paste, selectAll, checkSpelling(isOn: Bool), correctSpelling(isOn: Bool) }

    public let kind: Kind
    public let perform: () -> Void

    public init(_ kind: Kind, perform: @escaping () -> Void) { (self.kind, self.perform) = (kind, perform) }
}

public protocol PlatformTextEditorHost: PlatformTextEditingHost {
    var acceptsPastedImages: Bool { get }
    var allowsInputContextChanges: Bool { get }
    func insertFromInputContext(_ text: String, native: () -> Void)
    func editorAcceptsFirstMouse(_ event: PlatformInputEvent) -> Bool
    func handleEditorPress(_ event: PlatformInputEvent, native: () -> Void)
    func handleEditorKey(_ event: PlatformInputEvent, insertNewline: () -> Void) -> Bool
    func moveEditorCaret(native: () -> Void)
    func copySelection(native: () -> Void)
    func cutSelection(native: () -> Void)
    func pasteSelection(native: () -> Void)
    func readEditorSelection(from pasteboard: PlatformPasteboard) -> Bool?
    func editorMenu(_ items: [PlatformTextMenuItem]) -> PlatformTextMenu?
    func performEditorAction(_ action: String)
    func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool
    func editorDidProcessEditing(_ range: NSRange)
    func editorLayoutInvalidated()
    func editorLayoutCompleted()
    func editorDidBeginEditing()
    func editorDidFinishEditing()
    func editorWillChangeResponder()
}

public extension PlatformTextEditorHost {
    var acceptsPastedImages: Bool { false }
    func canPasteAttachment(from board: PlatformPasteboard) -> Bool {
        acceptsPastedImages && (board.canReadImage || board.availableType(from: [.fileURL]) != nil)
    }
    var allowsInputContextChanges: Bool { true }
    func allowsEditorChange(in range: NSRange, replacement: String) -> Bool { true }
    func filterEditorSelection(_ proposed: NSRange, from current: NSRange) -> NSRange { proposed }
    func editorTextChanged() {}
    func editorSelectionChanged() {}
    func editorHistoryApplied() {}
    func insertFromInputContext(_ text: String, native: () -> Void) { native() }
    func editorAcceptsFirstMouse(_ event: PlatformInputEvent) -> Bool { false }
    func handleEditorPress(_ event: PlatformInputEvent, native: () -> Void) { native() }
    func handleEditorKey(_ event: PlatformInputEvent, insertNewline: () -> Void) -> Bool { false }
    func moveEditorCaret(native: () -> Void) { native() }
    func copySelection(native: () -> Void) { native() }
    func cutSelection(native: () -> Void) { native() }
    func pasteSelection(native: () -> Void) { native() }
    func readEditorSelection(from pasteboard: PlatformPasteboard) -> Bool? { nil }
    func editorMenu(_ items: [PlatformTextMenuItem]) -> PlatformTextMenu? { PlatformTextMenu() }
    func performEditorAction(_ action: String) {}
    func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool { false }
    func editorDidProcessEditing(_ range: NSRange) {}
    func editorLayoutInvalidated() {}
    func editorLayoutCompleted() {}
    func editorDidBeginEditing() {}
    func editorDidFinishEditing() {}
    func editorWillChangeResponder() {}
}

public protocol PlatformTextEditing: AnyObject {
    var string: String { get }
    var typingAttributes: [NSAttributedString.Key: Any] { get set }
    func attributedString() -> NSAttributedString
    func selectedRange() -> NSRange
    func setSelectedRange(_ range: NSRange)
    func markedRange() -> NSRange
    func setMarkedText(_ text: String, selectedRange: NSRange, replacementRange: NSRange)
    func unmarkText()
    func insertText(_ text: String, replacementRange: NSRange)
    func replaceText(in range: NSRange, with text: NSAttributedString)
    func replaceQuietly(in range: NSRange, with text: NSAttributedString)

    var isApplyingHistory: Bool { get }
    var allowsHistoryChanges: (() -> Bool)? { get set }
    func clearHistory()
}

public enum PlatformSelectionCommand: String {
    case copy = "copy:", delete = "delete:", uppercase = "uppercaseWord:", lowercase = "lowercaseWord:", capitalize = "capitalizeWord:"
}

public protocol PlatformTextEditor: PlatformTextEditing {
    var host: PlatformTextEditorHost? { get set }
    var surface: PlatformHost { get }
    var layout: PlatformTextLayout { get }
    var isSettled: Bool { get }
    var defaultAttributes: [NSAttributedString.Key: Any] { get set }
    func performSelectionCommand(_ command: PlatformSelectionCommand)

    var textInset: CGSize { get set }
    var alignment: PlatformTextAlignment { get set }
    var isRightToLeft: Bool { get set }
    var caretColor: PlatformColor { get set }
    var selectionColor: PlatformColor { get set }
    var backgroundColor: PlatformColor { get set }
    var isEditable: Bool { get set }
    var showsFocusRing: Bool { get set }
    var appearance: PlatformAppearance? { get set }
    var isDark: Bool { get }
    func caretRect(at index: Int) -> CGRect
    func hideCaret() -> (() -> Void)?
    func redraw(afterEdit: Bool)
    func setAccessibilityLabel(_ label: String?)
    func keepTextAsTyped()
}

public extension PlatformTextEditing {
    func hasMarkedText() -> Bool { markedRange().location != NSNotFound }
}

public extension PlatformTextEditor {
    var textStorage: NSMutableAttributedString { layout.text }
    var textContainerOrigin: CGPoint { CGPoint(x: textInset.width, y: textInset.height) }
    func characterIndex(at point: CGPoint) -> Int { layout.index(at: CGPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)) }
}

public protocol PlatformTextEditors: AnyObject {
    init()
    func makeEditor(size: CGSize, attributes: [NSAttributedString.Key: Any], rules: PlatformTextLineRules) -> PlatformTextEditor
    func makeLayout(size: CGSize, rules: PlatformTextLineRules) -> PlatformTextLayout
    func makeFlow(_ text: NSAttributedString, width: CGFloat) -> PlatformTextFlow?
}

public extension Platform {
    static let textDidChange = Notification.Name("NSTextDidChangeNotification")
    static let textSelectionDidChange = Notification.Name("NSTextViewDidChangeSelectionNotification")
    static var hostTextStyles: PlatformTextStyles?
    static var textEditors: PlatformTextEditors? = {
        #if canImport(ObjectiveC)
        return (NSClassFromString("TGPlatformTextEditors") as? PlatformTextEditors.Type)?.init()
        #else
        return nil
        #endif
    }()
}
