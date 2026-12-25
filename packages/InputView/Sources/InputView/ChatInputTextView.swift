import Colors; import FoundationUtils; import PlatformServices
import LoomCore
import LoomUI
import ColorPalette
import Localization

public extension ChatInputTextView {
    static func rawTextHeight(for text: String, width: CGFloat) -> CGFloat {
        let layout = Self.editors.makeLayout(size: CGSize(width: width, height: 1000000.0), rules: rawTextRules)
        layout.text.setAttributedString(NSAttributedString(string: text, attributes: [.font: LoomFont.normal(.text)]))
        layout.complete()
        return ceil(layout.usedRect.height + (text.isEmpty ? 2 : 0))
    }

    fileprivate static let editors: PlatformTextEditors = {
        guard let editors = Platform.textEditors else { preconditionFailure("Missing platform text editor") }
        return editors
    }()
    private static let rawTextRules = EditableQuoteRules()
}

public struct InputViewUndoItem {
    let was: NSAttributedString
    let be: NSAttributedString
    let wasRange: NSRange
    let beRange: NSRange

    public init(was: NSAttributedString, be: NSAttributedString, wasRange: NSRange, beRange: NSRange) {
        (self.was, self.be, self.wasRange, self.beRange) = (was, be, wasRange, beRange)
    }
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
    
    func inputViewIsEnabled(_ event: PlatformInputEvent) -> Bool
    func inputViewProcessEnter(_ theEvent: PlatformInputEvent) -> Bool
    func inputViewMaybeClosed() -> Bool
    
    var acceptsPastedImages: Bool { get }
    func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool
    func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool
    
    func inputViewRevealSpoilers()

    func inputViewResponderDidUpdate()

    func inputTextCanTranslate() -> Bool
    func inputTextTranslateLockIcon() -> LoomImage?
    func inputTextTranslateSelected()
    func inputTextShowMenu(_ items: [PlatformTextMenuItem], commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool
}

public final class ChatInputTextView: PlatformTextEditorHost {
    public let scrollView: ScrollView

    public var allowsUndoMutation: (() -> Bool)? {
        get { textView.allowsHistoryChanges }
        set { textView.allowsHistoryChanges = newValue }
    }
    private weak var pendingHistoryDelegate: ChatInputTextViewDelegate?
    private var editedSinceSelectionChange = false

    public func removeAllUndoActions() {
        textView.clearHistory()
    }
    
    public weak var delegate: ChatInputTextViewDelegate?

    private var selectionChangedForEditedText: Bool = false
    private var isPreservingSelection: Bool = false
    
    public let textView: PlatformTextEditor
    public let editorMount: LoomHostFramedControl
    private let editorView: LoomView
    public var editorResponder: LoomFocusTarget { editorView }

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



    private let rules = EditableQuoteRules()
    private var layout: PlatformTextLayout { textView.layout }
    private var customTextStorage: NSMutableAttributedString { textView.textStorage }
    private let measurement: PlatformTextLayout
    private struct LayoutMeasurement {
        let width: CGFloat
        let textHeight: CGFloat
        let lineCount: Int?
    }
    private var loomMeasurement: LayoutMeasurement?
    private var storageVersion: UInt64 = 0
    private var measurementStorageVersion: UInt64?

    private var quoteDecoration: EditableQuoteDecoration?
    private var blockQuoteActions: [(TextInputTextQuoteAttribute, NSRange)] = []
    private var spoilerPresentation: EditableSpoilerPresentation?
    private var tokenViews: [Int: EditableInputToken] = [:]


    public var defaultTextContainerInset: NSEdgeInsets = NSEdgeInsets() {
        didSet {
            if !NSEdgeInsetsEqual(defaultTextContainerInset, oldValue) {
                textView.textInset = CGSize(width: defaultTextContainerInset.left, height: 5)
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

    public var emojiLayerProvider: ((TextInputTextCustomEmojiAttribute, CGSize, InputViewTheme) -> (any InputEmojiLayerAttachment)?)? {
        get { emojiContent.emojiLayerProvider }
        set { emojiContent.emojiLayerProvider = newValue }
    }

    public var emojiAttachments: [any InputEmojiLayerAttachment] {
        emojiContent.emojiAttachments
    }

    private var containerView: LoomView { emojiContent.documentView }
    
    public var selectedRange: NSRange {
        get {
            return self.textView.selectedRange()
        } set(value) {
            if self.textView.selectedRange() != value {
                self.textView.setSelectedRange(value)
            }
        }
    }
    
    public func highlight(for range: NSRange, whole: Bool) -> CGRect {
        return self.highlightRect(forRange: range, whole: whole)
    }
    
    public var attributedText: NSAttributedString {
        get {
            return self.textView.attributedString()
        } set(value) {
            if self.textView.attributedString() != value {
                
                let selectedRange = self.textView.selectedRange()
                let preserveSelectedRange = selectedRange.location != self.customTextStorage.length
                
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
    
    public var inputView: PlatformTextEditor { textView }

    public init(frame: CGRect) {
        let size = CGSize(width: 340, height: 100000.0)
        self.measurement = Self.editors.makeLayout(size: size, rules: rules)
        self.textView = Self.editors.makeEditor(size: size, attributes: [.font: LoomFont.normal(.text)], rules: rules)
        self.editorView = textView.surface as! LoomView
        let mount = EditableEditorNativeMount(editorView)
        self.editorMount = mount
        self.emojiContent = EditableEmojiOverlay(editorMount: mount)
        self.scrollView = ScrollView(frame: frame)

        textView.host = self
        textView.textInset = CGSize(width: defaultTextContainerInset.left, height: 5)
        textView.backgroundColor = PlatformColor(0xff0000).withAlphaComponent(0.01)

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

    public func editorHistoryApplied() {
        guard let delegate = pendingHistoryDelegate else { return }
        pendingHistoryDelegate = nil
        delegate.chatInputTextViewDidUpdateText()
    }

    public func allowsEditorChange(in range: NSRange, replacement: String) -> Bool {
        guard willEditCharacters(in: range, replacement: replacement) else { return false }
        return delegate?.chatInputTextView(shouldChangeTextIn: range, replacementText: replacement) ?? true
    }

    public func filterEditorSelection(_ proposed: NSRange, from current: NSRange) -> NSRange {
        guard let tokens = self.tokens else { return proposed }
        return InputTextTokenRanges.selection(proposed, from: current, tokens: tokens.ranges(in: textView.string))
    }

    private func updateAfterUndo() {
        let width = scrollView.frame.width
        updateLayout(size: scrollView.frame.size, textHeight: textHeightForWidth(width), transition: .immediate)
        updatePlaceholder(animated: scrollView.window != nil)
        if textView.isApplyingHistory { pendingHistoryDelegate = delegate }
    }

    private static let owners = NSMapTable<AnyObject, ChatInputTextView>.weakToWeakObjects()

    public static func owner(of editor: AnyObject) -> ChatInputTextView? {
        guard let owner = owners.object(forKey: editor), owner.editorResponder === editor || owner.textView === editor else { return nil }
        return owner
    }

    public func editorTextChanged() {
        self.updatePlaceholder(animated: true)

        Platform.current.compositor.begin(animated: true)
        self.selectionChangedForEditedText = true
        self.editedSinceSelectionChange = true

        self.updateTextContainerInset {
            self.applyTypingTransform()
            self.delegate?.chatInputTextViewDidUpdateText()
        }
        Platform.current.compositor.commit()
    }
    
    private func endObjectsBeforeTyping(at location: Int) {
        let ended = [TextInputAttributes.customEmoji, TextInputAttributes.textMention, TextInputAttributes.textUrl, TextInputAttributes.formattedDate].filter { key in
            guard self.textView.typingAttributes[key] != nil else { return false }
            guard key != TextInputAttributes.customEmoji, 1 ... max(1, self.customTextStorage.length) ~= location, self.customTextStorage.length > 0 else { return true }
            return self.customTextStorage.attribute(key, at: location - 1, effectiveRange: nil) == nil
        }
        for key in ended { self.textView.typingAttributes[key] = nil }
    }

    public func editorSelectionChanged() {
        self.endObjectsBeforeTyping(at: self.textView.selectedRange().location)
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
    private var laidOutEmpty = true

    private var emptyTextShift: CGFloat {
        guard customTextStorage.length == 0 else { return 0 }
        let caret = textView.caretRect(at: 0)
        return rightToLeftInterface ? layout.size.width - caret.maxX : -caret.minX
    }

    private lazy var viewportPresentation = EditableViewportPresentation()

    static func place(_ view: LoomView, at frame: CGRect, transition: ContainedViewLayoutTransition) {
        if view.frame.size != frame.size {
            view.setFrameSize(frame.size)
        }
        guard view.frame.origin != frame.origin else { return }
        if !transition.isAnimated { view.layer?.removeAnimation(forKey: "position") }
        LoomViewSlot(view).move(to: frame, curve: transition.curve)
    }

    public func updateLayout(size: CGSize, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        let isEmpty = customTextStorage.length == 0, movingCaret = alignsCaretToText && (isEmpty || laidOutEmpty)
        laidOutEmpty = isEmpty
        let layout = viewportPresentation?.layout(for: size, textHeight: textHeight, anchor: textAnchorHeight,
                                                   allowsAnimation: animatesTextPlacement && !movingCaret, animatedTransition: transition.isAnimated,
                                                   textAttached: textView.surface.hostWindow != nil, emojiAttached: containerView.window != nil)
        let viewportFrame = CGRect(origin: .zero, size: size)
        let contentRect = layout?.document ?? viewportFrame
        var textRect = layout?.text ?? viewportFrame
        textRect.origin.x = emptyTextShift
        if alignsCaretToText, isEmpty {
            let caret = textView.caretRect(at: 0)
            textRect.origin.y = round(textRect.midY - caret.height / 2) - caret.minY
        }
        if containerView.frame != contentRect { containerView.frame = contentRect }
        ChatInputTextView.place(editorView, at: textRect, transition: layout?.animateText == true ? transition : .immediate)
        emojiContent.place(at: textRect, transition: layout?.animateEmoji == true ? transition : .immediate)

        if let placeholder = self.placeholder, placeholder.isVisible {
            placeholder.resize(size.width)
            if let frame = placeholderFrame(placeholder, size: size) { LoomViewSlot(placeholder.view).move(to: frame, curve: transition.curve) }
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
            textView.isRightToLeft = rightToLeftInterface
            if let placeholder, placeholder.isVisible, let frame = placeholderFrame(placeholder, size: scrollView.frame.size) {
                placeholder.view.setFrameOrigin(frame.origin)
            }
        }
    }

    private func updatePlaceholder(animated: Bool) {
        if placeholder == nil, placeholderString != nil {
            placeholder = EditablePlaceholderLabel()
        }
        guard let placeholder else { return }
        let view = placeholder.view
        let wasVisible = placeholder.isVisible
        placeholder.setContent(hasPlaceholder: placeholderString != nil, textLength: customTextStorage.length,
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


struct EditableQuoteGeometry {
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

private extension NSAttributedString {
    func quoteRelation(at index: Int, neighborOffset: Int) -> EditableQuoteGeometry.Relation {
        guard index >= 0, index < length,
              let quote = originalValue(attribute(TextInputAttributes.quote, at: index, effectiveRange: nil)) as? TextInputTextQuoteAttribute else { return .plain }
        let neighbor = index + neighborOffset
        if neighbor >= 0, neighbor < length,
           let other = originalValue(attribute(TextInputAttributes.quote, at: neighbor, effectiveRange: nil)) as? TextInputTextQuoteAttribute,
           quote === other {
            return .continuing
        }
        return .boundary
    }
}

final class EditableQuoteRules: PlatformTextLineRules {
    let geometry = EditableQuoteGeometry.cached

    func adjustLine(_ rect: inout CGRect, at index: Int, in text: NSAttributedString) {
        guard let geometry else { return }
        let fragment = geometry.fragments[text.quoteRelation(at: index, neighborOffset: -1).rawValue]
        for offset in fragment.xOffsets { rect.origin.x += offset }
        for offset in fragment.widthOffsets { rect.size.width += offset }
    }

    func spacing(at index: Int, before: Bool, in text: NSAttributedString) -> CGFloat {
        geometry?.fragments[text.quoteRelation(at: index, neighborOffset: before ? -1 : 1).rawValue].paragraphSpacing ?? 0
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
        self.endObjectsBeforeTyping(at: affectedCharRange.location)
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
        result.addAttribute(TextInputAttributes.quote, value: comparableValue(TextInputTextQuoteAttribute(collapsed: false, pasted: true)), range: NSMakeRange(lead ? 1 : 0, (body as NSString).length))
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

        func choose(in storage: NSAttributedString, sameThemeColor: Bool) -> Choice {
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
        let textStorage = customTextStorage
        if !self.capturedInitialTypingForegroundColor {
            self.initialTypingForegroundColor = self.textView.typingAttributes[.foregroundColor]
            self.capturedInitialTypingForegroundColor = true
        }
        let sameThemeColor = PlatformColor.attribute(self.initialTypingForegroundColor) == PlatformColor.attribute(self.theme.textColor.ink)
        let choice = typingColorPolicy?.choose(in: textStorage, sameThemeColor: sameThemeColor) ?? .theme
        let color: Any? = choice == .initial ? self.initialTypingForegroundColor : self.theme.textColor.ink
        let current = self.textView.typingAttributes[.foregroundColor]
        if PlatformColor.attribute(current) == PlatformColor.attribute(color) {
            return
        }
        var typingAttributes = self.textView.typingAttributes
        typingAttributes[.foregroundColor] = color
        self.textView.typingAttributes = typingAttributes
    }

    func rangeForStyleRefresh(_ style: ComposerAttributeStyle, storage: NSAttributedString) -> NSRange {
        let fullRange = NSMakeRange(0, storage.length)
        guard storage === customTextStorage, textView.isSettled, !self.textView.hasMarkedText() else {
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

    public func editorDidProcessEditing(_ range: NSRange) {
        storageVersion &+= 1
        checkedLength = min(checkedLength, range.location)
        loomMeasurement = nil
        spoilerLayoutOrigin = nil
        if insertedText != nil { needsOverlayLayout = true }
    }

    public func editorLayoutInvalidated() {
        spoilerLayoutOrigin = nil
        loomMeasurement = nil
    }

    public func editorLayoutCompleted() {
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
        self.layout.complete()
        self.defersOverlayLayout = wasDeferred
        self.textView.redraw()
        self.updateTextElements()
    }

    var insets: NSEdgeInsets {
        var result = defaultTextContainerInset
        guard let geometry = rules.geometry, customTextStorage.length > 0 else { return result }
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
        let canTrustVersion = textView.isSettled
        if canTrustVersion, measurementStorageVersion == storageVersion, measurement.size == measureSize {
            return
        }
        if !canTrustVersion, measurement.size == measureSize, measurement.text == textView.attributedString() { return }
        if !canTrustVersion || measurementStorageVersion != storageVersion {
            measurement.text.setAttributedString(self.textView.attributedString())
            measurementStorageVersion = canTrustVersion ? storageVersion : nil
        }
        measurement.size = measureSize
        measurement.invalidate()
        measurement.complete()
    }

    public func loomLayoutMeasurement(forWidth width: CGFloat, countLines: Bool) -> (height: CGFloat, lineCount: Int) {
        let canReuse = textView.isSettled
        let result: LayoutMeasurement
        if canReuse, let cached = loomMeasurement, cached.width == width, !countLines || cached.lineCount != nil {
            result = cached
        } else {
            var source = layout
            if canReuse, customTextStorage.length > 0, !self.textView.hasMarkedText(), layout.size == CGSize(width: width, height: 1000000) {
                if !layout.isComplete { layout.complete() }
                if !layout.isComplete || layout.endsWithEmptyLine { source = measurement }
            } else {
                source = measurement
            }
            if source === measurement { prepareMeasurement(for: width) }
            result = LayoutMeasurement(width: width, textHeight: source.usedRect.height + (customTextStorage.length == 0 ? 2 : 0),
                                       lineCount: countLines ? source.lineCount : nil)
        }
        if canReuse {
            loomMeasurement = result
        }
        let insets = self.insets
        let height = result.textHeight + insets.top + insets.bottom + self.textView.textContainerOrigin.y * 2
        return (height, result.lineCount ?? 0)
    }

    func updateTextLayout(size: CGSize) {
        let measureSize = CGSize(width: size.width, height: 1000000.0)

        if layout.size != measureSize {
            layout.size = measureSize
            layout.invalidate()
            self.layout.complete()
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
        if LoomFont.attribute(textView.defaultAttributes[.font]) != normalFont { textView.defaultAttributes[.font] = normalFont }
        if customTextStorage.length == 0, LoomFont.attribute(textView.typingAttributes[.font]) != normalFont { textView.typingAttributes[.font] = normalFont }
        textView.caretColor = theme.indicatorColor
        textView.backgroundColor = theme.backgroundColor.withAlphaComponent(0.01)
        textView.selectionColor = theme.selectingColor
        let shift = emptyTextShift
        if editorView.frame.minX != shift { editorView.setFrameOrigin(CGPoint(x: shift, y: editorView.frame.minY)) }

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
            self.layout.setInk(nil, in: NSRange(location: 0, length: textStorage.length))
            self.hasTokenTemporaryAttributes = false
        }
        var valid: [Int] = []
        if let tokens = self.tokens {
            let string = textStorage.string as NSString
            let selected = self.textView.selectedRange()
            for (index, range) in tokens.ranges(in: textStorage.string).enumerated() {
                guard layout.covers(range) else { continue }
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
                self.layout.setInk(.clear, in: range)
                self.hasTokenTemporaryAttributes = true

                var rect = layout.rect(of: range)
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
            guard let (emoji, range, hidden) = pending, !hidden, layout.covers(range) else { return }
            var boundingRect = layout.rect(of: range)
            boundingRect.origin.x += self.textView.textContainerOrigin.x
            boundingRect.origin.y += self.textView.textContainerOrigin.y
            rects.append((boundingRect, emoji))
        }

        textStorage.enumerateAttribute(TextInputAttributes.customEmoji, in: NSRange(location: 0, length: textStorage.length), options: .longestEffectiveRangeNotRequired) { value, range, _ in
            guard let emoji = originalValue(value) as? TextInputTextCustomEmojiAttribute else { return }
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

    public func editorAcceptsFirstMouse(_ event: PlatformInputEvent) -> Bool {
        return spoilerPresentation?.contains(editorMount.view.convert(event.locationInWindow, from: nil)) == true
    }

    public func handleEditorPress(_ event: PlatformInputEvent, native: () -> Void) {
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
        let canReuse = textView.isSettled
        if canReuse, spoilerLayoutOrigin == origin {
            spoilerPresentation?.resize(self.textView.surface.bounds, color: theme.textColor.cgColor)
            return
        }
        spoilerLayoutOrigin = nil
        var spans: [[CGRect]] = []
        textStorage.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let value = value as? NSNumber, value.intValue == 1 else { return }
            guard self.layout.covers(range) else { return }
            let rects = self.layout.highlights(of: range)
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
            presentation.update(spans: spans, origin: origin, frame: self.textView.surface.bounds, color: theme.textColor.cgColor)
        }
        if canReuse, layout.isComplete {
            spoilerLayoutOrigin = origin
        }
    }

    private func validateBlockQuotes() {
        let textStorage = customTextStorage
        var quotes: [Value] = []
        var actions: [(TextInputTextQuoteAttribute, NSRange)] = []
        textStorage.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: textStorage.length)) { value, range, _ in
            guard let quote = originalValue(value) as? TextInputTextQuoteAttribute else { return }
            guard self.layout.covers(range) else { return }
            var bounds = self.layout.lineBounds(of: range)
            bounds.origin.y += self.textView.textContainerOrigin.y
            let lineHeight = self.layout.rect(of: NSMakeRange(range.location, 1)).height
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
        let surfaceFrame = CGRect(x: 0, y: textView.surface.frame.minY, width: self.textView.surface.bounds.width, height: self.textView.surface.bounds.height)
        quoteDecoration?.update(quotes, frame: surfaceFrame, editor: editorView, theme: theme.quote)
    }

    private static let editableMenuDocument = EditableLoom.document("input.editable.menu")

    public func editorMenu(_ items: [PlatformTextMenuItem]) -> PlatformTextMenu? {
        guard let document = Self.editableMenuDocument else { return nil }
        let translateTitle = _NSLocalizedString("TextView.Transform.Translate")
        let selection = self.textView.selectedRange().length
        let runtime = LoomRuntime(document: document, trust: .app)
        runtime.handle("configure", [
            .list(items.map { item in
                .record(["action": item.action.map(Value.string) ?? .null, "title": .string(item.title),
                         "children": .list(item.children.map { $0.action.map(Value.string) ?? .null })])
            }), .int(selection), .bool(selection > 0 && delegate?.inputTextCanTransform() == true),
            .bool(delegate?.inputTextSimpleTransform() == true), .bool(selection > 0 && delegate?.inputTextCanTranslate() == true),
            .string(translateTitle), .list([
                .bool(isAutomaticBulletListEnabled), .bool(isAutomaticNumberedListEnabled),
                .bool(isAutomaticDashConversionEnabled), .bool(isAutomaticDateDetectionEnabled)
            ])
        ])
        guard case let .record(plan)? = runtime.value(of: "plan") else { return nil }
        let formats = (plan["formats"]?.asList ?? []).compactMap(menuItem)
        var menu = PlatformTextMenu(settings: PlatformTextMenuItem(title: _NSLocalizedString("InputView.Settings"), symbol: "gearshape",
                                                                   children: (plan["settings"]?.asList ?? []).compactMap(menuItem)))
        if !formats.isEmpty {
            for case let .record(placement) in plan["nativeFormats"]?.asList ?? [] {
                guard let index = placement["index"]?.asInt, let count = placement["count"]?.asInt, count > 0 else { continue }
                menu.insertions += Array(repeating: (index, formats + [.separator]), count: count)
            }
            if plan["separateFormats"]?.isTruthy == true {
                menu.formats = PlatformTextMenuItem(title: _NSLocalizedString("Text.View.Transformations"), children: formats)
            }
        }
        menu.removed = (plan["remove"]?.asList ?? []).compactMap(\.asInt)
        if plan["translate"]?.isTruthy == true {
            let lock = delegate?.inputTextTranslateLockIcon()
            menu.translate = (PlatformTextMenuItem(title: translateTitle, action: "translateSelected:", icon: lock), plan["replaceTranslate"]?.asInt)
        }
        return menu
    }

    private func menuItem(_ value: Value) -> PlatformTextMenuItem? {
        guard case let .record(fields) = value else { return nil }
        if fields["separator"]?.isTruthy == true { return .separator }
        guard let title = fields["title"]?.asString, let action = fields["action"]?.asString else { return nil }
        return PlatformTextMenuItem(title: _NSLocalizedString(title), action: action, command: fields["shortcut"]?.asString, isChecked: fields["checked"]?.isTruthy)
    }

    public func showEditorMenu(_ commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool {
        guard let delegate, let plan = editorMenu([]) else { return false }
        let additions = [plan.formats, plan.translate?.item, plan.settings].compactMap { $0 }
        return delegate.inputTextShowMenu(additions, commands: commands, event: event)
    }

    public func performEditorAction(_ action: String) {
        switch action {
        case "makeBold:": delegate?.inputApplyTransform(.attribute(.bold))
        case "makeItalic:": delegate?.inputApplyTransform(.attribute(.italic))
        case "makeCode:": delegate?.inputApplyTransform(.attribute(.code))
        case "makeUrl:": delegate?.inputApplyTransform(.url)
        case "makeStrikethrough:": delegate?.inputApplyTransform(.attribute(.strikethrough))
        case "makeUnderline:": delegate?.inputApplyTransform(.attribute(.underline))
        case "makeSpoiler:": delegate?.inputApplyTransform(.attribute(.spoiler))
        case "makeQuote:": delegate?.inputApplyTransform(.attribute(.quote))
        case "makeDate:": delegate?.inputApplyTransform(.date)
        case "removeAll:": delegate?.inputApplyTransform(.clear)
        case "translateSelected:": delegate?.inputTextTranslateSelected()
        case "toggleAutomaticBulletList:": isAutomaticBulletListEnabled.toggle()
        case "toggleAutomaticNumberedList:": isAutomaticNumberedListEnabled.toggle()
        case "toggleAutomaticDashConversion:": isAutomaticDashConversionEnabled.toggle()
        case "toggleAutomaticDateDetection:": isAutomaticDateDetectionEnabled.toggle()
        default: break
        }
    }

    public func addUndoItem(_ item: InputViewUndoItem) {
        textView.registerUndo(named: NSLocalizedString("actions.add-item", comment: "Add Item")) { [weak self] in self?.removeUndoItem(item) }
        apply(item.be, selectedRange: item.beRange)
    }

    func removeUndoItem(_ item: InputViewUndoItem) {
        textView.registerUndo(named: NSLocalizedString("actions.remove-item", comment: "Remove Item")) { [weak self] in self?.addUndoItem(item) }
        apply(item.was, selectedRange: item.wasRange)
    }

    private func apply(_ content: NSAttributedString, selectedRange: NSRange) {
        self.replaceContent(content, selectedRange: selectedRange)
        updateAfterUndo()
        self.updateTextContainerInset()
    }

    private func replaceContent(_ content: NSAttributedString, selectedRange: NSRange) {
        let wasReplacingContent = self.isReplacingContent
        self.isReplacingContent = true
        defer { self.isReplacingContent = wasReplacingContent }
        self.customTextStorage.setAttributedString(content)
        self.textView.setSelectedRange(selectedRange)
    }

    private static let editableCommands = EditableLoom.runtime("input.editable.commands")

    public func handleEditorKey(_ event: PlatformInputEvent, insertNewline: () -> Void) -> Bool {
        guard let delegate else { return false }
        guard delegate.inputViewIsEnabled(event) else { return true }
        let enter = event.keyPress == 0x24 || event.keyPress == 0x4C
        let escape = event.keyPress == 53
        guard enter || escape, let runtime = Self.editableCommands else { return false }
        runtime.handle("routeKey", [.bool(enter), .bool(escape), .bool(enter && self.textView.hasMarkedText()), .bool(event.modifiers.contains(.command))])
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
        EditableQuoteContinuationPresentation.continuingQuote(in: customTextStorage, selection: self.textView.selectedRange())
    }

    public var allowsInputContextChanges: Bool { !isReplacingContent }

    public func insertFromInputContext(_ string: String, native: () -> Void) {
        if let quoteContinuation = self.quoteContinuation {
            self.quoteContinuation = nil
            if EditableQuoteContinuationPresentation.appliesPendingQuote(at: quoteContinuation.location, selection: self.textView.selectedRange()) {
                var typingAttributes = self.textView.typingAttributes
                typingAttributes[TextInputAttributes.quote] = comparableValue(quoteContinuation.quote)
                self.textView.typingAttributes = typingAttributes
            }
        }
        let previous = insertedText
        self.insertedText = string
        native()
        self.insertedText = previous
        if needsOverlayLayout && !defersOverlayLayout && previous == nil {
            self.layout.complete()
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
        guard let insertedText, insertedText == " " || insertedText == "-" else { return }
        let textStorage = customTextStorage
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
            textView.registerUndo(named: nil) { [weak self] in self?.removeUndoItem(item) }
        }
    }

    fileprivate func highlightRect(forRange aRange: NSRange, whole: Bool) -> CGRect {
        let length = self.textView.string.length
        guard length > 0, aRange.location <= length, NSMaxRange(aRange) <= length else {
            return .zero
        }

        var rect = layout.rect(of: aRange)
        if whole {
            rect.origin.x = 0
            rect.size.width = self.textView.surface.bounds.size.width
        }
        let origin = self.textView.textContainerOrigin
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    private static let clipboardRouting = EditableClipboardRouting()

    private func routeClipboard(_ pasteboard: PlatformPasteboard, pasteCommand: Bool) -> Bool? {
        guard let routing = Self.clipboardRouting else { return false }
        let hasRichType = pasteboard.availableType(from: [.rtf, .rtfd, .html]) != nil
        let offerImport: (() -> Bool)? = delegate.map { delegate in
            { delegate.inputViewProcessPastepoard(pasteboard) }
        }
        return routing.handle(pasteCommand: pasteCommand, hasRichType: hasRichType, offerImport: offerImport, checkImage: {
            self.canPasteAttachment(from: pasteboard)
        }, insertPlain: {
            if let text = pasteboard.string(forType: .string) {
                self.textView.insertText(String(decoding: text.utf16.prefix(400_000), as: UTF16.self), replacementRange: self.textView.selectedRange())
            }
        })
    }

    public func readEditorSelection(from pasteboard: PlatformPasteboard) -> Bool? {
        routeClipboard(pasteboard, pasteCommand: false)
    }

    public func pasteSelection(native: () -> Void) {
        if routeClipboard(Platform.current.pasteboard, pasteCommand: true) == nil { native() }
    }

    public func copySelection(native: () -> Void) {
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

    public func cutSelection(native: () -> Void) {
        let ranges = self.tokens?.ranges(in: self.textView.string) ?? []
        InputTextTokenRanges.cut(self.textView.selectedRange(), tokens: ranges, copy: {
            self.textView.copySelection()
        }, delete: {
            self.textView.deleteSelection()
        }, native: native)
    }

    public var acceptsPastedImages: Bool { delegate?.acceptsPastedImages == true }
    public func editorDidBeginEditing() { delegate?.chatInputTextViewDidBeginEditing() }
    public func editorDidFinishEditing() { delegate?.chatInputTextViewDidFinishEditing() }
    public func adjustLine(_ rect: inout CGRect, at index: Int, in text: NSAttributedString) { rules.adjustLine(&rect, at: index, in: text) }
    public func spacing(at index: Int, before: Bool, in text: NSAttributedString) -> CGFloat { rules.spacing(at: index, before: before, in: text) }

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
