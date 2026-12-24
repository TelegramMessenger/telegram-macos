import Foundation
import AppKit
import LoomNative
import ColorPalette
import Localization

public extension InputTextView {
    static func rawTextHeight(for attributedString: NSAttributedString, width: CGFloat) -> CGFloat {
        let textStorage = NSTextStorage(attributedString: attributedString)
        let layoutManager = NSLayoutManager()
        layoutManager.delegate = nil // no delegate needed for raw height
        
        let textContainer = ChatInputTextContainer(size: CGSize(width: width, height: 1000000.0))
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false
        
        layoutManager.addTextContainer(textContainer)
        textStorage.addLayoutManager(layoutManager)

        // Force layout
        layoutManager.ensureLayout(for: textContainer)

        // Get text bounding height without any insets
        var textSize = layoutManager.usedRect(for: textContainer).size

        // Mimic InputTextView's "empty string" compensation
        if attributedString.string.isEmpty {
            textSize.height += 2
        }

        return ceil(textSize.height)
    }
}


extension InputTextView {
    static func uniqueGlyphRanges(forCharacterRange characterRange: NSRange, layoutManager: NSLayoutManager) -> [NSRange] {
        var result: [NSRange] = []
        for index in characterRange.location ..< NSMaxRange(characterRange) {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: NSMakeRange(index, 1), actualCharacterRange: nil)
            guard glyphRange.location != NSNotFound, glyphRange.length > 0 else {
                continue
            }
            if !result.contains(where: { NSEqualRanges($0, glyphRange) }) {
                result.append(glyphRange)
            }
        }
        return result
    }
}

private enum InputViewSubviewDestination {
    case below
    case above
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
    case attribute(NSAttributedString.Key)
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
        
    func chatInputTextView(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool
    
    func inputTextCanTransform() -> Bool
    func inputTextSimpleTransform() -> Bool
    func inputApplyTransform(_ reason: InputViewTransformReason)
    
    func inputViewIsEnabled(_ event: NSEvent) -> Bool
    func inputViewProcessEnter(_ theEvent: NSEvent) -> Bool
    func inputViewMaybeClosed() -> Bool
    
    func inputViewProcessPastepoard(_ pboard: NSPasteboard) -> Bool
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



private final class EmojiProviderView: View {
    
    struct Key: Hashable {
        var id: Int64
        var index: Int
    }
    
    fileprivate var emojiViewProvider: ((TextInputTextCustomEmojiAttribute, NSSize, InputViewTheme) -> NSView?)?
    
    
    private var emojiLayers: [Key: NSView] = [:]
    
    override init() {
        super.init(frame: CGRect())
        isEventLess = true
    }
    
    required convenience init(coder: NSCoder) {
        preconditionFailure()
    }
    
    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    func update(emojiRects: [(CGRect, TextInputTextCustomEmojiAttribute)], theme: InputViewTheme) {
        var nextIndexById: [Int64: Int] = [:]
        
        var validKeys = Set<Key>()
        for (rect, emoji) in emojiRects {
            let index: Int
            if let nextIndex = nextIndexById[emoji.fileId] {
                index = nextIndex
            } else {
                index = 0
            }
            nextIndexById[emoji.fileId] = index + 1
            
            let key = Key(id: emoji.fileId, index: index)
            
            let view: NSView
            if let current = self.emojiLayers[key] {
                view = current
            } else if let newView = self.emojiViewProvider?(emoji, rect.size, theme) {
                view = newView
                self.addSubview(newView)
                self.emojiLayers[key] = view
            } else {
                continue
            }
            
            let size = rect.size
            
            view.frame = CGRect(origin: CGPoint(x: floor(rect.midX - size.width / 2.0), y: floor(rect.midY - size.height / 2.0)), size: size)
            
            validKeys.insert(key)
        }
        
        var removeKeys: [Key] = []
        for (key, view) in self.emojiLayers {
            if !validKeys.contains(key) {
                removeKeys.append(key)
                view.removeFromSuperview()
            }
        }
        for key in removeKeys {
            self.emojiLayers.removeValue(forKey: key)
        }
    }
}


private final class InputContentUndoManager: UndoManager {
    var allowsMutation: (() -> Bool)?

    override init() {
        super.init()
        levelsOfUndo = 50
    }

    override var canUndo: Bool { allowsMutation?() != false && super.canUndo }
    override var canRedo: Bool { allowsMutation?() != false && super.canRedo }

    override func undo() {
        if allowsMutation?() != false { super.undo() }
    }

    override func redo() {
        if allowsMutation?() != false { super.redo() }
    }

    override func undoNestedGroup() {
        if allowsMutation?() != false { super.undoNestedGroup() }
    }
}

open class ChatInputTextView: ScrollView, NSTextViewDelegate {

    private let _undo = InputContentUndoManager()

    public var allowsUndoMutation: (() -> Bool)? {
        get { _undo.allowsMutation }
        set { _undo.allowsMutation = newValue }
    }
    private var selectionObserver: NSObjectProtocol?

    
    public func undoManager(for view: NSTextView) -> UndoManager? {
        return _undo
    }

    public func removeAllUndoActions() {
        _undo.removeAllActions()
    }
    
    public weak var delegate: ChatInputTextViewDelegate? {
        didSet {
            self.textView.customDelegate = self.delegate
        }
    }
    
    private var selectionChangedForEditedText: Bool = false
    private var isPreservingSelection: Bool = false
    
    public let textView: InputTextView
    
    private var placeholder: (NSView & ChatInputTextLabel)? = nil
    public var placeholderMaxLines: Int32 = 1 {
        didSet {
            if placeholderMaxLines != oldValue {
                self.updatePlaceholder(animated: false)
            }
        }
    }
    public var placeholderString: NSAttributedString? = nil {
        didSet {
            updatePlaceholder(animated: false)
        }
    }
    
    
    private var emojiContent: EmojiProviderView
    public var emojiViewProvider: ((TextInputTextCustomEmojiAttribute, NSSize, InputViewTheme) -> NSView?)? {
        get {
            return emojiContent.emojiViewProvider
        } set {
            emojiContent.emojiViewProvider = newValue
        }
    }
    
    public var emojis:[NSView] {
        return emojiContent.subviews
    }

    
    private let containerView = View()
    
    public var selectedRange: NSRange {
        get {
            return self.textView.selectedRange
        } set(value) {
            if self.textView.selectedRange != value {
                self.textView.selectedRange = value
            }
        }
    }
    
    public func highlight(for range: NSRange, whole: Bool) -> NSRect {
        return self.textView.highlightRect(forRange: range, whole: whole)
    }
    
    public var attributedText: NSAttributedString {
        get {
            return self.textView.attributedString()
        } set(value) {
            if self.textView.attributedString() != value {
                
                let selectedRange = self.textView.selectedRange;
                let preserveSelectedRange = selectedRange.location != self.textView.textStorage?.length
                
                self.textView.setAttributedString(value)
                
                if preserveSelectedRange {
                    self.isPreservingSelection = true
                    self.textView.selectedRange = selectedRange
                    self.isPreservingSelection = false
                }
                self.textView.updateTextContainerInset()
            }
        }
    }
    
    public func addUndoItem(_ item: InputViewUndoItem) {
        self.textView.addUndoItem(item)
        self.updatePlaceholder(animated: true)
    }
    
    public var textContainerInset: NSEdgeInsets {
        get {
            return self.textView.defaultTextContainerInset
        } set(value) {
            let targetValue = NSEdgeInsets(top: value.top, left: 0.0, bottom: value.bottom, right: 0.0)
            if self.textView.defaultTextContainerInset != value {
                self.textView.defaultTextContainerInset = targetValue
            }
        }
    }

    
    public var theme: InputViewTheme {
        get {
            return textView.theme
        } set {
            textView.theme = newValue
        }
    }
    
    public var inputView: NSTextView {
        return self.textView
    }

    public required override init(frame: CGRect) {
        self.emojiContent = .init()
        self.textView = InputTextView()
        super.init(frame: frame)
        
        containerView.frame = self.bounds
        textView.frame = self.bounds
        emojiContent.frame = self.bounds
        self.textView.delegate = self

        containerView.addSubview(textView)
        containerView.addSubview(emojiContent)
        self.documentView = containerView
        
        self.backgroundColor = .clear
        self.layer?.backgroundColor = NSColor.clear.cgColor

        
        selectionObserver = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: textView, queue: nil, using: { [weak self] notification in
            self?.textDidChangeSelection(notification)
        })
        
        self.textView.updateEmojies = { [weak self] rects, theme in
            self?.emojiContent.update(emojiRects: rects, theme: theme)
        }

        self.textView.shouldUpdateLayout = { [weak self] in
            guard let `self` = self else {
                return
            }
            self.updateLayout(size: self.frame.size, textHeight: self.textHeightForWidth(self.frame.width), transition: .immediate)
        }
    }
    
    deinit {
        if let selectionObserver {
            NotificationCenter.default.removeObserver(selectionObserver)
        }
        NotificationCenter.default.removeObserver(self)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    

    public func textHeightForWidth(_ width: CGFloat) -> CGFloat {
        return self.textView.textHeightForWidth(width)
    }

    public func numberOfLines(forWidth width: CGFloat) -> Int {
        return self.textView.numberOfLines(forWidth: width)
    }

    @objc public func textDidBeginEditing(_ notification: Notification) {
        self.delegate?.chatInputTextViewDidBeginEditing()
    }

    @objc public func textDidEndEditing(_ notification: Notification) {
        self.delegate?.chatInputTextViewDidFinishEditing()
    }
    

    @objc public func textDidChange(_ notification: Notification) {
        self.updatePlaceholder(animated: true)

        CATransaction.begin()
        self.selectionChangedForEditedText = true

        self.textView.convertBulletMarkersIfNeeded()
        self.textView.convertDoubleDashIfNeeded()

        self.delegate?.chatInputTextViewDidUpdateText()

        self.textView.updateTextContainerInset()
        CATransaction.commit()

    }
    
    @objc public func textDidChangeSelection(_ notification: Notification) {
        if self.isPreservingSelection {
            return
        }
        self.selectionChangedForEditedText = false
        self.textView.updateTokenSelection()
        
        DispatchQueue.main.async { [weak self] in
            guard let `self` = self else {
                return
            }
            self.delegate?.chatInputTextViewDidChangeSelection(dueToEditing: self.selectionChangedForEditedText)
        }
    }

    @objc public func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard let delegate = self.delegate else {
            return true
        }
        return delegate.chatInputTextView(shouldChangeTextIn: range, replacementText: text)
    }
    
    @objc public func textView(_ textView: NSTextView, willChangeSelectionFromCharacterRange oldSelectedCharRange: NSRange, toCharacterRange newSelectedCharRange: NSRange) -> NSRange {
        guard let tokens = self.textView.tokens, textView.markedRange().length == 0 else {
            return newSelectedCharRange
        }
        return InputTextTokenRanges.selection(newSelectedCharRange, from: oldSelectedCharRange, tokens: tokens.ranges(in: textView.string))
    }
    
    open override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }
    
    public var textAnchorHeight: CGFloat?
    public var animatesTextPlacement = false

    static func textFrame(in size: CGSize, textHeight: CGFloat, anchor: CGFloat?) -> NSRect {
        guard textHeight < size.height else {
            return CGRect(origin: .zero, size: NSMakeSize(size.width, max(textHeight, size.height)))
        }
        if let anchor, anchor < size.height {
            return NSMakeSize(size.width, max(anchor, textHeight)).bounds.focus(NSMakeSize(size.width, textHeight))
        }
        return size.bounds.focus(NSMakeSize(size.width, textHeight))
    }

    static func place(_ view: NSView, at frame: NSRect, transition: ContainedViewLayoutTransition) {
        if view.frame.size != frame.size {
            view.setFrameSize(frame.size)
        }
        switch transition {
        case let .animated(duration, curve) where view.window != nil:
            view._change(pos: frame.origin, animated: true, duration: duration, timingFunction: curve.timingFunction)
        default:
            if view.frame.origin != frame.origin {
                view.layer?.removeAnimation(forKey: "position")
                view.setFrameOrigin(frame.origin)
            }
        }
    }

    public func updateLayout(size: CGSize, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {

        let immediate = ContainedViewLayoutTransition.immediate
        let contentRect = CGRect(origin: .zero, size: NSMakeSize(size.width, max(textHeight, size.height)))
        immediate.updateFrame(view: self.containerView, frame: contentRect)
        
        let textRect = ChatInputTextView.textFrame(in: size, textHeight: textHeight, anchor: textAnchorHeight)
        let placement = animatesTextPlacement ? transition : .immediate
        ChatInputTextView.place(self.textView, at: textRect, transition: placement)
        ChatInputTextView.place(emojiContent, at: textRect, transition: placement)

        if let placeholder = self.placeholder {
            placeholder.resize(size.width)
            let frame: NSRect
            if placeholderMaxLines == 1 || placeholder.frame.height < size.height {
                frame = placeholder.centerFrameY(x: 0)
            } else {
                frame = CGRect(origin: NSMakePoint(0, 0), size: placeholder.frame.size)
            }
            transition.updateFrame(view: placeholder, frame: frame)
        }
        
        self.textView.updateLayout(size: size)
        
        self.verticalScrollElasticity = self.contentView.documentRect.height <= self.frame.height ? .none : .allowed
    }
    
    private func updatePlaceholder(animated: Bool) {
        if let placeholderString = placeholderString, self.attributedText.string.isEmpty {
            let current: NSView & ChatInputTextLabel
            let isNew: Bool
            if let view = self.placeholder {
                current = view
                isNew = false
            } else {
                current = ChatInputTextLabels.make()
                self.placeholder = current
                containerView.addSubview(current, positioned: .below, relativeTo: containerView.subviews.first)
                isNew = true
            }
            current.update(placeholderString, width: frame.width, lineLimit: Int(placeholderMaxLines))
            if placeholderMaxLines == 1 || current.frame.height < frame.height {
                current.centerY(x: 0)
            } else {
                current.setFrameOrigin(NSMakePoint(0, 0))
            }
            
            if animated, isNew {
                current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                current.layer?.animatePosition(from: current.frame.origin.offsetBy(dx: 20, dy: 0), to: current.frame.origin)
            }
        } else if let view = self.placeholder {
            performSubviewPosRemoval(view, pos: NSMakePoint(20, view.frame.minY), animated: animated)
            if animated {
                view.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false)
            }
            self.placeholder = nil
        }
    }
    
    public func scrollToCursor() {
        let lineRect = textView.highlightRect(forRange: NSRange(location: selectedRange.location + selectedRange.length, length: 0), whole: true)
        
        var maxY = self.contentView.documentRect.size.height
        maxY = min(max(lineRect.origin.y, 0), maxY - self.frame.size.height)
        
        let point = NSPoint(x: lineRect.origin.x, y: maxY)
        
        if !self.documentVisibleRect.contains(point) {
            self.contentView.scroll(to: point)
        }
    }
    
}


private final class ChatInputTextContainer: NSTextContainer {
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
        
        result.origin.x -= 5.0
        result.size.width -= 5.0
        
        if let textStorage = self.layoutManager?.textStorage {
            let string: NSString = textStorage.string as NSString
            let index = Int(characterIndex)
            if index >= 0 && index < string.length {
                let attributes = textStorage.attributes(at: index, effectiveRange: nil)
                let blockQuote = attributes[TextInputAttributes.quote] as? NSObject
                if let blockQuote = blockQuote {
                    result.origin.x += 9.0
                    result.size.width -= 9.0
                    result.size.width -= 7.0
                    
                    var isFirstLine = false
                    if index == 0 {
                        isFirstLine = true
                    } else {
                        let previousAttributes = textStorage.attributes(at: index - 1, effectiveRange: nil)
                        let previousBlockQuote = previousAttributes[TextInputAttributes.quote] as? NSObject
                        if let previousBlockQuote = previousBlockQuote {
                            if !blockQuote.isEqual(previousBlockQuote) {
                                isFirstLine = true
                            }
                        } else {
                            isFirstLine = true
                        }
                    }
                    
                    if (isFirstLine) {
                        
                        result.size.width -= 18.0
                    }
                }
            }
        }
        
        return result
    }
}

public final class InputTextView: BaseTextView, NSLayoutManagerDelegate, NSTextStorageDelegate {
    
    
    
    
    public weak var customDelegate: ChatInputTextViewDelegate?
    private var quoteContinuation: (location: Int, quote: TextInputTextQuoteAttribute)?
    private var insertedText: String?

    private enum MarkedReturn {
        case idle, interpreting, forwarded
    }
    private var markedReturn: MarkedReturn = .idle
    
    private var initialTypingForegroundColor: Any?
    private var capturedInitialTypingForegroundColor: Bool = false
    private var isReplacingContent: Bool = false
    
    public override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        let length = self.customTextStorage.length
        if affectedCharRange.location != NSNotFound, affectedCharRange.location > length || affectedCharRange.length > length - affectedCharRange.location {
            return false
        }
        if let replacementString, let tokens = self.tokens, self.markedRange().length == 0 {
            let adjusted = InputTextTokenRanges.edit(affectedCharRange, tokens: tokens.ranges(in: self.string))
            if adjusted != affectedCharRange {
                let replaced = (self.string as NSString).substring(with: adjusted)
                DispatchQueue.main.async { [weak self] in
                    guard let self, NSMaxRange(adjusted) <= self.customTextStorage.length, (self.string as NSString).substring(with: adjusted) == replaced else {
                        return
                    }
                    self.replaceTokenRange(adjusted, with: NSAttributedString(string: replacementString, attributes: self.typingAttributes))
                }
                return false
            }
        }
        self.updateTypingForegroundColor()
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    public var tokens: InputTextTokens? {
        didSet {
            self.updateTextElements()
        }
    }

    private func replaceTokenRange(_ range: NSRange, with string: NSAttributedString) {
        guard NSMaxRange(range) <= self.customTextStorage.length else {
            return
        }
        self.breakUndoCoalescing()
        if self.shouldChangeText(in: range, replacementString: string.string) {
            self.customTextStorage.replaceCharacters(in: range, with: string)
            self.setSelectedRange(NSMakeRange(range.location + string.length, 0))
            self.didChangeText()
        }
        self.breakUndoCoalescing()
    }

    private func expandToken(_ range: NSRange, token: String) {
        guard let tokens = self.tokens, NSMaxRange(range) <= self.customTextStorage.length, (self.string as NSString).substring(with: range) == token, let text = tokens.expanded(token) else {
            return
        }
        var attributes = self.customTextStorage.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: TextInputAttributes.quote)
        let string = self.string as NSString
        let lead = range.location > 0 && string.character(at: range.location - 1) != 10
        let trail = NSMaxRange(range) < string.length && string.character(at: NSMaxRange(range)) != 10
        let body = text.trimmingCharacters(in: .newlines)
        let result = NSMutableAttributedString(string: (lead ? "\n" : "") + body + (trail ? "\n" : ""), attributes: attributes)
        result.addAttribute(TextInputAttributes.quote, value: TextInputTextQuoteAttribute(collapsed: false, pasted: true), range: NSMakeRange(lead ? 1 : 0, (body as NSString).length))
        self.replaceTokenRange(range, with: result)
    }

    private func collapsePasted(_ range: NSRange) -> Bool {
        guard let tokens = self.tokens, NSMaxRange(range) <= self.customTextStorage.length, let token = tokens.collapse((self.string as NSString).substring(with: range)) else {
            return false
        }
        var attributes = self.customTextStorage.attributes(at: range.location, effectiveRange: nil)
        attributes.removeValue(forKey: TextInputAttributes.quote)
        self.replaceTokenRange(range, with: NSAttributedString(string: token, attributes: attributes))
        return true
    }

    func updateTokenSelection() {
        let selected = self.selectedRange()
        for view in self.tokenViews.values {
            view.tokenSelected = NSIntersectionRange(selected, view.range).length > 0
        }
    }
    
    private func updateTypingForegroundColor() {
        guard let textStorage = self.textStorage else {
            return
        }
        if !self.capturedInitialTypingForegroundColor {
            self.initialTypingForegroundColor = self.typingAttributes[.foregroundColor]
            self.capturedInitialTypingForegroundColor = true
        }
        var keepsInitialColor = false
        textStorage.enumerateAttributes(in: NSMakeRange(0, textStorage.length), options: [.longestEffectiveRangeNotRequired], using: { attributes, _, stop in
            if attributes[TextInputAttributes.textMention] != nil || attributes[TextInputAttributes.quote] != nil || attributes[TextInputAttributes.spoiler] != nil || attributes[TextInputAttributes.customEmoji] != nil {
                keepsInitialColor = true
                stop.pointee = true
            }
        })
        let color: Any? = keepsInitialColor ? self.initialTypingForegroundColor : self.theme.textColor
        let current = self.typingAttributes[.foregroundColor]
        if let current = current as? NSObject, let color = color as? NSObject, current.isEqual(color) {
            return
        }
        if current == nil && color == nil {
            return
        }
        var typingAttributes = self.typingAttributes
        typingAttributes[.foregroundColor] = color
        self.typingAttributes = typingAttributes
    }
    
    public var theme: InputViewTheme = presentation.inputTheme {
        didSet {
            if self.theme != oldValue {
                self.updateTextElements()
            }
        }
    }
    
    
    var shouldUpdateLayout:(()->Void)? = nil
    
    private let customTextContainer: ChatInputTextContainer
    private let customTextStorage: NSTextStorage
    private let customLayoutManager: NSLayoutManager
    
    private let measurementTextContainer: ChatInputTextContainer
    private let measurementTextStorage: NSTextStorage
    private struct LayoutMeasurement {
        let width: CGFloat
        let textHeight: CGFloat
        var lineCount: Int?
    }
    private var loomMeasurement: LayoutMeasurement?
    private let measurementLayoutManager: NSLayoutManager
    private let writingDirectionSelection = WritingDirectionSelection()
    
    private var blockQuotes: [Int: QuoteBackgroundView] = [:]
    private var collapseQuotes: [Int : Control] = [:]
    private var spoilers: [Int: SpoilerView] = [:]
    private var tokenViews: [Int: InputTokenView] = [:]
    
    fileprivate var updateEmojies:(([(CGRect, TextInputTextCustomEmojiAttribute)], InputViewTheme)->Void)?

    public var defaultTextContainerInset: NSEdgeInsets = NSEdgeInsets() {
        didSet {
            if self.defaultTextContainerInset != oldValue {
                self.updateTextContainerInset()
            }
        }
    }
    
    public init() {
        self.customTextContainer = ChatInputTextContainer(size: CGSize(width: 340, height: 100000.0))
        self.customLayoutManager = NSLayoutManager()
        self.customTextStorage = NSTextStorage()
        self.customTextStorage.addLayoutManager(self.customLayoutManager)
        self.customLayoutManager.addTextContainer(self.customTextContainer)
        
        self.measurementTextContainer = ChatInputTextContainer(size: CGSize(width: 340, height: 100000.0))
        self.measurementLayoutManager = NSLayoutManager()
        self.measurementTextStorage = NSTextStorage()
        self.measurementTextStorage.addLayoutManager(self.measurementLayoutManager)
        self.measurementLayoutManager.addTextContainer(self.measurementTextContainer)
        
        super.init(frame: CGRect(), textContainer: self.customTextContainer)
        
        self.textContainerInset = NSMakeSize(0, 0)
        
        self.drawsBackground = false
        self.wantsLayer = true
        self.backgroundColor = NSColor.red.withAlphaComponent(0.01)
        self.isRichText = false
        self.font = .normal(.text)
        
        self.allowsDocumentBackgroundColorChange = true
               
        
        self.allowsUndo = true
        
        self.isVerticallyResizable = false
        self.isHorizontallyResizable = false

        
        self.customTextContainer.widthTracksTextView = false
        self.customTextContainer.heightTracksTextView = false
        
        self.measurementTextContainer.widthTracksTextView = false
        self.measurementTextContainer.heightTracksTextView = false
        
        self.customLayoutManager.delegate = self
        self.measurementLayoutManager.delegate = self
        
        self.customTextStorage.delegate = self
        self.measurementTextStorage.delegate = self
        self.writingDirectionSelection.attach(to: self)
        
        self.updateTextElements()
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
   
    
    public func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingBeforeGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        guard let textStorage = layoutManager.textStorage else {
            return 0.0
        }
        let characterIndex = Int(layoutManager.characterIndexForGlyph(at: glyphIndex))
        if characterIndex < 0 || characterIndex >= textStorage.length {
            return 0.0
        }
        
        let attributes = textStorage.attributes(at: characterIndex, effectiveRange: nil)
        guard let blockQuote = attributes[TextInputAttributes.quote] as? NSObject else {
            return 0.0
        }
        
        if characterIndex != 0 {
            let previousAttributes = textStorage.attributes(at: characterIndex - 1, effectiveRange: nil)
            let previousBlockQuote = previousAttributes[TextInputAttributes.quote] as? NSObject
            if let previousBlockQuote = previousBlockQuote, blockQuote.isEqual(previousBlockQuote) {
                return 0.0
            }
        }
        
        return 8.0
    }
    
    
    
    public func layoutManager(_ layoutManager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        guard let textStorage = layoutManager.textStorage else {
            return 0.0
        }
        var characterIndex = Int(layoutManager.characterIndexForGlyph(at: glyphIndex))
        characterIndex -= 1
        if characterIndex < 0 {
            characterIndex = 0
        }
        if characterIndex < 0 || characterIndex >= textStorage.length {
            return 0.0
        }
        
        let attributes = textStorage.attributes(at: characterIndex, effectiveRange: nil)
        guard let blockQuote = attributes[TextInputAttributes.quote] as? NSObject else {
            return 0.0
        }
        
        if characterIndex + 1 < textStorage.length {
            let nextAttributes = textStorage.attributes(at: characterIndex + 1, effectiveRange: nil)
            let nextBlockQuote = nextAttributes[TextInputAttributes.quote] as? NSObject
            if let nextBlockQuote = nextBlockQuote, blockQuote.isEqual(nextBlockQuote) {
                return 0.0
            }
        }
        
        return 8
    }
    
    
    public func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) || editedMask.contains(.editedAttributes) else {
            return
        }
        if textStorage === customTextStorage {
            loomMeasurement = nil
        }
        textStorage.alignParagraphsByWritingDirection(around: editedRange)
    }

    public func layoutManager(_ layoutManager: NSLayoutManager, didCompleteLayoutFor textContainer: NSTextContainer?, atEnd layoutFinishedFlag: Bool) {
        if textContainer !== self.customTextContainer {
            return
        }
        self.updateTextElements()
    }
    
    public func updateTextContainerInset() {
        self.customLayoutManager.ensureLayout(for: self.customTextContainer)
        self.needsDisplay = true
        self.updateTextElements()
    }
    
    var insets: NSEdgeInsets {
        var result = self.defaultTextContainerInset
        if self.customTextStorage.length != 0 {
            let topAttributes = self.customTextStorage.attributes(at: 0, effectiveRange: nil)
            let bottomAttributes = self.customTextStorage.attributes(at: self.customTextStorage.length - 1, effectiveRange: nil)
            
            if topAttributes[TextInputAttributes.quote] != nil {
                result.bottom += 7.0
            }
            if bottomAttributes[TextInputAttributes.quote] != nil {
                result.bottom += 8.0
            }
        }
        return result
    }
    
    public override var textContainerOrigin: NSPoint {
        return NSMakePoint(defaultTextContainerInset.left, 5)
    }
    
    public func textHeightForWidth(_ width: CGFloat) -> CGFloat {
        prepareMeasurement(for: width)
        return measuredTextHeight + insets.top + insets.bottom + self.textContainerOrigin.y * 2
    }

    private func prepareMeasurement(for width: CGFloat) {
        let measureSize = CGSize(width: width, height: 1000000.0)
        
        if self.measurementTextStorage != self.attributedString() || self.measurementTextContainer.size != measureSize {
            self.measurementTextStorage.setAttributedString(self.attributedString())
            self.measurementTextContainer.size = measureSize
            self.measurementLayoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: self.measurementTextStorage.length), actualCharacterRange: nil)
            self.measurementLayoutManager.ensureLayout(for: self.measurementTextContainer)
        }
    }

    private var measuredTextHeight: CGFloat {
        var textSize = self.measurementLayoutManager.usedRect(for: self.measurementTextContainer).size
        
        if string.isEmpty {
            textSize.height += 2
        }
        return textSize.height
    }

    public func loomLayoutMeasurement(forWidth width: CGFloat, countLines: Bool) -> (height: CGFloat, lineCount: Int) {
        let canReuse = customTextStorage.editedMask.isEmpty
        var measurement: LayoutMeasurement
        if canReuse, let cached = loomMeasurement, cached.width == width {
            measurement = cached
            if countLines && measurement.lineCount == nil {
                prepareMeasurement(for: width)
                measurement.lineCount = measuredLineCount
            }
        } else {
            prepareMeasurement(for: width)
            measurement = LayoutMeasurement(width: width, textHeight: measuredTextHeight, lineCount: countLines ? measuredLineCount : nil)
        }
        if canReuse {
            loomMeasurement = measurement
        }
        let insets = self.insets
        let height = measurement.textHeight + insets.top + insets.bottom + textContainerOrigin.y * 2
        return (height, measurement.lineCount ?? 0)
    }

    /// Number of VISUAL lines the current text occupies at `width` (wrapping included), measured through
    /// the same off-screen layout manager `textHeightForWidth` uses. 0 for empty text.
    public func numberOfLines(forWidth width: CGFloat) -> Int {
        prepareMeasurement(for: width)
        return measuredLineCount
    }

    private var measuredLineCount: Int {
        let glyphRange = self.measurementLayoutManager.glyphRange(for: self.measurementTextContainer)
        guard glyphRange.length > 0 else { return 0 }
        var count = 0
        self.measurementLayoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { _, _, _, _, _ in
            count += 1
        }
        return count
    }

    public func updateLayout(size: CGSize) {
        let measureSize = CGSize(width: size.width, height: 1000000.0)
        
        if self.textContainer?.size != measureSize {
            self.textContainer?.size = measureSize
            self.customLayoutManager.invalidateLayout(forCharacterRange: NSRange(location: 0, length: self.customTextStorage.length), actualCharacterRange: nil)
            self.customLayoutManager.ensureLayout(for: self.customTextContainer)
        }
        updateTextElements()
    }
    
    public func setAttributedString(_ attributedString: NSAttributedString) {
        self.customTextStorage.setAttributedString(attributedString)
    }
    
    
    public func updateTextElements() {
        
        self.insertionPointColor = theme.indicatorColor
        self.backgroundColor = theme.backgroundColor.withAlphaComponent(0.01)
        self.selectedTextAttributes = [.backgroundColor : theme.selectingColor]

                
        self.validateBlockQuotes()
        self.validateSpoilers()
        self.validateEmojies()
        self.validateTokens()
    }
    
    private func validateTokens() {
        let textStorage = self.customTextStorage
        if self.tokens != nil || !self.tokenViews.isEmpty {
            self.customLayoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: textStorage.length))
        }
        var valid: [Int] = []
        if let tokens = self.tokens {
            let string = textStorage.string as NSString
            let selected = self.selectedRange()
            for (index, range) in tokens.ranges(in: textStorage.string).enumerated() {
                let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                guard self.customLayoutManager.isValidGlyphIndex(glyphRange.location) && self.customLayoutManager.isValidGlyphIndex(glyphRange.location + glyphRange.length - 1) else {
                    continue
                }
                let token = string.substring(with: range)
                guard let title = tokens.title(token) else {
                    continue
                }
                self.customLayoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.clear, forCharacterRange: range)

                let view: InputTokenView
                if let current = self.tokenViews[index] {
                    view = current
                } else {
                    view = InputTokenView(frame: .zero)
                    self.tokenViews[index] = view
                    self.addSubview(view)
                }
                var rect = self.customLayoutManager.boundingRect(forGlyphRange: glyphRange, in: self.customTextContainer)
                rect.origin.x += self.textContainerOrigin.x
                rect.origin.y += self.textContainerOrigin.y
                view.frame = rect.insetBy(dx: 1, dy: 1)
                view.update(title: title, accessibilityLabel: tokens.accessibilityLabel(token) ?? title, theme: theme, range: range, selected: NSIntersectionRange(selected, range).length > 0)
                view.removeAllHandlers()
                view.set(handler: { [weak self] _ in
                    self?.expandToken(range, token: token)
                }, for: .Click)
                valid.append(index)
            }
        }
        for (id, view) in self.tokenViews where !valid.contains(id) {
            view.removeFromSuperview()
            self.tokenViews.removeValue(forKey: id)
        }
    }

    
    
    private func validateEmojies() {
        
        let textStorage = self.customTextStorage
        var rects: [(CGRect, TextInputTextCustomEmojiAttribute)] = []

        textStorage.enumerateAttributes(in: NSMakeRange(0, textStorage.length), options: [], using: { attributes, range, _ in
            if let value = attributes[TextInputAttributes.customEmoji] as? TextInputTextCustomEmojiAttribute {
                
                if let spoiler = attributes[TextInputAttributes.spoiler] as? NSNumber {
                    if spoiler == 1 {
                        return
                    }
                }
                let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                if self.customLayoutManager.isValidGlyphIndex(glyphRange.location) && self.customLayoutManager.isValidGlyphIndex(glyphRange.location + glyphRange.length - 1) {
                } else {
                    return
                }

                var boundingRect = self.customLayoutManager.boundingRect(forGlyphRange: glyphRange, in: self.customTextContainer)
                boundingRect.origin.y += self.textContainerOrigin.y
                rects.append((boundingRect, value))
            }
        })
        
        self.updateEmojies?(rects, theme)
    }
    
    private func validateSpoilers() {
        var index = 0
        var valid: [Int] = []
        
        let textStorage = self.customTextStorage

        
        textStorage.enumerateAttribute(TextInputAttributes.spoiler, in: NSRange(location: 0, length: textStorage.length), using: { value, range, _ in
            if let value = value as? NSNumber, value.intValue == 1 {
                
                let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                if self.customLayoutManager.isValidGlyphIndex(glyphRange.location) && self.customLayoutManager.isValidGlyphIndex(glyphRange.location + glyphRange.length - 1) {
                } else {
                    return
                }
                
                let id = index
                
                let spoiler: SpoilerView
                if let current = self.spoilers[id] {
                    spoiler = current
                } else {
                    spoiler = SpoilerView(frame: .zero)
                    self.spoilers[id] = spoiler
                    self.addSubview(spoiler)
                }
                if let delegate = self.customDelegate {
                    spoiler.set(delegate)
                }
                
                var wordRects:[[CGRect]] = []
                var line:[NSRect] = []
                var y: CGFloat = 0
                for glyphRange in Self.uniqueGlyphRanges(forCharacterRange: range, layoutManager: self.customLayoutManager) {
                    var rect = self.customLayoutManager.boundingRect(forGlyphRange: glyphRange, in: self.customTextContainer)
                    rect.origin.x += self.textContainerOrigin.x
                    rect.origin.y += self.textContainerOrigin.y
                    if y == 0 {
                        y = rect.minY
                    }
                    if y != rect.minY {
                        wordRects.append(line)
                        line.removeAll()
                    }
                    line.append(rect.insetBy(dx: 0, dy: 2))
                    y = rect.minY
                }
                
                if !line.isEmpty {
                    wordRects.append(line)
                }
                
                var rects:[CGRect] = []
                for i in 0 ..< wordRects.count {
                    var current = wordRects[i]
                    let initial = current[0]
                    current.remove(at: 0)
                    rects.append(current.reduce(initial, { current, value in
                        var current = current
                        current.size.width += value.size.width
                        return current
                    }))
                }
                
              //  var boundingRect = self.customLayoutManager.boundingRect(forGlyphRange: glyphRange, in: self.customTextContainer)
                
                
                var current = rects
                let initial = rects[0]
                current.remove(at: 0)
                var boundingRect = current.reduce(initial, { current, value in
                    var current = current
                    current.size.width += value.size.width
                    return current
                })
                
                boundingRect.origin.y += self.textContainerOrigin.y
                spoiler.frame = bounds
                
                
                
                
                spoiler.update(size: self.bounds.size, theme: theme, wordRects: rects)

                valid.append(index)
                index += 1
            }
        })
        
        var removedSpoilers: [Int] = []
        for (id, spoiler) in self.spoilers {
            if !valid.contains(id) {
                removedSpoilers.append(id)
                spoiler.removeFromSuperview()
            }
        }
        for id in removedSpoilers {
            self.spoilers.removeValue(forKey: id)
        }
    }
    
    private func validateBlockQuotes() {
        var blockQuoteIndex = 0
        var validBlockQuotes: [Int] = []
        
        let textStorage = self.customTextStorage

        
        textStorage.enumerateAttribute(TextInputAttributes.quote, in: NSRange(location: 0, length: textStorage.length), using: { value, range, _ in
            if let value = value as? TextInputTextQuoteAttribute {
                
                let glyphRange = self.customLayoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                if self.customLayoutManager.isValidGlyphIndex(glyphRange.location) && self.customLayoutManager.isValidGlyphIndex(glyphRange.location + glyphRange.length - 1) {
                } else {
                    return
                }
                
                let id = blockQuoteIndex
                
                let blockQuote: QuoteBackgroundView
                if let current = self.blockQuotes[id] {
                    blockQuote = current
                } else {
                    blockQuote = QuoteBackgroundView(frame: .zero)
                    self.blockQuotes[id] = blockQuote
                    self.superview?.subviews.insert(blockQuote, at: 0)
                }
                
                let collapseQuote: Control
                if let current = self.collapseQuotes[id] {
                    collapseQuote = current
                } else {
                    collapseQuote = Control(frame: NSMakeRect(0, 0, 25, 20))
                    self.collapseQuotes[id] = collapseQuote
                    self.addSubview(collapseQuote)
                }
                
                
                
                var boundingRect = CGRect()
                var startIndex = glyphRange.lowerBound
                while startIndex < glyphRange.upperBound {
                    var effectiveRange = NSRange(location: NSNotFound, length: 0)
                    let rect = self.customLayoutManager.lineFragmentUsedRect(forGlyphAt: startIndex, effectiveRange: &effectiveRange)
                    if boundingRect.isEmpty {
                        boundingRect = rect
                    } else {
                        boundingRect = boundingRect.union(rect)
                    }
                    if effectiveRange.location != NSNotFound {
                        startIndex = max(startIndex + 1, effectiveRange.upperBound)
                    } else {
                        break
                    }
                }
                //     boundingRect.origin.y += 5.0
                
                boundingRect.origin.y += self.textContainerOrigin.y

                boundingRect.origin.x -= 3.0
                boundingRect.size.width += 9.0
                boundingRect.size.width += 18.0
                boundingRect.size.width = min(boundingRect.size.width, self.bounds.width - 18.0)
                
                boundingRect.origin.y -= (4.0)
                boundingRect.size.height += 8.0
                
                blockQuote.frame = boundingRect.offsetBy(dx: 0, dy: frame.minY)


                let lineRect = highlightRect(forRange: NSMakeRange(range.location, 1), whole: true)
                blockQuote.collapsable = value.pasted || lineRect.height * 3 + 8 < boundingRect.height
                blockQuote.collapsed = value.collapsed
                
                blockQuote.update(size: boundingRect.size, theme: theme.quote)
                
                collapseQuote.setFrameOrigin(NSMakePoint(boundingRect.maxX - collapseQuote.frame.width, boundingRect.minY))
                
                collapseQuote.userInteractionEnabled = blockQuote.collapsable
                collapseQuote.setAccessibilityLabel(value.collapsed ? L.voiceOver.commonExpand : L.voiceOver.commonCollapse)
                
                collapseQuote.removeAllHandlers()
                collapseQuote.set(handler: { [weak self] _ in
                    if value.pasted, self?.collapsePasted(range) == true {
                        return
                    }
                    self?.customDelegate?.inputApplyTransform(.toggleQuote(value, range))
                }, for: .Click)
                
                
                validBlockQuotes.append(blockQuoteIndex)
                blockQuoteIndex += 1
                
            }
        })
        
        var removedBlockQuotes: [Int] = []
        var removedCollapseQuotes: [Int] = []
        for (id, blockQuote) in self.blockQuotes {
            if !validBlockQuotes.contains(id) {
                removedBlockQuotes.append(id)
                blockQuote.removeFromSuperview()
            }
        }
        for (id, collapseQuote) in self.collapseQuotes {
            if !validBlockQuotes.contains(id) {
                removedCollapseQuotes.append(id)
                collapseQuote.removeFromSuperview()
            }
        }
        for id in removedBlockQuotes {
            self.blockQuotes.removeValue(forKey: id)
        }
        for id in removedCollapseQuotes {
            self.collapseQuotes.removeValue(forKey: id)
        }

    }
    
    
    public override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        var removeItems = [NSMenuItem]()
        var addedTransformations = false

        menu?.items.enumerated().forEach { (idx, item) in
            if item.action == NSSelectorFromString("submenuAction:") {
                item.submenu?.items.enumerated().forEach { (subIdx, subItem) in
                    if subItem.action == NSSelectorFromString("_shareServiceSelected:")
                        || subItem.action == NSSelectorFromString("orderFrontFontPanel:")
                        || subItem.action == NSSelectorFromString("orderFrontSubstitutionsPanel:")
                        || subItem.action == NSSelectorFromString("changeLayoutOrientation:") {
                        removeItems.append(item)
                    } else if subItem.action == #selector(capitalizeWord(_:)) {
                        addedTransformations = true
                        if self.selectedRange.length > 0 {
                            if self.customDelegate?.inputTextCanTransform() == true {
                                self.transformItems.enumerated().forEach { (transformIdx, obj) in
                                    item.submenu?.insertItem(obj, at: transformIdx)
                                }
                                item.submenu?.insertItem(NSMenuItem.separator(), at: self.transformItems.count)
                            }
                        }
                    }
                }
            }
        }

        if !addedTransformations {
            if self.selectedRange.length > 0 {
                if self.customDelegate?.inputTextCanTransform() == true {
                    let sep = NSMenuItem.separator()
                    menu?.addItem(sep)

                    let item = NSMenuItem(title: _NSLocalizedString("Text.View.Transformations"), action: nil, keyEquivalent: "")
                    item.submenu = NSMenu()
                    self.transformItems.enumerated().forEach { (transformIdx, obj) in
                        item.submenu?.insertItem(obj, at: transformIdx)
                    }
                    menu?.addItem(item)
                }
            }
        }

        removeItems.forEach { item in
            if menu?.items.contains(item) == true {
                menu?.removeItem(item)
            }
        }

        if self.selectedRange.length > 0, self.customDelegate?.inputTextCanTranslate() == true {
            var nativeTranslateImage: NSImage?
            if let items = menu?.items {
                for item in items {
                    if item.title.hasPrefix("Translate") || item.title.hasPrefix(_NSLocalizedString("TextView.Transform.Translate")) {
                        nativeTranslateImage = item.image
                        menu?.removeItem(item)
                        break
                    }
                }
            }
            let translateItem = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Translate"), action: #selector(translateSelected(_:)), keyEquivalent: "")
            if let lockIcon = self.customDelegate?.inputTextTranslateLockIcon() {
                translateItem.image = lockIcon
            } else {
                translateItem.image = nativeTranslateImage
            }
            menu?.addItem(NSMenuItem.separator())
            menu?.addItem(translateItem)
        }

        menu?.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: _NSLocalizedString("InputView.Settings"), action: nil, keyEquivalent: "")
        if #available(macOS 26.0, *) {
            settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        }

        let settingsMenu = NSMenu()
        
        

        let bulletItem = NSMenuItem(title: _NSLocalizedString("InputView.Settings.AutoBulletList"), action: #selector(toggleAutomaticBulletList(_:)), keyEquivalent: "")
        bulletItem.state = isAutomaticBulletListEnabled ? .on : .off
        settingsMenu.addItem(bulletItem)

        let numberedItem = NSMenuItem(title: _NSLocalizedString("InputView.Settings.AutoNumberedList"), action: #selector(toggleAutomaticNumberedList(_:)), keyEquivalent: "")
        numberedItem.state = isAutomaticNumberedListEnabled ? .on : .off
        settingsMenu.addItem(numberedItem)

        let dashItem = NSMenuItem(title: _NSLocalizedString("InputView.Settings.DashConversion"), action: #selector(toggleAutomaticDashConversion(_:)), keyEquivalent: "")
        dashItem.state = isAutomaticDashConversionEnabled ? .on : .off
        settingsMenu.addItem(dashItem)

        let dateItem = NSMenuItem(title: _NSLocalizedString("InputView.Settings.AutoDetectDates"), action: #selector(toggleAutomaticDateDetection(_:)), keyEquivalent: "")
        dateItem.state = isAutomaticDateDetectionEnabled ? .on : .off
        settingsMenu.addItem(dateItem)

        settingsItem.submenu = settingsMenu
        menu?.addItem(settingsItem)

        return menu
    }
    

    var transformItems: [NSMenuItem] {
        
        let simpleTransform = self.customDelegate?.inputTextSimpleTransform() == true
        
        
        let bold = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Bold"), action: #selector(makeBold(_:)), keyEquivalent: "b")
        bold.keyEquivalentModifierMask = .command

        let italic = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Italic"), action: #selector(makeItalic(_:)), keyEquivalent: "i")
        italic.keyEquivalentModifierMask = .command

        let code = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Code"), action: #selector(makeCode(_:)), keyEquivalent: "k")
        code.keyEquivalentModifierMask = [.shift, .command]

        let url = NSMenuItem(title: _NSLocalizedString("TextView.Transform.URL1"), action: #selector(makeUrl(_:)), keyEquivalent: "u")
        url.keyEquivalentModifierMask = .command

        let date = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Date"), action: #selector(makeDate(_:)), keyEquivalent: "")

        let strikethrough = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Strikethrough"), action: #selector(makeStrikethrough(_:)), keyEquivalent: "x")
        strikethrough.keyEquivalentModifierMask = [.shift, .command]

        let underline = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Underline"), action: #selector(makeUnderline(_:)), keyEquivalent: "u")
        underline.keyEquivalentModifierMask = [.shift, .command]

        
        let spoiler = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Spoiler"), action: #selector(makeSpoiler(_:)), keyEquivalent: "p")
        spoiler.keyEquivalentModifierMask = [.shift, .command]

        
        let quote = NSMenuItem(title: _NSLocalizedString("TextView.Transform.Quote"), action: #selector(makeQuote(_:)), keyEquivalent: "i")
        quote.keyEquivalentModifierMask = [.shift, .command]

        let removeAll = NSMenuItem(title: _NSLocalizedString("TextView.Transform.RemoveAll"), action: #selector(removeAll(_:)), keyEquivalent: "")
        
        var items: [NSMenuItem] = []
        items.append(removeAll)
        items.append(NSMenuItem.separator())
        if !simpleTransform {
            items.append(strikethrough)
            items.append(underline)
            items.append(spoiler)
            items.append(code)
        }
        items.append(italic)
        items.append(bold)
        items.append(url)
        if !simpleTransform {
            items.append(date)
            items.append(quote)
        }

        return items
    }
    
    @objc private func makeBold(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.bold))
    }
    @objc private func makeItalic(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.italic))
    }
    @objc private func makeCode(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.monospace))
    }
    @objc private func makeUrl(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.url)
    }
    @objc private func makeStrikethrough(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.strikethrough))
    }
    @objc private func makeUnderline(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.underline))
    }
    @objc private func makeSpoiler(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.spoiler))
    }
    @objc private func makeQuote(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.attribute(TextInputAttributes.quote))
    }
    @objc private func makeDate(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.date)
    }
    @objc private func removeAll(_ id: Any) {
        self.customDelegate?.inputApplyTransform(.clear)
    }
    @objc private func translateSelected(_ id: Any) {
        self.customDelegate?.inputTextTranslateSelected()
    }

    @objc private func toggleAutomaticBulletList(_ sender: Any) {
        isAutomaticBulletListEnabled = !isAutomaticBulletListEnabled
    }
    @objc private func toggleAutomaticNumberedList(_ sender: Any) {
        isAutomaticNumberedListEnabled = !isAutomaticNumberedListEnabled
    }
    @objc private func toggleAutomaticDashConversion(_ sender: Any) {
        isAutomaticDashConversionEnabled = !isAutomaticDashConversionEnabled
    }
    @objc private func toggleAutomaticDateDetection(_ sender: Any) {
        isAutomaticDateDetectionEnabled = !isAutomaticDateDetectionEnabled
    }

    @objc func addUndoItem(_ item: InputViewUndoItem) {
        self.undoManager?.registerUndo(withTarget: self, selector: #selector(removeUndoItem(_:)), object: item)
        if !(self.undoManager?.isUndoing ?? false) {
            self.undoManager?.setActionName(NSLocalizedString("actions.add-item", comment: "Add Item"))
        }
        self.replaceContent(item.be, selectedRange: item.beRange)
        self.shouldUpdateLayout?()
        self.updateTextContainerInset()
    }

    @objc func removeUndoItem(_ item: InputViewUndoItem) {
        self.undoManager?.registerUndo(withTarget: self, selector: #selector(addUndoItem(_:)), object: item)
        if !(self.undoManager?.isUndoing ?? false) {
            self.undoManager?.setActionName(NSLocalizedString("actions.remove-item", comment: "Remove Item"))
        }
        self.replaceContent(item.was, selectedRange: item.wasRange)
        self.shouldUpdateLayout?()
        self.updateTextContainerInset()
    }

    private func replaceContent(_ content: NSAttributedString, selectedRange: NSRange) {
        let wasReplacingContent = self.isReplacingContent
        self.isReplacingContent = true
        defer { self.isReplacingContent = wasReplacingContent }
        self.textStorage?.setAttributedString(content)
        self.setSelectedRange(selectedRange)
    }
    
    public override var backgroundColor: NSColor {
        didSet {
            self.layer?.backgroundColor = self.backgroundColor.cgColor
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }
        
        ctx.setAllowsFontSubpixelPositioning(true)
        ctx.setShouldSubpixelPositionFonts(true)
        
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        
        ctx.setAllowsFontSmoothing(backingScaleFactor == 1.0)
        ctx.setShouldSmoothFonts(backingScaleFactor == 1.0)
        
        super.draw(dirtyRect)
    }

    public override func keyDown(with theEvent: NSEvent) {
        handleKeyDown(theEvent) {
            super.keyDown(with: theEvent)
        }
    }

    func handleKeyDown(_ event: NSEvent, interpret: () -> Void) {
        guard let delegate = customDelegate else {
            interpret()
            return
        }
        guard delegate.inputViewIsEnabled(event) else { return }
        guard isEnterEvent(event) else {
            if event.keyCode == 53, delegate.inputViewMaybeClosed() { return }
            interpret()
            return
        }

        if hasMarkedText() {
            guard !event.modifierFlags.contains(.command) else { return }
            guard event.modifierFlags.isDisjoint(with: [.shift, .option, .control]) else {
                interpret()
                return
            }
            let previous = markedReturn
            markedReturn = .interpreting
            defer { markedReturn = previous }
            interpret()
            guard markedReturn == .forwarded, !hasMarkedText(), customDelegate === delegate else { return }
        }

        if delegate.inputViewProcessEnter(event) { return }
        if handleBulletListContinuation() { return }
        let quote = self.quoteToContinueOnNewLine()
        self.quoteContinuation = nil
        super.insertNewline(self)
        self.quoteContinuation = quote.map { (location: self.selectedRange().location, quote: $0) }
    }

    public override func insertNewline(_ sender: Any?) {
        if markedReturn == .interpreting, !hasMarkedText() {
            markedReturn = .forwarded
            return
        }
        super.insertNewline(sender)
    }

    public override func moveLeft(_ sender: Any?) {
        moveCrossingParagraphsInTextOrder {
            super.moveLeft(sender)
        }
    }

    public override func moveRight(_ sender: Any?) {
        moveCrossingParagraphsInTextOrder {
            super.moveRight(sender)
        }
    }

    private func moveCrossingParagraphsInTextOrder(_ move: () -> Void) {
        let before = self.selectedRange()
        move()
        let after = self.selectedRange()
        guard before.length == 0, after.length == 0 else {
            return
        }
        let paragraph = (self.string as NSString).paragraphRange(for: NSRange(location: before.location, length: 0))
        if after.location < paragraph.location {
            self.setSelectedRange(NSRange(location: paragraph.location - 1, length: 0))
        } else if after.location >= NSMaxRange(paragraph), NSMaxRange(paragraph) > before.location {
            self.setSelectedRange(NSRange(location: NSMaxRange(paragraph), length: 0))
        }
    }

    private func quoteToContinueOnNewLine() -> TextInputTextQuoteAttribute? {
        let range = self.selectedRange()
        guard range.length == 0, range.location > 0, let textStorage = self.textStorage else {
            return nil
        }
        let text = textStorage.string as NSString
        if text.character(at: range.location - 1) == 0x0a {
            return nil
        }
        if range.location < text.length && text.character(at: range.location) != 0x0a {
            return nil
        }
        return textStorage.attribute(TextInputAttributes.quote, at: range.location - 1, effectiveRange: nil) as? TextInputTextQuoteAttribute
    }

    public override func unmarkText() {
        if self.isReplacingContent {
            return
        }
        super.unmarkText()
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        if self.isReplacingContent {
            return
        }
        if let quoteContinuation = self.quoteContinuation {
            self.quoteContinuation = nil
            if self.selectedRange() == NSMakeRange(quoteContinuation.location, 0) {
                var typingAttributes = self.typingAttributes
                typingAttributes[TextInputAttributes.quote] = quoteContinuation.quote
                self.typingAttributes = typingAttributes
            }
        }
        self.insertedText = (string as? NSAttributedString)?.string ?? string as? String
        super.insertText(string, replacementRange: replacementRange)
        self.insertedText = nil
    }

    private func handleBulletListContinuation() -> Bool {
        let currentText = self.attributedString()
        let insertionPoint = self.selectedRange().location

        if let (newText, newCursor) = continueBulletListIfNeeded(text: currentText, insertionPoint: insertionPoint, bulletEnabled: isAutomaticBulletListEnabled, numberedEnabled: isAutomaticNumberedListEnabled) {
            self.addUndoItem(InputViewUndoItem(was: NSAttributedString(attributedString: currentText), be: newText, wasRange: self.selectedRange(), beRange: NSMakeRange(newCursor, 0)))
            self.customDelegate?.chatInputTextViewDidUpdateText()
            return true
        }
        return false
    }

    func convertBulletMarkersIfNeeded() {
        guard isAutomaticBulletListEnabled else { return }
        guard self.insertedText == " " else { return }
        guard let textStorage = self.textStorage else { return }

        let text = textStorage.string as NSString
        let cursorPosition = self.selectedRange().location

        guard cursorPosition >= 2 else { return }

        let checkStart = max(0, cursorPosition - 2)
        let precedingRange = NSMakeRange(checkStart, 2)

        guard precedingRange.location + precedingRange.length <= text.length else { return }

        let precedingText = text.substring(with: precedingRange)

        if precedingText == "- " {
            let lineRange = text.lineRange(for: NSMakeRange(cursorPosition - 1, 0))
            let distanceFromLineStart = (cursorPosition - 2) - lineRange.location

            if distanceFromLineStart == 0, !isInsideCode(textStorage, range: precedingRange) {
                let attrs = textStorage.attributes(at: checkStart, effectiveRange: nil)
                textStorage.beginEditing()
                textStorage.replaceCharacters(in: precedingRange, with: NSAttributedString(string: "• ", attributes: attrs))
                textStorage.endEditing()
            }
        }
    }

    func convertDoubleDashIfNeeded() {
        guard isAutomaticDashConversionEnabled else { return }
        guard self.insertedText == "-" else { return }
        guard let textStorage = self.textStorage else { return }

        let text = textStorage.string as NSString
        let cursorPosition = self.selectedRange().location

        guard cursorPosition >= 2 else { return }

        let checkStart = max(0, cursorPosition - 2)
        let precedingRange = NSMakeRange(checkStart, 2)

        guard precedingRange.location + precedingRange.length <= text.length else { return }

        let precedingText = text.substring(with: precedingRange)

        if precedingText == "--", !isInsideCode(textStorage, range: precedingRange) {
            let attrs = textStorage.attributes(at: checkStart, effectiveRange: nil)
            let was = NSAttributedString(attributedString: textStorage)
            let wasRange = self.selectedRange()
            textStorage.beginEditing()
            textStorage.replaceCharacters(in: precedingRange, with: NSAttributedString(string: "—", attributes: attrs))
            textStorage.endEditing()
            self.undoManager?.registerUndo(withTarget: self, selector: #selector(removeUndoItem(_:)), object: InputViewUndoItem(was: was, be: NSAttributedString(attributedString: textStorage), wasRange: wasRange, beRange: self.selectedRange()))
        }
    }

    fileprivate func highlightRect(forRange aRange: NSRange, whole: Bool) -> NSRect {
        if aRange.location > self.string.length || self.string.isEmpty {
            return NSZeroRect
        }
        
        let r = aRange
        var er = NSMaxRange(r) - 1
        let text = self.string
        
        if er >= text.length {
            return NSZeroRect
        }
        
        if er < r.location {
            er = r.location
        }
        
        let gr = self.customLayoutManager.glyphRange(forCharacterRange: aRange, actualCharacterRange: nil)
        let br = self.customLayoutManager.boundingRect(forGlyphRange: gr, in: self.customTextContainer)
        let b = self.bounds
        let h = br.size.height
        var w: CGFloat = 0
        
        if whole {
            w = b.size.width
        } else {
            w = br.size.width
        }
        
        let y = br.origin.y
        let containerOrigin = self.textContainerOrigin
        var aRect = NSZeroRect
        
        if whole {
            aRect = NSMakeRect(0, y, w, h)
        } else {
            aRect = br
        }
        aRect = NSOffsetRect(aRect, containerOrigin.x, containerOrigin.y)
        
        return aRect
    }
    
    public override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        return nil
    }
    
    private func processExternalRichText(_ pasteboard: NSPasteboard) -> Bool {
        guard pasteboard.availableType(from: [.rtf, .rtfd, .html]) != nil else { return false }
        if customDelegate?.inputViewProcessPastepoard(pasteboard) != true {
            if let text = pasteboard.string(forType: .string) {
                insertText(String(decoding: text.utf16.prefix(400_000), as: UTF16.self), replacementRange: selectedRange())
            }
        }
        return true
    }

    public override func readSelection(from pboard: NSPasteboard) -> Bool {
        if processExternalRichText(pboard) { return true }
        guard let delegate = self.customDelegate else {
            return super.readSelection(from: pboard)
        }
        if pboard.canReadItem(withDataConformingToTypes: NSImage.imageTypes) {
            return delegate.inputViewProcessPastepoard(pboard)
        } else {
            return super.readSelection(from: pboard)
        }
    }
    
    
    @objc override public func copy(_ sender: Any?) {
        if let tokens = self.tokens, tokens.ranges(in: self.string).contains(where: { NSIntersectionRange($0, self.selectedRange()).length > 0 }) {
            let copied = tokens.expandedText(self.attributedString().attributedSubstring(from: self.selectedRange()))
            if self.customDelegate?.inputViewCopyAttributedString(copied) != true {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(copied.string, forType: .string)
            }
            return
        }
        guard let delegate = self.customDelegate else {
            return super.copy(sender)
        }
        if !delegate.inputViewCopyAttributedString(self.attributedString().attributedSubstring(from: self.selectedRange())) {
            super.copy(sender)
        }
    }

    @objc override public func cut(_ sender: Any?) {
        if let tokens = self.tokens, tokens.ranges(in: self.string).contains(where: { NSIntersectionRange($0, self.selectedRange()).length > 0 }) {
            self.copy(sender)
            self.delete(sender)
            return
        }
        super.cut(sender)
    }
    
    @objc override public func paste(_ sender: Any?) {
        if processExternalRichText(NSPasteboard.general) { return }
        guard let delegate = self.customDelegate else {
            return super.paste(sender)
        }
        if !delegate.inputViewProcessPastepoard(NSPasteboard.general) {
            super.paste(sender)
        }
    }
    
    public override func becomeFirstResponder() -> Bool {
        DispatchQueue.main.async { [weak self] in
            self?.customDelegate?.inputViewResponderDidUpdate()
        }
        return super.becomeFirstResponder()
    }
    public override func resignFirstResponder() -> Bool {
        DispatchQueue.main.async { [weak self] in
            self?.customDelegate?.inputViewResponderDidUpdate()
        }
        return super.resignFirstResponder()
    }
    
    private var settingsKey: String {
        return "TGGrowingTextView"
    }

    public override var isContinuousSpellCheckingEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "ContinuousSpellCheckingEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "ContinuousSpellCheckingEnabled\(settingsKey)")
            super.isContinuousSpellCheckingEnabled = newValue
        }
    }

    public override var isGrammarCheckingEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "GrammarCheckingEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "GrammarCheckingEnabled\(settingsKey)")
            super.isGrammarCheckingEnabled = newValue
        }
    }

    public override var isAutomaticSpellingCorrectionEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "AutomaticSpellingCorrectionEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticSpellingCorrectionEnabled\(settingsKey)")
            super.isAutomaticSpellingCorrectionEnabled = newValue
        }
    }

    public override var isAutomaticQuoteSubstitutionEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "AutomaticQuoteSubstitutionEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticQuoteSubstitutionEnabled\(settingsKey)")
            super.isAutomaticSpellingCorrectionEnabled = newValue
        }
    }

    public override var isAutomaticLinkDetectionEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "AutomaticLinkDetectionEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticLinkDetectionEnabled\(settingsKey)")
            super.isAutomaticSpellingCorrectionEnabled = newValue
        }
    }

    public override var isAutomaticDataDetectionEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "AutomaticDataDetectionEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticDataDetectionEnabled\(settingsKey)")
            super.isAutomaticSpellingCorrectionEnabled = newValue
        }
    }

    public override var isAutomaticDashSubstitutionEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "AutomaticDashSubstitutionEnabled\(settingsKey)")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "AutomaticDashSubstitutionEnabled\(settingsKey)")
            super.isAutomaticSpellingCorrectionEnabled = newValue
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

private final class QuoteBackgroundView: View {
    
    private final class Background : View {
        
        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
        }
        
        var colors:PeerNameColors.Colors = .init(main: NSColor.accent) {
            didSet {
                needsDisplay = true
            }
        }
        
        
        
        required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        
        
        override func draw(_ layer: CALayer, in ctx: CGContext) {
            
            let radius: CGFloat = 3.0
            let lineWidth: CGFloat = 3.0
            
            let blockFrame = self.bounds
            let tintColor = self.colors.main
            let secondaryTintColor = self.colors.secondary
            let tertiaryTintColor = self.colors.tertiary
            
            
            ctx.setFillColor(tintColor.withAlphaComponent(0.1).cgColor)
            ctx.addPath(CGPath(roundedRect: blockFrame, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.fillPath()
            
            ctx.setFillColor(tintColor.cgColor)
            
            
            drawBlockQuoteLine(ctx: ctx, blockFrame: blockFrame, radius: radius, lineWidth: lineWidth, tintColor: tintColor, secondaryTintColor: secondaryTintColor, tertiaryTintColor: tertiaryTintColor)
        }
    }
    
//    private let lineLayer: SimpleLayer
    private let iconView: ImageView
    
    
    private var theme: InputViewTheme.Quote?
    
    var destination: InputViewSubviewDestination  {
        return .below
    }
    private let backgroundView = Background(frame: .zero)
    
    var collapsable: Bool = false
    var collapsed: Bool = false

    required init(frame: CGRect) {
//        self.lineLayer = SimpleLayer()
        self.iconView = ImageView()
        self.iconView.isAccessibilityDecorative = true
        
        super.init(frame: frame)
        
        addSubview(backgroundView)
        
//        self.layer?.addSublayer(self.lineLayer)
        self.addSubview(self.iconView)
        
        self.layer?.cornerRadius = 4.0
       // self.clipsToBounds = true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(size: CGSize, theme: InputViewTheme.Quote) {
        if self.theme != theme || collapsable {
            self.theme = theme
            backgroundView.colors = theme.foreground
            if collapsable {
                if !collapsed {
                    self.iconView.image = theme.expand.precomposed(theme.foreground.main)
                } else {
                    self.iconView.image = theme.collapse.precomposed(theme.foreground.main)
                }
            } else {
                self.iconView.image = theme.icon.precomposed(theme.foreground.main)
            }
            self.iconView.sizeToFit()
        }
        

//        self.lineLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: 0), size: CGSize(width: 3.0, height: size.height))
        self.iconView.frame = CGRect(origin: CGPoint(x: size.width - 4.0 - self.iconView.frame.width, y: 4.0), size: self.iconView.frame.size)
        
        backgroundView.frame = size.bounds
    }
    
}


private final class SpoilerView: Control {
    private var theme: InputViewTheme?
    private weak var delegate: ChatInputTextViewDelegate?
    private let dustView: InvisibleInkDustView = InvisibleInkDustView()
    private var wordrects:[NSRect] = []
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(dustView)
        self.layer?.masksToBounds = false
        self.dustView.layer?.masksToBounds = false
        userInteractionEnabled = false
        
    }
    
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        
        let point = self.convert(event.locationInWindow, from: nil)

        let contains = self.wordrects.contains(where: {
            $0.contains(point)
        })
        if contains {
            self.delegate?.inputViewRevealSpoilers()
        }
    }

    
    func set(_ delegate: ChatInputTextViewDelegate) {
        self.delegate = delegate
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    func update(size: CGSize, theme: InputViewTheme, wordRects: [NSRect]) {
        dustView.frame = size.bounds
        self.wordrects = wordRects
        dustView.update(size: size, color: theme.textColor, textColor: .white, rects: [size.bounds], wordRects: wordRects)
    }
    
    
}

private final class InputTokenView: Control {
    private let iconView = ImageView()
    private let textView = ChatInputTextLabels.make()
    private var title: String = ""
    private var theme: InputViewTheme?
    fileprivate var range = NSRange()
    fileprivate var tokenSelected: Bool = false {
        didSet {
            if oldValue != tokenSelected {
                self.updateColors()
            }
        }
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.cornerRadius = 5
        self.iconView.isEventLess = true
        self.addSubview(self.iconView)
        self.addSubview(self.textView)
        self.scaleOnClick = true
        self.set(cursor: NSCursor.pointingHand, for: .Hover)
        self.setAccessibilityElement(true)
        self.setAccessibilityRole(.button)
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(title: String, accessibilityLabel: String, theme: InputViewTheme, range: NSRange, selected: Bool) {
        self.range = range
        self.setAccessibilityLabel(accessibilityLabel)
        if self.title != title || self.theme != theme {
            self.title = title
            self.theme = theme
            if #available(macOS 11.0, *), let icon = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: max(9, theme.fontSize - 3), weight: .medium)) {
                self.iconView.image = icon.precomposed(theme.accentColor)
                self.iconView.sizeToFit()
            } else {
                self.iconView.image = nil
                self.iconView.setFrameSize(.zero)
            }
        }
        self.tokenSelected = selected
        self.updateColors()
        self.needsLayout = true
    }

    private func updateColors() {
        guard let theme = self.theme else {
            return
        }
        self.backgroundColor = self.tokenSelected ? theme.accentColor.withAlphaComponent(0.2) : .clear
    }

    override func layout() {
        super.layout()
        guard let theme = self.theme else {
            return
        }
        let inset: CGFloat = 5
        let iconWidth = self.iconView.frame.width
        let spacing: CGFloat = iconWidth > 0 ? 3 : 0
        self.textView.update(.initialize(string: self.title, color: theme.accentColor, font: .medium(max(10, theme.fontSize - 1))), width: max(10, self.frame.width - inset * 2 - iconWidth - spacing), lineLimit: 1)
        let layoutSize = self.textView.frame.size
        let contentWidth = iconWidth + spacing + layoutSize.width
        let x = max(inset, floor((self.frame.width - contentWidth) / 2))
        self.iconView.setFrameOrigin(NSMakePoint(x, floor((self.frame.height - self.iconView.frame.height) / 2)))
        self.textView.setFrameOrigin(NSMakePoint(x + iconWidth + spacing, floor((self.frame.height - layoutSize.height) / 2)))
    }
}
