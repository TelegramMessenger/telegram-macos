import AppKit
import LoomAppKit; import Colors; import FoundationUtils
import LoomCore
import LoomUI
import ColorPalette
import Localization

public extension ChatInputTextView {
    static func rawTextHeight(for text: String, width: CGFloat) -> CGFloat {
        let size = LoomTypesetter.Text(text, font: LoomFont.normal(.text)).containerSize(in: ChatInputTextContainer(size: CGSize(width: width, height: 1000000.0)))
        return ceil(size.height + (text.isEmpty ? 2 : 0))
    }
}


@objc public class InputViewUndoItem : NSObject {
    var was: NSAttributedString
    var be: NSAttributedString
    var wasRange: NSRange
    var beRange: NSRange

    public init(was: NSAttributedString, be: NSAttributedString, wasRange: NSRange, beRange: NSRange) {
        self.was = was
        self.be = be
        self.wasRange = wasRange
        self.beRange = beRange
    }
}

private func isEnterEvent(_ theEvent: NSEvent) -> Bool {
    return (theEvent.keyCode == 0x24 || theEvent.keyCode ==  0x4C)
}

public enum InputViewTransformReason {
    case attribute(ChatTextInputStyle)
    case url
    case date
    case clear
    case toggleQuote(TextInputTextQuoteAttribute, NSRange)
}

public protocol ChatInputTextViewDelegate: AnyObject {
    
    func chatInputTextViewDidUpdateText()
    func chatInputTextViewDidChangeSelection(dueToEditing: Bool)
    func chatInputTextViewDidBeginEditing()
    func chatInputTextViewDidFinishEditing()
        
    func chatInputTextView(shouldChangeTextIn _: NSRange, replacementText _: String) -> Bool
    
    func inputTextCanTransform() -> Bool
    func inputTextSimpleTransform() -> Bool
    func inputApplyTransform(_ reason: InputViewTransformReason)
    
    func inputViewIsEnabled(_ event: NSEvent) -> Bool
    func inputViewProcessEnter(_ theEvent: NSEvent) -> Bool
    func inputViewMaybeClosed() -> Bool
    
    func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool
    func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool
    
    func inputViewRevealSpoilers()

    func inputViewResponderDidUpdate()

    func inputTextCanTranslate() -> Bool
    func inputTextTranslateLockIcon() -> NSImage?
    func inputTextTranslateSelected()
}

public extension ChatInputTextViewDelegate {
    func inputTextCanTranslate() -> Bool { return false }
    func inputTextTranslateLockIcon() -> NSImage? { return nil }
    func inputTextTranslateSelected() { }
}

public final class ChatInputTextView: NSObject, NSLayoutManagerDelegate {
    public let scrollView: ScrollView

    public var allowsUndoMutation: (() -> Bool)? {
        get { loomEditor.editor.allowsHistoryChanges }
        set { loomEditor.editor.allowsHistoryChanges = newValue }
    }
    private weak var pendingHistoryDelegate: ChatInputTextViewDelegate?
    private var editedSinceSelectionChange = false

    public func removeAllUndoActions() {
        loomEditor.undoManager?.removeAllActions()
    }
    
    public weak var delegate: ChatInputTextViewDelegate?

    private var selectionChangedForEditedText: Bool = false
    private var isPreservingSelection: Bool = false
    
    public var textView: any ComposerEditor { loomEditor }
    public let editorMount: LoomHostFramedControl
    let loomEditor: ComposerLoomEditor
    public var editorResponder: NSResponder { loomEditor.view }

    private var quoteContinuation: (location: Int, quote: TextInputTextQuoteAttribute)?
    private var insertedText: String?

    private let typingColorPolicy = TypingColorPolicy.cached
    private var initialTypingForegroundColor: Any?
    private var capturedInitialTypingForegroundColor: Bool = false
    private var isReplacingContent: Bool = false

    public var tokens: InputTextTokens? {
        didSet {
            self.updateTextElements()
        }
    }

    public var theme: InputViewTheme = InputViewTheme.current {
        didSet {
            if self.theme != oldValue {
                self.updateTextElements()
            }
        }
    }



    private let customTextContainer: ChatInputTextContainer
    private let customTextStorage: NSTextStorage
    private let customLayoutManager: NSLayoutManager

    private let measurementTextContainer: ChatInputTextContainer
    private let measurementTextStorage: NSTextStorage
    private struct LayoutMeasurement {
        let width: CGFloat
        let textHeight: CGFloat
        let lineCount: Int?
    }
    private var loomMeasurement: LayoutMeasurement?
    private var storageVersion: UInt64 = 0
    private var measurementStorageVersion: UInt64?
    private let measurementLayoutManager: NSLayoutManager

    private var quoteDecoration: EditableQuoteDecoration?
    private var blockQuoteActions: [(TextInputTextQuoteAttribute, NSRange)] = []
    private var spoilerPresentation: EditableSpoilerPresentation?
    private var tokenViews: [Int: EditableInputToken] = [:]


    public var defaultTextContainerInset: NSEdgeInsets = NSEdgeInsets() {
        didSet {
            if !NSEdgeInsetsEqual(defaultTextContainerInset, oldValue) {
                loomEditor.editor.textInset = CGSize(width: defaultTextContainerInset.left, height: 5)
                self.updateTextContainerInset()
            }
        }
    }

    private var checkedStyle: ComposerAttributeStyle?
    private var checkedLength = 0

    private var defersOverlayLayout = false
    private var needsOverlayLayout = false
    private var hasTokenTemporaryAttributes = false
    private var spoilerLayoutOrigin: CGPoint?

    private let settingsKey = "TGGrowingTextView"
    
    private var placeholder: EditablePlaceholderLabel?
    public var placeholderMaxLines: Int32 = 1 {
        didSet {
            if placeholderMaxLines != oldValue {
                self.updatePlaceholder(animated: false)
            }
        }
    }
    public var placeholderString: LoomCoreTextBackend.Label? = nil {
        didSet {
            updatePlaceholder(animated: false)
        }
    }
    
    
    private let emojiContent: EditableEmojiOverlay

    public var emojiLayerProvider: ((TextInputTextCustomEmojiAttribute, NSSize, InputViewTheme) -> (any InputEmojiLayerAttachment)?)? {
        get { emojiContent.emojiLayerProvider }
        set { emojiContent.emojiLayerProvider = newValue }
    }

    public var emojiAttachments: [any InputEmojiLayerAttachment] {
        emojiContent.emojiAttachments
    }

    private var containerView: NSView { emojiContent.documentView }
    
    public var selectedRange: NSRange {
        get {
            return self.textView.selectedRange()
        } set(value) {
            if self.textView.selectedRange() != value {
                self.textView.setSelectedRange(value)
            }
        }
    }
    
    public func highlight(for range: NSRange, whole: Bool) -> NSRect {
        return self.highlightRect(forRange: range, whole: whole)
    }
    
    public var attributedText: NSAttributedString {
        get {
            return self.textView.attributedString()
        } set(value) {
            if self.textView.attributedString() != value {
                
                let selectedRange = self.textView.selectedRange()
                let preserveSelectedRange = selectedRange.location != self.textView.textStorage?.length
                
                self.setAttributedString(value)
                
                if preserveSelectedRange {
                    let clampedLocation = min(selectedRange.location, value.length)
                    let clampedLength = min(selectedRange.length, value.length - clampedLocation)
                    self.isPreservingSelection = true
                    self.textView.setSelectedRange(NSRange(location: clampedLocation, length: clampedLength))
                    self.isPreservingSelection = false
                }
                self.updateTextContainerInset()
            }
        }
    }
    
    public var inputView: any ComposerEditor {
        return self.textView
    }

    public init(frame: CGRect) {
        self.customTextContainer = ChatInputTextContainer(size: CGSize(width: 340, height: 100000.0))

        self.measurementTextContainer = ChatInputTextContainer(size: CGSize(width: 340, height: 100000.0))
        self.measurementLayoutManager = NSLayoutManager()
        self.measurementTextStorage = NSTextStorage()
        self.measurementTextStorage.addLayoutManager(self.measurementLayoutManager)
        self.measurementLayoutManager.addTextContainer(self.measurementTextContainer)

        let editor = ComposerLoomEditor(textContainer: customTextContainer, attributes: [
            .font: LoomFont.normal(.text), .foregroundColor: NSColor.textColor, .paragraphStyle: NSParagraphStyle.default
        ])
        self.customLayoutManager = editor.editor.layoutManager
        self.customTextStorage = editor.editor.textStorage
        self.loomEditor = editor
        let mount = EditableEditorNativeMount(editor.view)
        self.editorMount = mount
        self.emojiContent = EditableEmojiOverlay(editorMount: mount)
        self.scrollView = ScrollView(frame: frame)
        super.init()

        editor.host = self
        editor.editor.textInset = CGSize(width: defaultTextContainerInset.left, height: 5)
        editor.editor.undoManager?.levelsOfUndo = 50
        editor.backgroundColor = PlatformColor(0xff0000).withAlphaComponent(0.01).nsColor

        self.customTextContainer.widthTracksTextView = false
        self.customTextContainer.heightTracksTextView = false

        self.measurementTextContainer.widthTracksTextView = false
        self.measurementTextContainer.heightTracksTextView = false

        self.customLayoutManager.delegate = self
        self.measurementLayoutManager.delegate = self

        self.updateTextElements()

        containerView.frame = scrollView.bounds
        editorMount.view.frame = scrollView.bounds
        emojiContent.place(at: scrollView.bounds, transition: .immediate)

        scrollView.documentView = containerView
        if editorMount.view.superview !== containerView {
            containerView.addSubview(editorMount.view)
        }
        Self.owners.setObject(self, forKey: editorResponder)
        Self.owners.setObject(self, forKey: textView)
        
        scrollView.backgroundColor = .clear
        scrollView.layer?.backgroundColor = PlatformColor.clear.cgColor
        scrollView.hitTestRedirect = { [weak self] target, point in
            guard let self else { return nil }
            let documentPoint = self.containerView.convert(point, from: self.scrollView.superview)
            if target === self.placeholder?.view || self.emojiContent.containsMedia(at: documentPoint) {
                return self.scrollView.contentView
            }
            return nil
        }
    }

    func editorHistoryApplied() {
        guard let delegate = pendingHistoryDelegate else { return }
        pendingHistoryDelegate = nil
        delegate.chatInputTextViewDidUpdateText()
    }

    func allowsEditorChange(in range: NSRange, replacement: String) -> Bool {
        guard willEditCharacters(in: range, replacement: replacement) else { return false }
        return delegate?.chatInputTextView(shouldChangeTextIn: range, replacementText: replacement) ?? true
    }

    func filterEditorSelection(_ proposed: NSRange, from current: NSRange) -> NSRange {
        guard let tokens = self.tokens else { return proposed }
        return InputTextTokenRanges.selection(proposed, from: current, tokens: tokens.ranges(in: textView.string))
    }

    private func updateAfterUndo() {
        let width = scrollView.frame.width
        updateLayout(size: scrollView.frame.size, textHeight: textHeightForWidth(width), transition: .immediate)
        updatePlaceholder(animated: scrollView.window != nil)
        if let undoManager = loomEditor.undoManager, undoManager.isUndoing || undoManager.isRedoing {
            pendingHistoryDelegate = delegate
        }
    }

    private static let owners = NSMapTable<AnyObject, ChatInputTextView>.weakToWeakObjects()

    public static func owner(of editor: AnyObject) -> ChatInputTextView? {
        guard let owner = owners.object(forKey: editor), owner.editorResponder === editor || owner.textView === editor else { return nil }
        return owner
    }

    func editorTextChanged() {
        self.updatePlaceholder(animated: true)

        CATransaction.begin()
        self.selectionChangedForEditedText = true
        self.editedSinceSelectionChange = true

        self.updateTextContainerInset {
            self.applyTypingTransform()
            self.delegate?.chatInputTextViewDidUpdateText()
        }
        CATransaction.commit()

    }
    
    func editorSelectionChanged() {
        if self.isPreservingSelection {
            return
        }
        self.selectionChangedForEditedText = editedSinceSelectionChange
        self.editedSinceSelectionChange = false
        self.updateTokenSelection()
        
        DispatchQueue.main.async { [weak self] in
            guard let `self` = self else {
                return
            }
            self.delegate?.chatInputTextViewDidChangeSelection(dueToEditing: self.selectionChangedForEditedText)
        }
    }

    public var alignsCaretToText = false
    public var textAnchorHeight: CGFloat?
    public var animatesTextPlacement = false

    private lazy var viewportPresentation = EditableViewportPresentation()

    static func place(_ view: NSView, at frame: NSRect, transition: ContainedViewLayoutTransition) {
        if view.frame.size != frame.size {
            view.setFrameSize(frame.size)
        }
        switch transition {
        case let .animated(duration, curve):
            view._change(pos: frame.origin, animated: true, duration: duration, timingFunction: curve)
        default:
            if view.frame.origin != frame.origin {
                view.layer?.removeAnimation(forKey: "position")
                view.setFrameOrigin(frame.origin)
            }
        }
    }

    public func updateLayout(size: CGSize, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        let movingCaret = alignsCaretToText && (customTextStorage.length == 0 || editorMount.view.frame.minX != 0)
        let layout = viewportPresentation?.layout(for: size, textHeight: textHeight, anchor: textAnchorHeight,
                                                   allowsAnimation: animatesTextPlacement && !movingCaret, animatedTransition: transition.isAnimated,
                                                   textAttached: textView.window != nil, emojiAttached: containerView.window != nil)
        let viewportFrame = CGRect(origin: .zero, size: size)
        let contentRect = layout?.document ?? viewportFrame
        var textRect = layout?.text ?? viewportFrame
        if alignsCaretToText, customTextStorage.length == 0 {
            let caret = loomEditor.editor.caretRect(at: 0)
            let padding = customTextContainer.lineFragmentPadding
            textRect.origin.x += rightToLeftInterface ? padding : -padding
            textRect.origin.y = round(textRect.midY - caret.height / 2) - caret.minY
        }
        ContainedViewLayoutTransition.immediate.updateFrame(view: containerView, frame: contentRect)
        ChatInputTextView.place(editorMount.view, at: textRect, transition: layout?.animateText == true ? transition : .immediate)
        emojiContent.place(at: textRect, transition: layout?.animateEmoji == true ? transition : .immediate)

        if let placeholder = self.placeholder, placeholder.isVisible {
            placeholder.resize(size.width)
            if let frame = placeholderFrame(placeholder, size: size) {
                transition.updateFrame(view: placeholder.view, frame: frame)
            }
        }

        updateTextLayout(size: size)
        
        if let viewportPresentation {
            scrollView.verticalScrollElasticity = viewportPresentation.allowsElasticity(documentHeight: scrollView.contentView.documentRect.height,
                                                                                        viewportHeight: scrollView.frame.height) ? .allowed : .none
        }
    }
    
    private func placeholderFrame(_ placeholder: EditablePlaceholderLabel, size: CGSize) -> CGRect? {
        placeholder.place(viewport: size, documentHeight: containerView.frame.height, lineLimit: placeholderMaxLines,
                          rightToLeft: rightToLeftInterface, caret: alignsCaretToText)
    }

    public var rightToLeftInterface = false {
        didSet {
            guard rightToLeftInterface != oldValue else { return }
            applyInterfaceAlignment()
            if let placeholder, placeholder.isVisible, let frame = placeholderFrame(placeholder, size: scrollView.frame.size) {
                placeholder.view.setFrameOrigin(frame.origin)
            }
        }
    }

    private func applyInterfaceAlignment() {
        loomEditor.editor.interfaceRightToLeft = rightToLeftInterface
    }

    private func updatePlaceholder(animated: Bool) {
        if placeholder == nil, placeholderString != nil {
            placeholder = EditablePlaceholderLabel()
        }
        guard let placeholder else { return }
        let view = placeholder.view
        let wasVisible = placeholder.isVisible
        placeholder.setContent(hasPlaceholder: placeholderString != nil, textLength: textView.textStorage?.length ?? 0,
                               animated: animated, rightToLeft: rightToLeftInterface, immediate: alignsCaretToText)
        if placeholder.isVisible, let placeholderString {
            if view.superview == nil {
                containerView.addSubview(view, positioned: .below, relativeTo: containerView.subviews.first)
            }
            placeholder.update(placeholderString, width: scrollView.frame.width, lineLimit: Int(placeholderMaxLines))
            if let frame = placeholderFrame(placeholder, size: scrollView.frame.size) {
                view.setFrameOrigin(frame.origin)
            }
            view.updateNow()
        } else if wasVisible {
            view.updateNow()
            if !placeholder.isAnimated {
                view.removeFromSuperview()
            }
        }
    }

    public func scrollToCursor() {
        let cursor = NSRange(location: NSMaxRange(selectedRange), length: 0)
        let lineRect = self.highlightRect(forRange: cursor, whole: true)
        if let target = viewportPresentation?.cursorTarget(lineOrigin: lineRect.origin, documentHeight: scrollView.contentView.documentRect.height,
                                                           viewportHeight: scrollView.frame.height, visible: scrollView.documentVisibleRect) {
            scrollView.contentView.scroll(to: target)
        }
    }
}


private struct EditableQuoteGeometry {
    enum Relation: Int {
        case plain
        case continuing
        case boundary
    }

    struct Fragment {
        let xOffsets: [CGFloat]
        let widthOffsets: [CGFloat]
        let paragraphSpacing: CGFloat
    }

    let fragments: [Fragment]
    let bottomInsets: [[CGFloat]]

    static let cached: EditableQuoteGeometry? = {
        guard let runtime = EditableLoom.runtime("input.editable.quote-geometry"),
              runtime.handle("prepare"), let rows = runtime.value(of: "fragments")?.asList,
              let edges = runtime.value(of: "bottomInsets")?.asList else { return nil }
        let fragments = rows.compactMap { value -> Fragment? in
            guard case let .record(fields) = value, let x = offsets(fields["x"]), let width = offsets(fields["width"]),
                  let spacing = fields["spacing"]?.asFiniteDouble else { return nil }
            return Fragment(xOffsets: x, widthOffsets: width, paragraphSpacing: CGFloat(spacing))
        }
        let bottomInsets = edges.compactMap { offsets($0) }
        guard fragments.count == 3, bottomInsets.count == 4 else { return nil }
        return EditableQuoteGeometry(fragments: fragments, bottomInsets: bottomInsets)
    }()

    private static func offsets(_ value: Value?) -> [CGFloat]? {
        guard let items = value?.asList else { return nil }
        let numbers = items.compactMap(\.asFiniteDouble)
        return numbers.count == items.count ? numbers.map { CGFloat($0) } : nil
    }
}

private extension NSTextStorage {
    func quoteRelation(at index: Int, neighborOffset: Int) -> EditableQuoteGeometry.Relation {
        guard index >= 0, index < length,
              let quote = attribute(TextInputAttributes.quote, at: index, effectiveRange: nil) as? NSObject else { return .plain }
        let neighbor = index + neighborOffset
        if neighbor >= 0, neighbor < length,
           let other = attribute(TextInputAttributes.quote, at: neighbor, effectiveRange: nil) as? NSObject,
           quote.isEqual(other) {
            return .continuing
        }
        return .boundary
    }
}

private final class ChatInputTextContainer: NSTextContainer {
    let quoteGeometry = EditableQuoteGeometry.cached

    override var isSimpleRectangularTextContainer: Bool {
        return false
    }
    
    override init(size: CGSize) {
        super.init(size: size)
    }
    
    required convenience init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func lineFragmentRect(forProposedRect proposedRect: CGRect, at characterIndex: Int, writingDirection baseWritingDirection: NSWritingDirection, remaining remainingRect: UnsafeMutablePointer<CGRect>?) -> CGRect {
        var result = super.lineFragmentRect(forProposedRect: proposedRect, at: characterIndex, writingDirection: baseWritingDirection, remaining: remainingRect)
        guard let quoteGeometry else { return result }
        let relation = layoutManager?.textStorage?.quoteRelation(at: characterIndex, neighborOffset: -1) ?? .plain
        let fragment = quoteGeometry.fragments[relation.rawValue]
        for offset in fragment.xOffsets { result.origin.x += offset }
        for offset in fragment.widthOffsets { result.size.width += offset }
        return result
    }
}

extension ChatInputTextView {
    public func willEditCharacters(in affectedCharRange: NSRange, replacement replacementString: String?) -> Bool {
        let length = self.customTextStorage.length
        if affectedCharRange.location != NSNotFound, affectedCharRange.location > length || affectedCharRange.length > length - affectedCharRange.location {
            return false
        }
        if let replacementString, let tokens = self.tokens, self.textView.markedRange().length == 0 {
            let adjusted = InputTextTokenRanges.edit(affectedCharRange, tokens: tokens.ranges(in: self.textView.string))
            if adjusted != affectedCharRange {
                guard adjusted.location <= length, adjusted.length <= length - adjusted.location else { return false }
                let replaced = (self.textView.string as NSString).substring(with: adjusted)
                DispatchQueue.main.async { [weak self] in
                    guard let self, NSMaxRange(adjusted) <= self.customTextStorage.length, (self.textView.string as NSString).substring(with: adjusted) == replaced else {
                        return
                    }
                    self.replaceTokenRange(adjusted, with: NSAttributedString(string: replacementString, attributes: self.textView.typingAttributes))
                }
                return false
            }
        }
        self.updateTypingForegroundColor()
        return true
    }

    private func replaceTokenRange(_ range: NSRange, with string: NSAttributedString) {
        guard NSMaxRange(range) <= self.customTextStorage.length else {
            return
        }
        self.textView.replaceText(in: range, with: string)
    }

    private func expandToken(_ range: NSRange, token: String) {
        guard let tokens = self.tokens, NSMaxRange(range) <= self.customTextStorage.length, (self.textView.string as NSString).substring(with: range) == token, let text = tokens.expanded(token) else {
            return
        }
        var attributes = self.customTextStorage.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: TextInputAttributes.quote)
        let string = self.textView.string as NSString
        let lead = range.location > 0 && string.character(at: range.location - 1) != 10
        let trail = NSMaxRange(range) < string.length && string.character(at: NSMaxRange(range)) != 10
        let body = text.trimmingCharacters(in: .newlines)
        let result = NSMutableAttributedString(string: (lead ? "\n" : "") + body + (trail ? "\n" : ""), attributes: attributes)
        result.addAttribute(TextInputAttributes.quote, value: TextInputTextQuoteAttribute(collapsed: false, pasted: true), range: NSMakeRange(lead ? 1 : 0, (body as NSString).length))
        self.replaceTokenRange(range, with: result)
    }

    private func collapsePasted(_ range: NSRange) -> Bool {
        guard let tokens = self.tokens, NSMaxRange(range) <= self.customTextStorage.length, let token = tokens.collapse((self.textView.string as NSString).substring(with: range)) else {
            return false
        }
        var attributes = self.customTextStorage.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: TextInputAttributes.quote)
        self.replaceTokenRange(range, with: NSAttributedString(string: token, attributes: attributes))
        return true
    }

    func updateTokenSelection() {
        let selected = self.textView.selectedRange()
        for view in self.tokenViews.values {
            view.select(selected)
        }
    }

    private struct TypingColorPolicy {
        enum Choice: String {
            case theme
            case initial
            case probe
        }

        let window: Int
        let keys: [NSAttributedString.Key]
        let startChoices: [Choice]
        let runChoices: [Choice]
        let exhausted: Choice

        static let cached: TypingColorPolicy? = {
            guard let document = EditableLoom.document("input.editable.typing-color"),
                  case let .record(plan)? = document.state.first(where: { $0.name == "plan" })?.initial,
                  let window = plan["window"]?.asInt, window > 0,
                  let order = plan["attributes"]?.asList,
                  let start = plan["start"]?.asList, let run = plan["run"]?.asList,
                  let exhausted = plan["exhausted"]?.asString.flatMap(Choice.init(rawValue:)) else { return nil }
            let attributes = ["spoiler": TextInputAttributes.spoiler, "customEmoji": TextInputAttributes.customEmoji,
                              "textMention": TextInputAttributes.textMention, "quote": TextInputAttributes.quote]
            let keys = order.compactMap { $0.asString.flatMap { attributes[$0] } }
            let startChoices = start.compactMap { $0.asString.flatMap(Choice.init(rawValue:)) }
            let runChoices = run.compactMap { $0.asString.flatMap(Choice.init(rawValue:)) }
            guard keys.count == order.count, startChoices.count == 4, runChoices.count == 4 else { return nil }
            return TypingColorPolicy(window: window, keys: keys, startChoices: startChoices, runChoices: runChoices, exhausted: exhausted)
        }()

        func choose(in storage: NSTextStorage, sameThemeColor: Bool) -> Choice {
            let start = startChoices[(storage.length > 0 ? 1 : 0) | (sameThemeColor ? 2 : 0)]
            guard start == .probe else { return start }
            var range = NSRange(location: 0, length: min(window, storage.length))
            while range.length > 0 {
                for key in keys {
                    var effective = NSRange()
                    let hasValue = storage.attribute(key, at: range.location, longestEffectiveRange: &effective, in: range) != nil
                    let choice = runChoices[(hasValue ? 1 : 0) | (effective.length < range.length ? 2 : 0)]
                    if choice != .probe { return choice }
                }
                range = NSRange(location: NSMaxRange(range), length: storage.length - NSMaxRange(range))
            }
            return exhausted
        }
    }

    private func updateTypingForegroundColor() {
        guard let textStorage = self.textView.textStorage else {
            return
        }
        if !self.capturedInitialTypingForegroundColor {
            self.initialTypingForegroundColor = self.textView.typingAttributes[.foregroundColor]
            self.capturedInitialTypingForegroundColor = true
        }
        let sameThemeColor = (self.initialTypingForegroundColor as? NSColor) == self.theme.textColor.nsColor
        let choice = typingColorPolicy?.choose(in: textStorage, sameThemeColor: sameThemeColor) ?? .theme
        let color: Any? = choice == .initial ? self.initialTypingForegroundColor : self.theme.textColor.nsColor
        let current = self.textView.typingAttributes[.foregroundColor]
        if let current = current as? NSObject, let color = color as? NSObject, current.isEqual(color) {
            return
        }
        if current == nil && color == nil {
            return
        }
        var typingAttributes = self.textView.typingAttributes
        typingAttributes[.foregroundColor] = color
        self.textView.typingAttributes = typingAttributes
    }

    public func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingBeforeGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        guard let storage = layoutManager.textStorage, let geometry = customTextContainer.quoteGeometry else { return 0 }
        let index = layoutManager.characterIndexForGlyph(at: glyphIndex)
        let relation = storage.quoteRelation(at: index, neighborOffset: -1)
        return geometry.fragments[relation.rawValue].paragraphSpacing
    }

    public func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        guard let storage = layoutManager.textStorage, let geometry = customTextContainer.quoteGeometry else { return 0 }
        let index = max(0, layoutManager.characterIndexForGlyph(at: glyphIndex) - 1)
        let relation = storage.quoteRelation(at: index, neighborOffset: 1)
        return geometry.fragments[relation.rawValue].paragraphSpacing
    }

    func rangeForStyleRefresh(_ style: ComposerAttributeStyle, storage: NSTextStorage) -> NSRange {
        let fullRange = NSMakeRange(0, storage.length)
        guard storage === customTextStorage, storage.delegate === loomEditor.editor, storage.editedMask.isEmpty, !self.textView.hasMarkedText() else {
            checkedLength = 0
            return fullRange
        }
        let prefix = min(checkedLength, storage.length)
        checkedLength = storage.length
        guard checkedStyle == style, prefix > 0 else {
            checkedStyle = style
            return fullRange
        }
        var run = NSRange()
        _ = storage.attributes(at: prefix - 1, effectiveRange: &run)
        return NSMakeRange(run.location, storage.length - run.location)
    }

    func editorDidProcessEditing(_ mask: NSTextStorageEditActions, range: NSRange) {
        guard mask.contains(.editedCharacters) || mask.contains(.editedAttributes) else { return }
        storageVersion &+= 1
        checkedLength = min(checkedLength, range.location)
        loomMeasurement = nil
        spoilerLayoutOrigin = nil
        if insertedText != nil { needsOverlayLayout = true }
    }

    public func layoutManagerDidInvalidateLayout(_ sender: NSLayoutManager) {
        if sender === customLayoutManager {
            spoilerLayoutOrigin = nil
            loomMeasurement = nil
        }
    }

    public func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        guard textContainer === self.customTextContainer, layoutFinishedFlag else {
            return
        }
        spoilerLayoutOrigin = nil
        self.updateTextElements(duringInsertion: insertedText != nil)
    }

    public func updateTextContainerInset() {
        self.updateTextContainerInset(after: {})
    }

    fileprivate func updateTextContainerInset(after edit: () -> Void) {
        let wasDeferred = self.defersOverlayLayout
        self.defersOverlayLayout = true
        edit()
        self.customLayoutManager.ensureLayout(for: self.customTextContainer)
        self.defersOverlayLayout = wasDeferred
        self.textView.needsDisplay = true
        self.updateTextElements()
    }

    var insets: NSEdgeInsets {
        var result = defaultTextContainerInset
        guard let geometry = customTextContainer.quoteGeometry, customTextStorage.length > 0 else { return result }
        let first = customTextStorage.attribute(TextInputAttributes.quote, at: 0, effectiveRange: nil) != nil
        let last = customTextStorage.attribute(TextInputAttributes.quote, at: customTextStorage.length - 1, effectiveRange: nil) != nil
        let edges = (first ? 2 : 0) + (last ? 1 : 0)
        for inset in geometry.bottomInsets[edges] { result.bottom += inset }
        return result
    }

    public func textHeightForWidth(_ width: CGFloat) -> CGFloat {
        return loomLayoutMeasurement(forWidth: width, countLines: false).height
    }

    private func prepareMeasurement(for width: CGFloat) {
        let measureSize = CGSize(width: width, height: 1000000.0)
        let canTrustVersion = customTextStorage.delegate === loomEditor.editor && customTextStorage.editedMask.isEmpty
        if canTrustVersion, measurementStorageVersion == storageVersion, measurementTextContainer.size == measureSize {
            return
        }
        if !canTrustVersion, measurementTextContainer.size == measureSize, measurementTextStorage == textView.attributedString() { return }
        if !canTrustVersion || measurementStorageVersion != storageVersion {
            measurementTextStorage.setAttributedString(self.textView.attributedString())
            measurementStorageVersion = canTrustVersion ? storageVersion : nil
        }
        measurementTextContainer.size = measureSize
        measurementLayoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: measurementTextStorage.length), actualCharacterRange: nil)
        measurementLayoutManager.ensureLayout(for: measurementTextContainer)
    }

    private var measuredTextHeight: CGFloat {
        measurementLayoutManager.usedRect(for: measurementTextContainer).height + (customTextStorage.length == 0 ? 2 : 0)
    }

    public func loomLayoutMeasurement(forWidth width: CGFloat, countLines: Bool) -> (height: CGFloat, lineCount: Int) {
        let canReuse = customTextStorage.delegate === loomEditor.editor && customLayoutManager.delegate === self && customTextStorage.editedMask.isEmpty
        let measurement: LayoutMeasurement
        if canReuse, let cached = loomMeasurement, cached.width == width, !countLines || cached.lineCount != nil {
            measurement = cached
        } else if canReuse, customTextStorage.length > 0, !self.textView.hasMarkedText(),
                  customTextContainer.size == CGSize(width: width, height: 1000000) {
            if customLayoutManager.firstUnlaidCharacterIndex() < customTextStorage.length {
                customLayoutManager.ensureLayout(for: customTextContainer)
            }
            if customLayoutManager.firstUnlaidCharacterIndex() == customTextStorage.length,
               customLayoutManager.extraLineFragmentTextContainer == nil {
                let height = customLayoutManager.usedRect(for: customTextContainer).height
                let lines = countLines ? lineCount(in: customTextContainer, layout: customLayoutManager) : nil
                measurement = LayoutMeasurement(width: width, textHeight: height, lineCount: lines)
            } else {
                prepareMeasurement(for: width)
                let lines = countLines ? lineCount(in: measurementTextContainer, layout: measurementLayoutManager) : nil
                measurement = LayoutMeasurement(width: width, textHeight: measuredTextHeight, lineCount: lines)
            }
        } else {
            prepareMeasurement(for: width)
            let lines = countLines ? lineCount(in: measurementTextContainer, layout: measurementLayoutManager) : nil
            measurement = LayoutMeasurement(width: width, textHeight: measuredTextHeight, lineCount: lines)
        }
        if canReuse {
            loomMeasurement = measurement
        }
        let insets = self.insets
        let height = measurement.textHeight + insets.top + insets.bottom + self.textView.textContainerOrigin.y * 2
        return (height, measurement.lineCount ?? 0)
    }

    private func lineCount(in container: NSTextContainer, layout: NSLayoutManager) -> Int {
        let glyphRange = layout.glyphRange(for: container)
        guard glyphRange.length > 0 else { return 0 }
        var count = 0
        layout.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, _, _ in
            count += 1
        }
        return count
    }

    func updateTextLayout(size: CGSize) {
        let measureSize = CGSize(width: size.width, height: 1000000.0)

        if self.textView.textContainer?.size != measureSize {
            self.textView.textContainer?.size = measureSize
            self.customLayoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: self.customTextStorage.length), actualCharacterRange: nil)
            self.customLayoutManager.ensureLayout(for: self.customTextContainer)
        }
        updateTextElements()
    }

    private func setAttributedString(_ attributedString: NSAttributedString) {
        self.customTextStorage.setAttributedString(attributedString)
    }


    public func updateTextElements() {
        updateTextElements(duringInsertion: false)
    }

    private func updateTextElements(duringInsertion: Bool) {
        let normalFont = LoomFont.normal(theme.fontSize)
        if loomEditor.editor.defaultAttributes[.font] as? NSFont != normalFont { loomEditor.editor.defaultAttributes[.font] = normalFont }
        if customTextStorage.length == 0, loomEditor.editor.typingAttributes[.font] as? NSFont != normalFont { loomEditor.editor.typingAttributes[.font] = normalFont }
        if self.textView.caretColor != theme.indicatorColor.nsColor { self.textView.caretColor = theme.indicatorColor.nsColor }
        let background = theme.backgroundColor.withAlphaComponent(0.01).nsColor
        if self.textView.backgroundColor != background { self.textView.backgroundColor = background }
        let selection = self.textView.selectedTextAttributes
        if selection.count != 1 || selection[.backgroundColor] as? NSColor != theme.selectingColor.nsColor { self.textView.selectedTextAttributes = [.backgroundColor: theme.selectingColor.nsColor] }

        if duringInsertion || defersOverlayLayout {
            needsOverlayLayout = true
            return
        }
        needsOverlayLayout = false
        self.validateBlockQuotes()
        self.validateSpoilers()
        self.validateEmojies()
        self.validateTokens()
    }

    private func validateTokens() {
        let textStorage = self.customTextStorage
        if self.hasTokenTemporaryAttributes {
            self.customLayoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: textStorage.length))
            self.hasTokenTemporaryAttributes = false
        }
        var valid: [Int] = []
        if let tokens = self.tokens {
            let string = textStorage.string as NSString
            let selected = self.textView.selectedRange()
            for (index, range) in tokens.ranges(in: textStorage.string).enumerated() {
                let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                guard self.customLayoutManager.isValidGlyphIndex(glyphRange.location) && self.customLayoutManager.isValidGlyphIndex(glyphRange.location + glyphRange.length - 1) else {
                    continue
                }
                let token = string.substring(with: range)
                guard let title = tokens.title(token) else {
                    continue
                }
                let overlay: EditableInputToken
                if let current = self.tokenViews[index] {
                    overlay = current
                } else {
                    guard let created = EditableInputToken() else { continue }
                    overlay = created
                    self.tokenViews[index] = overlay
                    self.editorMount.view.addSubview(overlay.view)
                }
                self.customLayoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.clear, forCharacterRange: range)
                self.hasTokenTemporaryAttributes = true

                var rect = self.customLayoutManager.boundingRect(forGlyphRange: glyphRange, in: self.customTextContainer)
                rect.origin.x += self.textView.textContainerOrigin.x
                rect.origin.y += self.textView.textContainerOrigin.y
                overlay.expand = { [weak self] in self?.expandToken(range, token: token) }
                overlay.update(frame: rect.insetBy(dx: 1, dy: 1), range: range, selected: selected, title: title,
                               accessibilityLabel: tokens.accessibilityLabel(token), theme: theme)
                valid.append(index)
            }
        }
        for (id, overlay) in self.tokenViews where !valid.contains(id) {
            overlay.view.removeFromSuperview()
            self.tokenViews.removeValue(forKey: id)
        }
    }



    private func validateEmojies() {

        let textStorage = self.customTextStorage
        var rects: [(CGRect, TextInputTextCustomEmojiAttribute)] = []

        var pending: (emoji: TextInputTextCustomEmojiAttribute, range: NSRange, hidden: Bool)?
        func appendPendingEmoji() {
            guard let (emoji, range, hidden) = pending, !hidden else { return }
            let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0, self.customLayoutManager.isValidGlyphIndex(glyphRange.location), self.customLayoutManager.isValidGlyphIndex(NSMaxRange(glyphRange) - 1) else {
                return
            }

            var boundingRect = self.customLayoutManager.boundingRect(forGlyphRange: glyphRange, in: self.customTextContainer)
            boundingRect.origin.x += self.textView.textContainerOrigin.x
            boundingRect.origin.y += self.textView.textContainerOrigin.y
            rects.append((boundingRect, emoji))
        }

        textStorage.enumerateAttribute(TextInputAttributes.customEmoji, in: NSRange(location: 0, length: textStorage.length), options: .longestEffectiveRangeNotRequired) { value, range, _ in
            guard let emoji = value as? TextInputTextCustomEmojiAttribute else { return }
            let hidden = textStorage.attribute(TextInputAttributes.spoiler, at: range.location, effectiveRange: nil) as? NSNumber == 1
            if let previous = pending, previous.emoji === emoji, NSMaxRange(previous.range) == range.location {
                pending = (emoji, NSUnionRange(previous.range, range), previous.hidden || hidden)
            } else {
                appendPendingEmoji()
                pending = (emoji, range, hidden)
            }
        }
        appendPendingEmoji()
        emojiContent.update(emojiRects: rects, theme: theme)
    }

    public func editorAcceptsFirstMouse(_ event: NSEvent) -> Bool {
        return spoilerPresentation?.contains(editorMount.view.convert(event.locationInWindow, from: nil)) == true
    }

    public func handleEditorPress(_ event: NSEvent, native: () -> Void) {
        let spoiler = spoilerPresentation
        let point = editorMount.view.convert(event.locationInWindow, from: nil)
        native()
        if spoiler?.contains(point) == true {
            delegate?.inputViewRevealSpoilers()
        }
    }

    private func validateSpoilers() {
        let textStorage = self.customTextStorage
        let origin = self.textView.textContainerOrigin
        let canReuse = textStorage.delegate === loomEditor.editor && customLayoutManager.delegate === self && textStorage.editedMask.isEmpty
        if canReuse, spoilerLayoutOrigin == origin {
            spoilerPresentation?.resize(self.textView.bounds, color: theme.textColor.cgColor)
            return
        }
        spoilerLayoutOrigin = nil
        var spans: [[CGRect]] = []
        textStorage.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let value = value as? NSNumber, value.intValue == 1 else { return }
            let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0, self.customLayoutManager.isValidGlyphIndex(glyphRange.location),
                  self.customLayoutManager.isValidGlyphIndex(NSMaxRange(glyphRange) - 1) else { return }

            var rects: [CGRect] = []
            self.customLayoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, lineGlyphs, _ in
                let part = NSIntersectionRange(glyphRange, lineGlyphs)
                guard part.length > 0 else { return }
                self.customLayoutManager.enumerateEnclosingRects(forGlyphRange: part, withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: self.customTextContainer) { rect, _ in
                    rects.append(rect)
                }
            }
            if !rects.isEmpty { spans.append(rects) }
        }

        if spans.isEmpty {
            spoilerPresentation?.view.removeFromSuperview()
            spoilerPresentation = nil
        } else if let presentation = spoilerPresentation ?? EditableSpoilerPresentation() {
            if spoilerPresentation == nil {
                spoilerPresentation = presentation
                self.editorMount.view.addSubview(presentation.view)
            }
            presentation.update(spans: spans, origin: origin, frame: self.textView.bounds, color: theme.textColor.cgColor)
        }
        if canReuse, customLayoutManager.firstUnlaidCharacterIndex() == textStorage.length {
            spoilerLayoutOrigin = origin
        }
    }

    private func validateBlockQuotes() {
        let textStorage = customTextStorage
        var quotes: [Value] = []
        var actions: [(TextInputTextQuoteAttribute, NSRange)] = []
        textStorage.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let quote = value as? TextInputTextQuoteAttribute else { return }
            let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            guard glyphRange.length > 0, self.customLayoutManager.isValidGlyphIndex(glyphRange.location),
                  self.customLayoutManager.isValidGlyphIndex(glyphRange.upperBound - 1) else { return }

            var bounds = CGRect()
            var index = glyphRange.lowerBound
            while index < glyphRange.upperBound {
                var effectiveRange = NSRange(location: NSNotFound, length: 0)
                let rect = self.customLayoutManager.lineFragmentUsedRect(forGlyphAt: index, effectiveRange: &effectiveRange)
                bounds = bounds.isEmpty ? rect : bounds.union(rect)
                guard effectiveRange.location != NSNotFound else { break }
                index = max(index + 1, effectiveRange.upperBound)
            }

            bounds.origin.y += self.textView.textContainerOrigin.y
            let firstGlyphRange = self.customLayoutManager.glyphRange(forCharacterRange: NSMakeRange(range.location, 1), actualCharacterRange: nil)
            let lineHeight = self.customLayoutManager.boundingRect(forGlyphRange: firstGlyphRange, in: self.customTextContainer).height
            quotes.append(.record([
                "id": .int(actions.count), "pasted": .bool(quote.pasted), "collapsed": .bool(quote.collapsed),
                "lineHeight": .double(Double(lineHeight)),
                "rect": .record(["x": .double(Double(bounds.minX)), "y": .double(Double(bounds.minY)),
                                 "w": .double(Double(bounds.width)), "h": .double(Double(bounds.height))])
            ]))
            actions.append((quote, range))
        }

        blockQuoteActions = actions
        if quotes.isEmpty {
            quoteDecoration?.remove()
            quoteDecoration = nil
        } else if quoteDecoration == nil, let parent = self.editorMount.view.superview, let decoration = EditableQuoteDecoration() {
            parent.addSubview(decoration.view, positioned: .below, relativeTo: editorMount.view)
            decoration.toggle = { [weak self] id in
                guard let self, self.blockQuoteActions.indices.contains(id) else { return }
                let action = self.blockQuoteActions[id]
                if action.0.pasted, self.collapsePasted(action.1) { return }
                self.delegate?.inputApplyTransform(.toggleQuote(action.0, action.1))
            }
            quoteDecoration = decoration
        }
        let surfaceFrame = CGRect(x: 0, y: textView.frame.minY, width: self.textView.bounds.width, height: self.textView.bounds.height)
        quoteDecoration?.update(quotes, frame: surfaceFrame, editor: editorMount.view, theme: theme.quote)
    }

    private static let editableMenuDocument = EditableLoom.document("input.editable.menu")

    public func configureEditorMenu(_ menu: NSMenu) -> NSMenu? {
        guard let document = Self.editableMenuDocument else { return nil }
        let nativeItems = menu.items
        let items: [Value] = nativeItems.map { item in
            .record([
                "action": item.action.map { .string(NSStringFromSelector($0)) } ?? .null,
                "title": .string(item.title),
                "children": .list((item.submenu?.items ?? []).map { child in
                    child.action.map { .string(NSStringFromSelector($0)) } ?? .null
                })
            ])
        }
        let translateTitle = _NSLocalizedString("TextView.Transform.Translate")
        let selection = self.textView.selectedRange().length
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.handle("configure", [
            .list(items), .int(selection), .bool(selection > 0 && delegate?.inputTextCanTransform() == true),
            .bool(delegate?.inputTextSimpleTransform() == true), .bool(selection > 0 && delegate?.inputTextCanTranslate() == true),
            .string(translateTitle), .list([
                .bool(isAutomaticBulletListEnabled), .bool(isAutomaticNumberedListEnabled),
                .bool(isAutomaticDashConversionEnabled), .bool(isAutomaticDateDetectionEnabled)
            ])
        ])
        guard case let .record(plan)? = runtime.value(of: "plan") else { return nil }
        let formats = plan["formats"]?.asList ?? []
        if !formats.isEmpty {
            for case let .record(placement) in plan["nativeFormats"]?.asList ?? [] {
                guard let index = placement["index"]?.asInt, nativeItems.indices.contains(index),
                      let count = placement["count"]?.asInt, count > 0, let submenu = nativeItems[index].submenu else { continue }
                for _ in 0..<count {
                    let inserted = formats.compactMap(makeEditableMenuItem)
                    for (offset, item) in inserted.enumerated() {
                        submenu.insertItem(item, at: offset)
                    }
                    submenu.insertItem(.separator(), at: inserted.count)
                }
            }
            if plan["separateFormats"]?.isTruthy == true {
                menu.addItem(.separator())
                let item = NSMenuItem(title: _NSLocalizedString("Text.View.Transformations"), action: nil, keyEquivalent: "")
                let submenu = NSMenu()
                formats.compactMap(makeEditableMenuItem).forEach(submenu.addItem)
                item.submenu = submenu
                menu.addItem(item)
            }
        }
        for index in (plan["remove"]?.asList ?? []).compactMap(\.asInt) where nativeItems.indices.contains(index) {
            menu.removeItem(nativeItems[index])
        }
        if plan["translate"]?.isTruthy == true {
            var nativeImage: NSImage?
            if let index = plan["replaceTranslate"]?.asInt, nativeItems.indices.contains(index) {
                let item = nativeItems[index]
                nativeImage = item.image
                menu.removeItem(item)
            }
            let item = NSMenuItem(title: translateTitle, action: #selector(translateSelected(_:)), keyEquivalent: "")
            item.target = self
            item.image = delegate?.inputTextTranslateLockIcon() ?? nativeImage
            menu.addItem(.separator())
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let settings = NSMenuItem(title: _NSLocalizedString("InputView.Settings"), action: nil, keyEquivalent: "")
        if #available(macOS 26.0, *) {
            settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        }
        let submenu = NSMenu()
        (plan["settings"]?.asList ?? []).compactMap(makeEditableMenuItem).forEach(submenu.addItem)
        settings.submenu = submenu
        menu.addItem(settings)
        return menu
    }

    private func makeEditableMenuItem(_ value: Value) -> NSMenuItem? {
        guard case let .record(fields) = value else { return nil }
        if fields["separator"]?.isTruthy == true { return .separator() }
        guard let title = fields["title"]?.asString, let action = fields["action"]?.asString else { return nil }
        let item = NSMenuItem(title: _NSLocalizedString(title), action: NSSelectorFromString(action), keyEquivalent: "")
        item.target = self
        if let shortcut = fields["shortcut"]?.asString { item.apply(shortcutFor: shortcut) }
        if let checked = fields["checked"] { item.state = checked.isTruthy ? .on : .off }
        return item
    }

    @objc private func makeBold(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.bold))
    }
    @objc private func makeItalic(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.italic))
    }
    @objc private func makeCode(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.code))
    }
    @objc private func makeUrl(_ _: Any) {
        self.delegate?.inputApplyTransform(.url)
    }
    @objc private func makeStrikethrough(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.strikethrough))
    }
    @objc private func makeUnderline(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.underline))
    }
    @objc private func makeSpoiler(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.spoiler))
    }
    @objc private func makeQuote(_ _: Any) {
        self.delegate?.inputApplyTransform(.attribute(.quote))
    }
    @objc private func makeDate(_ _: Any) {
        self.delegate?.inputApplyTransform(.date)
    }
    @objc private func removeAll(_ _: Any) {
        self.delegate?.inputApplyTransform(.clear)
    }
    @objc private func translateSelected(_ _: Any) {
        self.delegate?.inputTextTranslateSelected()
    }

    @objc private func toggleAutomaticBulletList(_ _: Any) {
        isAutomaticBulletListEnabled = !isAutomaticBulletListEnabled
    }
    @objc private func toggleAutomaticNumberedList(_ _: Any) {
        isAutomaticNumberedListEnabled = !isAutomaticNumberedListEnabled
    }
    @objc private func toggleAutomaticDashConversion(_ _: Any) {
        isAutomaticDashConversionEnabled = !isAutomaticDashConversionEnabled
    }
    @objc private func toggleAutomaticDateDetection(_ _: Any) {
        isAutomaticDateDetectionEnabled = !isAutomaticDateDetectionEnabled
    }

    @objc public func addUndoItem(_ item: InputViewUndoItem) {
        self.textView.registerUndo { undoManager in
            undoManager.registerUndo(withTarget: self, selector: #selector(removeUndoItem(_:)), object: item)
            if !undoManager.isUndoing {
                undoManager.setActionName(NSLocalizedString("actions.add-item", comment: "Add Item"))
            }
        }
        self.replaceContent(item.be, selectedRange: item.beRange)
        updateAfterUndo()
        self.updateTextContainerInset()
    }

    @objc func removeUndoItem(_ item: InputViewUndoItem) {
        self.textView.registerUndo { undoManager in
            undoManager.registerUndo(withTarget: self, selector: #selector(addUndoItem(_:)), object: item)
            if !undoManager.isUndoing {
                undoManager.setActionName(NSLocalizedString("actions.remove-item", comment: "Remove Item"))
            }
        }
        self.replaceContent(item.was, selectedRange: item.wasRange)
        updateAfterUndo()
        self.updateTextContainerInset()
    }

    private func replaceContent(_ content: NSAttributedString, selectedRange: NSRange) {
        let wasReplacingContent = self.isReplacingContent
        self.isReplacingContent = true
        defer { self.isReplacingContent = wasReplacingContent }
        self.textView.textStorage?.setAttributedString(content)
        self.textView.setSelectedRange(selectedRange)
    }

    private static let editableCommands = EditableLoom.runtime("input.editable.commands")

    public func handleEditorKey(_ event: NSEvent, insertNewline: () -> Void) -> Bool {
        guard let delegate else { return false }
        guard delegate.inputViewIsEnabled(event) else { return true }
        let enter = isEnterEvent(event)
        let escape = event.keyCode == 53
        guard enter || escape, let runtime = Self.editableCommands else { return false }
        runtime.handle("routeKey", [.bool(enter), .bool(escape), .bool(enter && self.textView.hasMarkedText()), .bool(event.modifierFlags.contains(.command))])
        switch runtime.value(of: "route")?.asString {
        case "enter":
            guard !delegate.inputViewProcessEnter(event), !handleBulletListContinuation() else { return true }
            let quote = quoteToContinueOnNewLine()
            quoteContinuation = nil
            insertNewline()
            quoteContinuation = quote.map { (location: self.textView.selectedRange().location, quote: $0) }
            return true
        case "escape":
            return delegate.inputViewMaybeClosed()
        case "ignore":
            return true
        default:
            return false
        }
    }

    public func moveEditorCaret(native move: () -> Void) {
        let before = self.textView.selectedRange()
        move()
        let after = self.textView.selectedRange()
        guard before.length == 0, after.length == 0, let runtime = Self.editableCommands else { return }

        let text = self.textView.string as NSString
        guard before.location >= 0, before.location <= text.length else { return }
        let paragraph = text.paragraphRange(for: before)
        guard runtime.handle("normalizeCaret", [.int(before.location), .int(after.location), .int(paragraph.location), .int(NSMaxRange(paragraph))]),
              let target = runtime.value(of: "caret")?.asInt, target >= 0, target <= text.length else { return }
        self.textView.setSelectedRange(NSRange(location: target, length: 0))
    }

    private func quoteToContinueOnNewLine() -> TextInputTextQuoteAttribute? {
        guard let textStorage = textView.textStorage else { return nil }
        return EditableQuoteContinuationPresentation.continuingQuote(in: textStorage, selection: self.textView.selectedRange())
    }

    public var allowsInputContextChanges: Bool { !isReplacingContent }

    public func insertFromInputContext(_ string: Any, native: () -> Void) {
        if let quoteContinuation = self.quoteContinuation {
            self.quoteContinuation = nil
            if EditableQuoteContinuationPresentation.appliesPendingQuote(at: quoteContinuation.location, selection: self.textView.selectedRange()) {
                var typingAttributes = self.textView.typingAttributes
                typingAttributes[TextInputAttributes.quote] = quoteContinuation.quote
                self.textView.typingAttributes = typingAttributes
            }
        }
        let previous = insertedText
        self.insertedText = (string as? NSAttributedString)?.string ?? string as? String
        native()
        self.insertedText = previous
        if needsOverlayLayout && !defersOverlayLayout && previous == nil {
            self.customLayoutManager.ensureLayout(for: self.customTextContainer)
            self.updateTextElements()
        }
    }

    private func handleBulletListContinuation() -> Bool {
        let selection = self.textView.selectedRange()
        guard selection.length == 0 else { return false }
        let currentText = self.textView.attributedString()

        if let (newText, newCursor) = continueBulletListIfNeeded(text: currentText, insertionPoint: selection.location, bulletEnabled: isAutomaticBulletListEnabled, numberedEnabled: isAutomaticNumberedListEnabled) {
            self.addUndoItem(InputViewUndoItem(was: NSAttributedString(attributedString: currentText), be: newText, wasRange: selection, beRange: NSMakeRange(newCursor, 0)))
            self.delegate?.chatInputTextViewDidUpdateText()
            return true
        }
        return false
    }

    private static let typingTransform = EditableLoom.runtime("input.editable.transform")

    fileprivate func applyTypingTransform() {
        guard let insertedText, insertedText == " " || insertedText == "-",
              let textStorage = textView.textStorage else { return }
        let bullets = isAutomaticBulletListEnabled
        let dashes = isAutomaticDashConversionEnabled
        guard bullets || dashes else { return }
        let selection = self.textView.selectedRange()
        let text = textStorage.string as NSString
        guard selection.location >= 2, selection.location <= text.length,
              let runtime = Self.typingTransform else { return }

        let range = NSRange(location: selection.location - 2, length: 2)
        let units: Value = [.int(Int(text.character(at: range.location))), .int(Int(text.character(at: range.location + 1)))]
        guard runtime.handle("classify", [.string(insertedText), units, .bool(bullets), .bool(dashes)]),
              case let .record(candidate)? = runtime.value(of: "candidate") else { return }

        let needsLineStart = candidate["needsLineStart"]?.isTruthy == true
        let startsLine = needsLineStart && text.lineRange(for: NSRange(location: selection.location - 1, length: 0)).location == range.location
        let insideCode = (!needsLineStart || startsLine) && isInsideCode(textStorage, range: range)
        guard runtime.handle("validate", [.bool(startsLine), .bool(insideCode)]),
              case let .record(plan)? = runtime.value(of: "replacement"),
              let replacement = plan["text"]?.asString else { return }

        let attributes = textStorage.attributes(at: range.location, effectiveRange: nil)
        let before = plan["ownUndo"]?.isTruthy == true ? NSAttributedString(attributedString: textStorage) : nil
        textStorage.beginEditing()
        textStorage.replaceCharacters(in: range, with: NSAttributedString(string: replacement, attributes: attributes))
        textStorage.endEditing()
        if let before {
            let item = InputViewUndoItem(was: before, be: NSAttributedString(attributedString: textStorage), wasRange: selection, beRange: self.textView.selectedRange())
            self.textView.registerUndo { $0.registerUndo(withTarget: self, selector: #selector(removeUndoItem(_:)), object: item) }
        }
    }

    fileprivate func highlightRect(forRange aRange: NSRange, whole: Bool) -> NSRect {
        let length = self.textView.string.length
        guard length > 0, aRange.location <= length, NSMaxRange(aRange) <= length else {
            return .zero
        }

        let glyphs = self.customLayoutManager.glyphRange(forCharacterRange: aRange, actualCharacterRange: nil)
        var rect = self.customLayoutManager.boundingRect(forGlyphRange: glyphs, in: self.customTextContainer)
        if whole {
            rect.origin.x = 0
            rect.size.width = self.textView.bounds.size.width
        }
        let origin = self.textView.textContainerOrigin
        return NSOffsetRect(rect, origin.x, origin.y)
    }

    private static let clipboardRouting = EditableClipboardRouting()

    private func routeClipboard(_ pasteboard: PlatformPasteboard, pasteCommand: Bool) -> Bool? {
        guard let routing = Self.clipboardRouting else { return false }
        let hasRichType = pasteboard.availableType(from: [.rtf, .rtfd, .html]) != nil
        let offerImport: (() -> Bool)? = delegate.map { delegate in
            { delegate.inputViewProcessPastepoard(pasteboard) }
        }
        return routing.handle(pasteCommand: pasteCommand, hasRichType: hasRichType, offerImport: offerImport, checkImage: {
            pasteboard.canReadImage
        }, insertPlain: {
            if let text = pasteboard.string(forType: .string) {
                self.textView.insertText(String(decoding: text.utf16.prefix(400_000), as: UTF16.self), replacementRange: self.textView.selectedRange())
            }
        })
    }

    public func readEditorSelection(from pasteboard: PlatformPasteboard) -> Bool? {
        routeClipboard(pasteboard, pasteCommand: false)
    }

    func pasteSelection(native: () -> Void) {
        if routeClipboard(Platform.current.pasteboard, pasteCommand: true) == nil { native() }
    }

    func copySelection(native: () -> Void) {
        let tokens = self.tokens
        let ranges = tokens?.ranges(in: self.textView.string) ?? []
        InputTextTokenRanges.copy(self.textView.selectedRange(), tokens: ranges, hasDelegate: self.delegate != nil, offerAttributed: {
            guard let delegate = self.delegate else { return false }
            return delegate.inputViewCopyAttributedString(self.textView.attributedString().attributedSubstring(from: self.textView.selectedRange()))
        }, offerExpanded: {
            let selection = self.textView.attributedString().attributedSubstring(from: self.textView.selectedRange())
            let copied = tokens?.expandedText(selection) ?? selection
            let accepted = self.delegate?.inputViewCopyAttributedString(copied) == true
            return (copied, accepted)
        }, publishPlain: { text in
            Platform.current.pasteboard.copy(text)
        }, native: native)
    }

    func cutSelection(sender: Any?, native: () -> Void) {
        let ranges = self.tokens?.ranges(in: self.textView.string) ?? []
        InputTextTokenRanges.cut(self.textView.selectedRange(), tokens: ranges, copy: {
            self.textView.copy(sender)
        }, delete: {
            self.textView.delete(sender)
        }, native: native)
    }

    public func editorWillChangeResponder() {
        DispatchQueue.main.async { [weak self] in
            self?.delegate?.inputViewResponderDidUpdate()
        }
    }

    var isAutomaticBulletListEnabled: Bool {
        get {
            let key = "AutomaticBulletListEnabled\(settingsKey)"
            if UserDefaults.standard.object(forKey: key) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticBulletListEnabled\(settingsKey)")
        }
    }

    var isAutomaticNumberedListEnabled: Bool {
        get {
            let key = "AutomaticNumberedListEnabled\(settingsKey)"
            if UserDefaults.standard.object(forKey: key) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticNumberedListEnabled\(settingsKey)")
        }
    }

    var isAutomaticDashConversionEnabled: Bool {
        get {
            let key = "AutomaticDashConversionEnabled\(settingsKey)"
            if UserDefaults.standard.object(forKey: key) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticDashConversionEnabled\(settingsKey)")
        }
    }

    var isAutomaticDateDetectionEnabled: Bool {
        get {
            let key = "AutomaticDateDetectionEnabled1\(settingsKey)"
            if UserDefaults.standard.object(forKey: key) == nil {
                return false
            }
            return UserDefaults.standard.bool(forKey: key)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticDateDetectionEnabled1\(settingsKey)")
        }
    }
}

private struct ComposerFonts {
    let size: CGFloat
    let family = LoomFontFamily.current
    lazy var normal = family.normal(size)
    lazy var bold = family.bold(size)
    lazy var italic = family.font(size, weight: .regular, italic: true)
    lazy var boldItalic = family.font(size, weight: .medium, italic: true)
    lazy var code = LoomFont.code(size)
    lazy var boldCode = LoomFont.semiboldMonospace(size)
    lazy var italicCode = LoomFont.italicMonospace(size)
    lazy var boldItalicCode = LoomFont.semiboldItalicMonospace(size)

    mutating func font(_ attributes: ChatTextFontAttributes) -> LoomFont {
        switch attributes {
        case [.bold, .italic, .monospace]: return boldItalicCode
        case [.bold, .monospace]: return boldCode
        case [.italic, .monospace]: return italicCode
        case [.bold, .italic]: return boldItalic
        case [.bold]: return bold
        case [.italic]: return italic
        case [.monospace]: return code
        default: return normal
        }
    }
}

public func textAttributedStringForStateText(_ stateText: NSAttributedString, fontSize: CGFloat, textColor: PlatformColor, accentTextColor: PlatformColor, writingDirection: NSWritingDirection?, spoilersRevealed: Bool, availableEmojis _: Set<String>) -> NSAttributedString {
    var fonts = ComposerFonts(size: fontSize)
    let style = NSMutableParagraphStyle()
    if let writingDirection { style.baseWritingDirection = writingDirection }
    let result = NSMutableAttributedString(string: stateText.string, attributes: [.font: fonts.normal, .foregroundColor: textColor.nsColor, .paragraphStyle: style])
    let fullRange = NSRange(location: 0, length: result.length)
    lazy var underlineLinks = accentTextColor == textColor
    let singleLine = NSUnderlineStyle.single.rawValue as NSNumber
    lazy var accent = accentTextColor.nsColor
    lazy var background = textColor.withAlphaComponent(0.15).nsColor
    stateText.enumerateAttributes(in: fullRange, options: []) { attributes, range, _ in
        var run = ComposerRunStyle()
        run.copyAttributes(attributes, to: result, range: range, spoilersRevealed: spoilersRevealed)
        if run.emoji != nil || (run.spoiler != nil && !spoilersRevealed) {
            result.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        } else if run.link {
            result.addAttribute(.foregroundColor, value: accent, range: range)
        }
        if run.spoiler != nil && spoilersRevealed { result.addAttribute(.backgroundColor, value: background, range: range) }
        if run.underline || (run.link && underlineLinks) { result.addAttribute(.underlineStyle, value: singleLine, range: range) }
        if run.strikethrough { result.addAttribute(.strikethroughStyle, value: singleLine, range: range) }
        if !run.font.isEmpty { result.addAttribute(.font, value: fonts.font(run.font), range: range) }
    }
    return result
}

public func refreshTextInputAttributes(_ textView: any ComposerEditor, theme: InputViewTheme, spoilersRevealed: Bool, availableEmojis: Set<String>) {
    refreshTextInputAttributes(textView: textView, primaryTextColor: theme.textColor, accentTextColor: theme.accentColor, baseFontSize: theme.fontSize, spoilersRevealed: spoilersRevealed, availableEmojis: availableEmojis)
}

func refreshTextInputAttributes(textView: any ComposerEditor, primaryTextColor: PlatformColor, accentTextColor: PlatformColor, baseFontSize: CGFloat, spoilersRevealed: Bool, availableEmojis _: Set<String>) {
    var fonts = ComposerFonts(size: baseFontSize)
    let normalFont = fonts.normal
    guard let textStorage = textView.textStorage, textStorage.length > 0 else {
        textView.font = normalFont
        var typing = textView.typingAttributes
        for key in [TextInputAttributes.quote, TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace, TextInputAttributes.code] { typing.removeValue(forKey: key) }
        typing[.font] = normalFont; textView.typingAttributes = typing; return
    }

    let text = textStorage.string as NSString
    let fullRange = NSRange(location: 0, length: textStorage.length)

    var normalFontSubstitutions = [NSString: NSFont]()
    func matchesSubstitution(_ current: Any?, for expected: NSFont, in range: NSRange) -> Bool {
        guard let current = current as? NSFont, current.pointSize == expected.pointSize else { return false }
        let string = text.substring(with: range)
        let cacheable = expected == normalFont as NSFont && range.length <= 32
        if cacheable, let cached = normalFontSubstitutions[string as NSString] {
            return current == cached
        }
        let fragment = NSMutableAttributedString(string: string, attributes: [.font: expected])
        guard fragment.length == range.length, fragment.length > 0 else { return false }
        let full = NSRange(location: 0, length: fragment.length)
        fragment.fixFontAttribute(in: full)
        var effective = NSRange()
        guard let resolved = fragment.attribute(.font, at: 0, effectiveRange: &effective) as? NSFont, effective == full else { return false }
        if cacheable && normalFontSubstitutions.count < 32 {
            normalFontSubstitutions[string as NSString] = resolved
        }
        return current == resolved
    }

    let singleLine = NSUnderlineStyle.single.rawValue as NSNumber
    let underlineLinks = accentTextColor == primaryTextColor
    textStorage.beginEditing()
    refreshTextMentions(text: text, attributedText: textStorage, fullRange: fullRange)
    refreshBlockQuotes(text: text, attributedText: textStorage, fullRange: fullRange)

    let styleRange: NSRange
    if let input = ChatInputTextView.owner(of: textView) {
        let style = ComposerAttributeStyle(primary: primaryTextColor, accent: accentTextColor, fontSize: baseFontSize, family: ThemeFontFamily(rawValue: fonts.family.id) ?? .system, spoilersRevealed: spoilersRevealed)
        styleRange = input.rangeForStyleRefresh(style, storage: textStorage)
    } else {
        styleRange = fullRange
    }
    lazy var primary = primaryTextColor.nsColor
    lazy var accent = accentTextColor.nsColor
    lazy var spoilerBackground = primaryTextColor.withAlphaComponent(0.15).nsColor
    textStorage.enumerateAttributes(in: styleRange, options: .longestEffectiveRangeNotRequired) { attributes, range, _ in
        func update(_ key: NSAttributedString.Key, _ old: Any?, _ value: NSObject?) {
            if let value {
                if !value.isEqual(old) {
                    textStorage.addAttribute(key, value: value, range: range)
                }
            } else if old != nil {
                textStorage.removeAttribute(key, range: range)
            }
        }

        var run = ComposerRunStyle()
        var currentFont: Any?
        var foreground: Any?
        var background: Any?
        var currentUnderline: Any?
        var currentStrike: Any?
        for (key, value) in attributes {
            switch key {
            case .font: currentFont = value
            case .foregroundColor: foreground = value
            case .paragraphStyle: break
            case .backgroundColor: background = value
            case .underlineStyle: currentUnderline = value
            case .strikethroughStyle: currentStrike = value
            default: run.include(key, value: value)
            }
        }

        let hasEmoji = run.emoji is TextInputTextCustomEmojiAttribute
        let hidden = (run.spoiler != nil && !spoilersRevealed) || hasEmoji
        let expectedFont = fonts.font(run.font) as NSFont
        if !expectedFont.isEqual(currentFont), !matchesSubstitution(currentFont, for: expectedFont, in: range) {
            textStorage.addAttribute(.font, value: expectedFont, range: range)
        }
        update(.foregroundColor, foreground, hidden ? NSColor.clear : (run.link ? accent : primary))
        update(.backgroundColor, background, run.spoiler != nil && spoilersRevealed ? spoilerBackground : nil)
        update(.underlineStyle, currentUnderline, run.underline || (run.link && underlineLinks) ? singleLine : nil)
        update(.strikethroughStyle, currentStrike, run.strikethrough ? singleLine : nil)
        if let spoiler = run.spoiler {
            update(TextInputAttributes.spoiler, spoiler, (spoilersRevealed ? 0 : 1) as NSNumber)
        }
        if run.emoji != nil && !hasEmoji {
            textStorage.removeAttribute(TextInputAttributes.customEmoji, range: range)
        }
        if let excluded = run.excluded {
            update(chatInputAnalyticsExcludedAttribute, excluded, true as NSNumber)
        }
    }
    textStorage.endEditing()

    let selectedRange = textView.selectedRange()
    if selectedRange.length == 0 {
        var typingAttributes = textView.typingAttributes
        let at = selectedRange.location > 0 && selectedRange.location <= textStorage.length ? textStorage.attributes(at: selectedRange.location - 1, effectiveRange: nil) : [:]
        for key in [TextInputAttributes.quote, TextInputAttributes.bold, TextInputAttributes.italic, TextInputAttributes.monospace, TextInputAttributes.code] { typingAttributes[key] = at[key] }
        let active: ChatTextFontAttributes = [at[TextInputAttributes.bold] != nil ? .bold : [], at[TextInputAttributes.italic] != nil ? .italic : [], at[TextInputAttributes.code] != nil || at[TextInputAttributes.monospace] != nil ? .monospace : []]
        typingAttributes[.font] = fonts.font(active)
        textView.typingAttributes = typingAttributes
    }
}
