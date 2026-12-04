import Foundation
import Cocoa
import TelegramCore
import Postbox
import SwiftSignalKit
import HostedRows
import TGUIKit
import InputView
import InputTextView
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import ChatHistoryModel


class InputTextDataRowItem: PeerInfoRowItem {

    fileprivate let inputPlaceholder: NSAttributedString
    fileprivate let filter:(String)->String
    public let limit:Int32
    
    fileprivate let state: Updated_ChatTextInputState
    fileprivate let updateState:(Updated_ChatTextInputState)->Void
    fileprivate let allowsContentMutation: (() -> Bool)?
    
    fileprivate let hasEmoji: Bool
    
    fileprivate let context: any AccountContextProtocol

    fileprivate let canMakeTransformations: Bool
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: any AccountContextProtocol, state: Updated_ChatTextInputState, viewType: PeerInfoViewType, inputPlaceholder: String, canMakeTransformations: Bool = false, filter:@escaping(String)->String, updateState:@escaping(Updated_ChatTextInputState)->Void, limit: Int32, hasEmoji: Bool = false, allowsContentMutation: (() -> Bool)? = nil, customTheme: PeerInfoRowTheme? = nil) {
        self.filter = filter
        self.limit = limit
        self.context = context
        self.hasEmoji = hasEmoji
        self.canMakeTransformations = canMakeTransformations
        self.updateState = updateState
        self.allowsContentMutation = allowsContentMutation
        self.state = state
        self.inputPlaceholder = .initialize(string: inputPlaceholder, color: theme.colors.grayText, font: .normal(.text))
        super.init(initialSize, stableId: stableId, viewType: viewType, enabled: true, customTheme: customTheme)
    }
    
    public var hasTextLimitation: Bool {
        if self.height == 16 + (viewType.innerInset.top + viewType.innerInset.bottom) {
            return false
        }
        return limit > 5
    }
    
    public var textWidth: CGFloat {
        var width = blockWidth - viewType.innerInset.left - viewType.innerInset.right - 4
        if hasEmoji {
            width -= 24
        }
        return width
    }
    
    public override var height: CGFloat {
        let attr = NSMutableAttributedString()
        attr.append(string: self.state.inputText.string)

        attr.addAttribute(.font, value: NSFont.normal(.text), range: attr.range)
        let height = InputTextView.rawTextHeight(for: attr, width: textWidth)

        return max(16, height) + (viewType.innerInset.top + viewType.innerInset.bottom)
    }
    
    public override func viewClass() -> AnyClass {
        return InputTextDataRowView.self
    }

    public var accessibilityName: String?

    public override var accessibilityLabel: String? {
        if let accessibilityName, !accessibilityName.isEmpty {
            return accessibilityName
        }
        return inputPlaceholder.string.isEmpty ? nil : inputPlaceholder.string
    }
    
}

class InputTextDataRowView : PeerInfoContainableRowView {
    internal let textView: UITextView = UITextView(frame: NSZeroRect)
    private let textLimitation: TextViewLabel = TextViewLabel(frame: NSMakeRect(0, 0, 16, 14))

    private let inputSwapDisposable = MetaDisposable()

    private var emoji: ImageButton?
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.addSubview(textView)
        self.addSubview(textLimitation)
        
        textView.scrollView.applyExternalScroll = { [weak self] event in
            self?.superview?.scrollWheel(with: event)
            return true
        }
        
        containerView.userInteractionEnabled = false
        
        textLimitation.alignment = .right
    }
    
    
    public func updateTextInputSuggestions(_ files: [TelegramMediaFile], range: NSRange, animated: Bool) {
        
        guard let item = item as? InputTextDataRowItem, let content = item.scrollHost?.peerInfoHostView.superview?.superview else {
            return
        }
        
        let context = item.context
        
        if !files.isEmpty {
            let current: InputSwapSuggestionsPanel
            let isNew: Bool
            if let view = self.textInputSuggestionsView {
                current = view
                isNew = false
            } else {
                current = InputSwapSuggestionsPanel(inputView: self.textView, textContent: self.textView.scrollView.contentView, relativeView: content, window: context.window, context: context, presentation: theme, highlightRect: { [weak self] range, whole in
                    return self?.textView.highlight(for: range, whole: whole) ?? .zero
                })
                self.textInputSuggestionsView = current
                isNew = true
            }
            current.apply(files, range: range, animated: animated, isNew: isNew)
        } else if let view = self.textInputSuggestionsView {
            view.close(animated: animated)
            self.textInputSuggestionsView = nil
        }
    }

    
    deinit {
        inputSwapDisposable.dispose()
    }
    
    public override func shakeView() {
        if !textView.isHidden {
            textView.shake()
            textView.selectAll()
        }
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }
    
    public override func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        super.updateLayout(size: size, transition: transition)
        
        guard let item = item as? InputTextDataRowItem else {return}
                     
        let innerInsets = item.viewType.innerInset
        let (textSize, textHeight) = textViewSize()
                
        transition.updateFrame(view: textView, frame: CGRect(origin: CGPoint(x: item.viewType.innerInset.left, y: item.viewType.innerInset.top - 5), size: textSize))
        textView.updateLayout(size: textSize, textHeight: textHeight, transition: transition)

        transition.updateFrame(view: textLimitation, frame: CGRect(origin: NSMakePoint(item.blockWidth - innerInsets.right - textLimitation.frame.width, self.containerView.frame.height - innerInsets.bottom - textLimitation.frame.height), size: textLimitation.frame.size))


        if let emoji {
            transition.updateFrame(view: emoji, frame: CGRect(origin: NSMakePoint(containerView.frame.width - emoji.frame.width - innerInsets.right, innerInsets.top - 3), size: emoji.frame.size))
        }
        
        self.textInputSuggestionsView?.updateRect(transition: transition)

    }

    
    public override var backdorColor: NSColor {
        if let item = item as? PeerInfoRowItem, let customTheme = item.customTheme {
            return customTheme.backgroundColor
        }
        return theme.colors.background
    }

    public override func updateColors() {
        super.updateColors()
        
        var inputTheme = theme.inputTheme.withUpdatedFontSize(.text)
        if let customTheme = (item as? PeerInfoRowItem)?.customTheme {
            inputTheme = .init(quote: inputTheme.quote, indicatorColor: customTheme.indicatorColor,
                               backgroundColor: customTheme.backgroundColor, selectingColor: inputTheme.selectingColor,
                               textColor: customTheme.textColor, accentColor: customTheme.accentColor,
                               grayTextColor: customTheme.grayTextColor, fontSize: inputTheme.fontSize)
        }
        textView.inputTheme = inputTheme

        containerView.backgroundColor = backdorColor
        guard let item = item as? InputTextDataRowItem else {
            return
        }
        self.background = item.viewType.rowBackground
    }
    
    public override var firstResponder: NSResponder? {
        return textView.inputView
    }
    
    public override func set(item: HostedRowItem, animated: Bool) {
        
        guard let item = item as? InputTextDataRowItem else {return}
        
        super.set(item: item, animated: animated)
        
        if item.hasTextLimitation {
            textLimitation.isHidden = item.state.inputText.string.length < item.limit / 3 * 2 || item.state.inputText.string.length == item.limit
            let color: NSColor = item.state.inputText.string.length > item.limit ? theme.colors.redUI : theme.colors.grayText
            textLimitation.attributedString = .initialize(string: "\(item.limit - Int32(item.state.inputText.string.length))", color: color, font: .normal(.small))
            textLimitation.sizeToFit()
        } else {
            textLimitation.isHidden = true
        }
        
        
        if item.hasEmoji {
            let current: ImageButton
            if let view = self.emoji {
                current = view
            } else {
                current = ImageButton()
                current.autohighlight = false
                current.scaleOnClick = true
                current.setAccessibilityLabel(L.voiceOver.commonEmoji)
                addSubview(current)
                self.emoji = current
                
                current.set(handler: { [weak self] control in
                    if let item = self?.item as? InputTextDataRowItem, let emojis = ChatHistoryModelHooks.shared.makeEmojiPicker(item.context, { [weak self] sticker, _, _, _, _ in
                            if let item = self?.item as? InputTextDataRowItem, let textView = self?.textView,
                               textView.interactions.canMutateContent {
                                textView.makeFirstResponder()
                                let text = sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown
                                let state = textView.interactions.insertText(.makeAnimated(sticker.file._parse(), text: text))
                                item.updateState(state)
                                self?.set(state)
                            }
                        }, { [weak self] string, _ in
                            if let item = self?.item as? InputTextDataRowItem, let textView = self?.textView,
                               textView.interactions.canMutateContent {
                                textView.makeFirstResponder()
                                let state = textView.interactions.insertText(.initialize(string: string))
                                item.updateState(state)
                                self?.set(state)
                            }
                        }) {
                        showPopover(for: control, with: emojis)
                    }
                }, for: .Click)
            }
            current.set(image: TelegramThemeHooks.shared.image(.iconCustomEmojiSmall).precomposed(item.customTheme?.grayTextColor ?? theme.colors.grayIcon), for: .Normal)
            current.sizeToFit()
        } else if let view = self.emoji {
            performSubviewRemoval(view, animated: animated)
            self.emoji = nil
        }

        textView.placeholderFontSize = 13
        textView.placeholderMaxLines = 1
        textView.placeholder = item.inputPlaceholder.string
        textView.inputView.setAccessibilityLabel(item.accessibilityLabel)
        
        textView.context = item.context
        textView.interactions.max_height = 500
        textView.interactions.min_height = 20
        textView.interactions.allowedLinkHosts = []
        textView.interactions.canTransform = item.canMakeTransformations
        textView.interactions.simpleTransform = true
        textView.interactions.inputIsEnabled = true
        textView.allowsContentMutation = item.allowsContentMutation

        let prevPolicy = textView.interactions.emojiPlayPolicy
        textView.interactions.emojiPlayPolicy = .loop
        if prevPolicy != textView.interactions.emojiPlayPolicy {
            textView.updatePlayPolicy(textView.interactions.emojiPlayPolicy)
        }
        
        textView.interactions.filterEvent = { event in
            if let chars = event.characters {
                return chars.isEmpty || !item.filter(chars).isEmpty
            } else {
                return false
            }
        }
        
        textView.interactions.inputDidUpdate = { _ in }
        
        self.textView.set(item.state.textInputState())

        
        textView.interactions.inputDidUpdate = { [weak self] state in
            guard let `self` = self else {
                return
            }
            self.set(state)
            self.inputDidUpdateLayout(animated: true)
        }
    }
    
    public var textWidth: CGFloat {
        guard let item = item as? InputTextDataRowItem else {
            return frame.width
        }
        return item.textWidth
    }
    
    public func textViewSize() -> (NSSize, CGFloat) {
        let w = textWidth
        let height = textView.height(for: w)
        return (NSMakeSize(w, min(max(height, textView.min_height), textView.max_height)), height)
    }
    
    private func inputDidUpdateLayout(animated: Bool) {
        updateLayout(size: self.frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }
    
    private func set(_ state: Updated_ChatTextInputState) {
        guard let item = item as? InputTextDataRowItem else {
            return
        }
        
        let context = item.context
        
        item.updateState(state)
        
        
        let input = state.textInputState()
        
        let textInputContextState = ChatHistoryModelHooks.shared.textInputStateContextQueryRange(input, false)
        var cleanup = true
        if let textInputContextState = textInputContextState, item.hasEmoji {
            if textInputContextState.1.contains(.swapEmoji) {
                let stringRange = textInputContextState.0
                let range = NSRange(string: input.inputText, range: stringRange)
                if !input.isAnimatedEmoji(at: range) {
                    let query = String(input.inputText[stringRange])
                    let signal = InputSwapSuggestionsPanelItems(query, peerId: context.peerId, context: context, ignorePremium: item.hasEmoji)
                    |> deliverOnMainQueue
                    self.inputSwapDisposable.set(signal.start(next: { [weak self] files in
                        self?.updateTextInputSuggestions(files, range: range, animated: true)
                    }))
                    cleanup = false
                }
            }
        }
        
        if cleanup {
            self.updateTextInputSuggestions([], range: NSMakeRange(0, 0), animated: true)
            self.inputSwapDisposable.set(nil)
        }
        
    }
    
}
