import Foundation
import AppAnalytics
import Cocoa
import TGUIKit
import InputView
import ColorPalette
import SwiftSignalKit
import LottiePlayer
import TelegramCore
import Postbox
import Localization
import InAppSettings
import TelegramUtils
import TelegramContext
import InlineStickers
import TelegramTheme
import InlineStickerLayer
import InputDataUI
import LoomCore

public final class InputAnimatedEmojiAttach: View {
    
    fileprivate var attachmentValue: TextInputTextCustomEmojiAttribute?
    fileprivate var size: NSSize?
    fileprivate var textColor: NSColor?
    fileprivate var context: (any AccountContextProtocol)?
    
    private var media: InlineStickerItemLayer!
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.layer?.masksToBounds = false
    }
    
    public var fileId: Int64 {
        return media.fileId
    }
    
    public func set(_ attachment: TextInputTextCustomEmojiAttribute, size: NSSize, context: any AccountContextProtocol, textColor: NSColor, playPolicy: LottiePlayPolicy = .loop) -> Void {
        
       
        if media != nil {
            self.media.removeFromSuperlayer()
        }
        
        let fileId = attachment.fileId
        let file = attachment.file
        
        self.attachmentValue = attachment

        self.context = context
        self.size = size
        self.textColor = textColor
        
        
        self.media = .init(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size, playPolicy: playPolicy, textColor: textColor)
        
        self.media.superview = self
        let mediaRect = self.focus(media.frame.size)
        
        self.media.isPlayable = !TelegramUtilsHooks.shared.isLite(.emoji)
        self.media.frame = mediaRect
        self.layer?.addSublayer(media)
                
        needsLayout = true
    }
    
    public func updatePlayPolicy(_ playPolicy: LottiePlayPolicy) {
        if let attachmentValue, let size, let context, let textColor {
            self.set(attachmentValue, size: size, context: context, textColor: textColor, playPolicy: playPolicy)
        }
    }
    
    public override func layout() {
        super.layout()
        guard let media = self.media else {
            return
        }
        media.frame = focus(media.frame.size)

    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}






public final class TextView_Interactions {
    public private(set) var presentation: Updated_ChatTextInputState
    private let presentationPromise: ValuePromise<Updated_ChatTextInputState>

    var presentationUpdates: Signal<Updated_ChatTextInputState, NoError> {
        presentationPromise.get()
    }
    
    public var max_height: CGFloat = 40
    public var min_height: CGFloat = 40
    public var max_input: Int = 100000
    public var inputIsEnabled: Bool = true
    fileprivate var allowsContentMutation: (() -> Bool)?
    public var canMutateContent: Bool { allowsContentMutation?() ?? true }
    public var canTransform: Bool = true
    public var simpleTransform: Bool = false
    public var emojiPlayPolicy: LottiePlayPolicy = .loop
    
    public var allowedLinkHosts: [String] = []
    
    public init(presentation: Updated_ChatTextInputState = .init()) {
        self.presentation = presentation
        self.presentationPromise = ValuePromise(presentation, ignoreRepeated: true)
    }
    
    public func update(animated:Bool = true, _ f:(Updated_ChatTextInputState)->Updated_ChatTextInputState)->Void {
        guard canMutateContent else { return }
        setPresentation(f(presentation), animated: animated)
    }

    fileprivate func setPresentation(_ presentation: Updated_ChatTextInputState, animated: Bool) {
        let oldValue = self.presentation
        self.presentation = presentation
        if oldValue != presentation {
            presentationPromise.set(presentation)
        }
    }
    
    public func insertText(_ text: NSAttributedString, selectedRange:Range<Int>? = nil) -> Updated_ChatTextInputState {
        
        guard canMutateContent else { return presentation }
        var selectedRange = selectedRange ?? presentation.selectionRange
        let inputText = presentation.inputText.mutableCopy() as! NSMutableAttributedString
        
        if selectedRange.upperBound - selectedRange.lowerBound > 0 {
            inputText.replaceCharacters(in: NSMakeRange(selectedRange.lowerBound, selectedRange.upperBound - selectedRange.lowerBound), with: text)
            selectedRange = selectedRange.lowerBound ..< selectedRange.lowerBound
        } else {
            inputText.insert(text, at: selectedRange.lowerBound)
        }
        
        let nRange:Range<Int> = selectedRange.lowerBound + text.length ..< selectedRange.lowerBound + text.length
        return Updated_ChatTextInputState(inputText: inputText, selectionRange: nRange)
    }
    
    public var inputDidUpdate:((Updated_ChatTextInputState)->Void) = { _ in }
    public var processEnter:(NSEvent)->Bool = { event in return InputTextViewHooks.shared.checkSendingAbility(event) }
    public var processPaste:(NSPasteboard)->Bool = { _ in return false }
    public var processAttriburedCopy: (NSAttributedString) -> Bool = { _ in return false }
    public var responderDidUpdate:()->Void = { }
    
    public var filterEvent: (NSEvent)->Bool = { _ in return true }
}


public final class UITextView : View, ChatInputTextViewDelegate {
    public var allowsContentMutation: (() -> Bool)? {
        get { interactions.allowsContentMutation }
        set {
            interactions.allowsContentMutation = newValue
            view.allowsUndoMutation = newValue
        }
    }

    public func inputViewIsEnabled(_ event: NSEvent) -> Bool {
        return interactions.canMutateContent && interactions.filterEvent(event) && interactions.inputIsEnabled
    }
    
    public func inputViewProcessEnter(_ theEvent: NSEvent) -> Bool {
        return interactions.processEnter(theEvent)
    }
    
    public func inputViewMaybeClosed() -> Bool {
        return false
    }
    public func inputViewProcessPastepoard(_ pboard: NSPasteboard) -> Bool {
        return self.interactions.processPaste(pboard)
    }
    public func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool {
        return self.interactions.processAttriburedCopy(attributedString)
    }
    
    public func inputViewResponderDidUpdate() {
        self.interactions.responderDidUpdate()
    }
    
    public var inputTheme: InputViewTheme = theme.inputTheme {
        didSet {
            let placeholder = self.placeholder
            self.placeholder = placeholder
            self.view.theme = inputTheme
            self.chatInputTextViewDidUpdateText()
        }
    }
    public var placeholderFontSize: CGFloat? = nil
    public var placeholder: String = "" {
        didSet {
            self.view.placeholderString = .initialize(string: placeholder, color: inputTheme.grayTextColor, font: .normal(placeholderFontSize ?? inputTheme.fontSize))
            self.inputView.setAccessibilityLabel(placeholder.isEmpty ? nil : placeholder)
        }
    }
    public var placeholderMaxLines: Int32 {
        get { return self.view.placeholderMaxLines }
        set { self.view.placeholderMaxLines = newValue }
    }
    
    private var revealSpoilers: Bool = false {
        didSet {
            self.updateInput(current: self.interactions.presentation, notifyInputChange: false)
        }
    }
    
    private let delayDisposable = MetaDisposable()
    
    private var updatingInputState: Bool = false
    
    public var isEmpty: Bool {
        return self.inputTextState.inputText.string.isEmpty
    }
    
    public func chatInputTextViewDidUpdateText() {
        refreshInputView()
        
        let inputTextState = self.inputTextState
     
        self.interactions.update { _ in
            return inputTextState
        }
    }
    
    public var inputTextState: Updated_ChatTextInputState {
        let selectionRange: Range<Int> = view.selectedRange.location ..< (view.selectedRange.location + view.selectedRange.length)
        return Updated_ChatTextInputState(inputText: stateAttributedStringForText(view.attributedText.copy() as! NSAttributedString), selectionRange: selectionRange)
    }

    private func refreshInputView() {
        refreshTextInputAttributes(self.view.textView, theme: inputTheme, spoilersRevealed: revealSpoilers, availableEmojis: Set())
       // refreshChatTextInputTypingAttributes(self.view.textView, theme: inputTheme)
    }
    
    public func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {
        if !dueToEditing && !self.updatingInputState {
            refreshInputView()
            let inputTextState = self.inputTextState
            interactions.update { _ in
                inputTextState
            }
        }

    }
    
    public func chatInputTextViewDidBeginEditing() {
        
    }
    
    public func chatInputTextViewDidFinishEditing() {
        
    }
    
    public func chatInputTextView(shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        return interactions.canMutateContent
    }
    
    public func inputTextCanTransform() -> Bool {
        return interactions.canTransform
    }
    
    public func inputTextSimpleTransform() -> Bool {
        return interactions.simpleTransform
    }
    
    public func inputViewRevealSpoilers() {
        self.revealSpoilers = true
        delayDisposable.set(delaySignal(5.0).start(completed: { [weak self] in
            self?.revealSpoilers = false
        }))
    }

    public func inputTextCanTranslate() -> Bool {
        guard let context = self.context, !isSecretChat else { return false }
        let translateConfig = AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_manual_enabled", orElse: "enabled")) ?? .disabled
        return translateConfig.canTranslate
    }

    public func inputTextTranslateLockIcon() -> NSImage? {
        guard let context = self.context else { return nil }
        if context.isPremium {
            return nil
        }
        return TelegramThemeHooks.shared.image(.iconPremiumLock)
    }

    public func inputTextTranslateSelected() {
        guard let context = self.context, let window = _window else { return }

        let analyticsContext = captureInputAnalyticsContext()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        if !context.isPremium {
            InputTextViewAppActions.showPremiumBoardingObserved(context, window, analyticsContext: analyticsContext)
            return
        }

        let range = self.interactions.presentation.selectionRange
        let textRange = NSMakeRange(range.lowerBound, range.upperBound - range.lowerBound)
        guard textRange.length > 0 else { return }

        let selected = self.interactions.presentation.inputText.attributedSubstring(from: textRange)
        let selectedText = selected.string
        let selectedDraft = ChatTextInputState(attributedText: selected, selectionRange: 0 ..< 0)

        let inheritedAnalyticsExclusion = selectedDraft.hasExcludedAnalytics

        let language = InputTextViewHooks.shared.detectLanguage(selectedText)

        InputTextViewAppActions.showTranslateObserved(context, window, language, selectedDraft, analyticsContext: analyticsContext, onUse: { [weak self] translated in
            guard let self else { return }
            let currentOrigin = self.captureInputAnalyticsContext(inherited: analyticsContext)
            let presentation = currentOrigin.beginPresentation()
            defer { presentation.end() }
            let excludeResult = inheritedAnalyticsExclusion || currentOrigin.isExcluded || currentOrigin.scope?.isValid != true
            self.interactions.update { current in
                return chatTextInputReplaceSelectedText(current, selectionRange: textRange.min..<textRange.max, text: translated, inheritedAnalyticsExclusion: excludeResult)
            }
        })
    }

    public func inputApplyTransform(_ reason: InputViewTransformReason) {
        
        if !interactions.canTransform || !interactions.canMutateContent {
            return
        }
        switch reason {
        case let .attribute(attribute):
            self.interactions.update({ current in
                return chatTextInputAddFormattingAttribute(current, attribute: attribute)
            })
        case .url:
            let range = self.interactions.presentation.selectionRange
            let textRange = NSMakeRange(range.lowerBound, range.upperBound - range.lowerBound)
            guard textRange.min != textRange.max, let window = _window else {
                return
            }
            
            let text = self.interactions.presentation.inputText.attributedSubstring(from: textRange)
            let inheritedAnalyticsExclusion = ChatTextInputState(attributedText: text, selectionRange: 0..<0).hasExcludedAnalytics
            var link: String?
            text.enumerateAttributes(in: NSMakeRange(0, text.length)) { attributes, _, _ in
                if let linkAttribute = attributes[TextInputAttributes.textUrl] as? TextInputTextUrlAttribute {
                    link = linkAttribute.url
                }
            }

            guard let environment = InputDataUIHooks.shared.loomEnvironment(theme),
                  let modal = LoomScreens.controller(
                      "input.urlformatter",
                      environment: environment,
                      account: nil,
                      state: [
                          "text": .string(text.string),
                          "defaultURL": link.map(Value.string) ?? .null,
                          "hosts": .list(self.interactions.allowedLinkHosts.map(Value.string)),
                      ],
                      onResult: { [weak self] result in
                          guard case let .record(fields) = result, let formattedText = fields["text"]?.asString else { return }
                          let formattedUrl = fields["url"]?.asString
                          self?.interactions.update { current in
                              var current = current
                              if let url = formattedUrl {
                                  current = chatTextInputAddLinkAttribute(current, selectionRange: textRange.min ..< textRange.max, url: url, text: formattedText, inheritedAnalyticsExclusion: inheritedAnalyticsExclusion)
                              } else {
                                  current = chatTextInputClearFormattingAttributes(current, targetKey: TextInputAttributes.textUrl)
                              }
                              return current
                          }
                      }
                  ) as? ModalViewController else { return }
            showModal(with: modal, for: window)
            
        case .date:
            let range = self.interactions.presentation.selectionRange
            let textRange = NSMakeRange(range.lowerBound, range.upperBound - range.lowerBound)
            guard textRange.min != textRange.max, let window = _window, let context = self.context else {
                return
            }

            var existingDate: Int32? = nil
            let text = self.interactions.presentation.inputText.attributedSubstring(from: textRange)
            text.enumerateAttributes(in: NSMakeRange(0, text.length)) { attributes, _, _ in
                if let dateAttr = attributes[TextInputAttributes.formattedDate] as? TextInputTextDateAttribute {
                    existingDate = dateAttr.date
                }
            }

            let defaultDate: Date
            if let existingDate = existingDate {
                defaultDate = Date(timeIntervalSince1970: TimeInterval(existingDate))
            } else {
                defaultDate = Date(timeIntervalSince1970: Date().timeIntervalSince1970 + 60 * 60)
            }
            AppActions.perform(.inputTextViewShowDateSelector, context, (window, defaultDate, { [weak self] date in
                self?.interactions.update { current in
                    return chatTextInputAddDateAttribute(current, selectionRange: textRange.min ..< textRange.max, date: Int32(date.timeIntervalSince1970))
                }
            }))
        case .clear:
            self.interactions.update({ current in
                return chatTextInputClearFormattingAttributes(current)
            })
        case let .toggleQuote(quote, range):
            self.interactions.update({ current in
                return chatTextInputAddQuoteAttribute(current, selectionRange: range.min ..< range.max, collapsed: !quote.collapsed, doNotUpdateSelection: true)
            })
            if let window = self._window {
                showModalText(for: window, text: !quote.collapsed ? L.input.quoteCollapsed : L.input.quoteExpanded)
            }
        }
    }
    
    public func insertText(_ string: NSAttributedString, range: Range<Int>? = nil) {
        let updatedText = self.interactions.insertText(string, selectedRange: range)
        self.interactions.update { _ in
            updatedText
        }
    }
    
    public func scrollToCursor() {
        self.view.scrollToCursor()
    }
    
    public func string() -> String {
        return self.inputTextState.inputText.string
    }
    
    public func highlight(for range: NSRange, whole: Bool) -> NSRect {
        return self.view.highlight(for: range, whole: whole)
    }
    
    public var inputView:NSTextView {
        return self.view.inputView
    }
    
    public var selectedRange: NSRange {
        return self.view.selectedRange
    }
    public var tokens: InputTextTokens? {
        get {
            return self.view.textView.tokens
        }
        set {
            self.view.textView.tokens = newValue
        }
    }
    public var scrollView: ScrollView {
        return self.view
    }
    
    public var max_height: CGFloat {
        return interactions.max_height
    }
    public var min_height: CGFloat {
        return interactions.min_height
    }
    
    public let view: ChatInputTextView
    
    private var passNext: Bool = false
    
    private let presentationDisposable = MetaDisposable()

    public var interactions: TextView_Interactions {
        didSet {
            observeInput()
        }
    }

    private func observeInput() {
        var previous = interactions.presentation
        presentationDisposable.set((interactions.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] current in
            guard let self, current != previous else { return }
            previous = current
            self.passNext = true
            defer { self.passNext = false }
            self.updateInput(current: current)
        }))
    }
    
    public var context: (any AccountContextProtocol)?
    public var knownEmojiFile: ((Int64) -> TelegramMediaFile?)?

    private func withKnownFile(_ attachment: TextInputTextCustomEmojiAttribute) -> TextInputTextCustomEmojiAttribute {
        guard attachment.file == nil, let file = knownEmojiFile?(attachment.fileId) else { return attachment }
        return TextInputTextCustomEmojiAttribute(collectionId: attachment.collectionId, fileId: attachment.fileId, file: file, emoji: attachment.emoji, color: attachment.color)
    }
    public var isSecretChat: Bool = false
    public var analyticsContextProvider: (() -> AnalyticsContext)?

    private func captureInputAnalyticsContext(inherited: AnalyticsContext? = nil) -> AnalyticsContext {
        guard let context, !isSecretChat, !ChatTextInputState(attributedText: interactions.presentation.inputText, selectionRange: 0..<0).hasExcludedAnalytics else {
            return Analytics.shared.unresolvedContext()
        }
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContextProvider?() ?? Analytics.shared.unresolvedContext())
        guard let inherited else { return current }
        guard !current.isExcluded, current.scope?.isValid == true else { return Analytics.shared.unresolvedContext() }
        return Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited)
    }

    public required init(frame frameRect: NSRect, interactions: TextView_Interactions) {
        self.view = ChatInputTextView(frame: frameRect.size.bounds)
        self.interactions = interactions
        super.init(frame: frameRect)
        observeInput()
        addSubview(view)
        view.delegate = self
        
        self.view.emojiViewProvider = { [weak self] attachment, size, theme in
            guard let self, let context = self.context else { return nil }
            let rect = size.bounds.insetBy(dx: -1.5, dy: -1.5)
            let view = InputAnimatedEmojiAttach(frame: rect)
            view.set(self.withKnownFile(attachment), size: rect.size, context: context, textColor: theme.textColor, playPolicy: self.interactions.emojiPlayPolicy)
            return view
        }
    }
    
    public func updatePlayPolicy(_ playPolicy: LottiePlayPolicy) {
        for emoji in emojis {
            emoji.updatePlayPolicy(playPolicy)
        }
    }
    
    public var emojis:[InputAnimatedEmojiAttach] {
        return view.emojis.compactMap { $0 as? InputAnimatedEmojiAttach }
    }
    
    
    public override func layout() {
        super.layout()
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public required convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, interactions: .init())
    }
    
    public func set(_ input: ChatTextInputState) {
        if passNext {
            return
        }
        let inputState = input.textInputState()
        if self.interactions.presentation != inputState {
            self.interactions.setPresentation(inputState, animated: true)
        }
    }
    
    private func updateInput(current: Updated_ChatTextInputState, notifyInputChange: Bool = true) {
        
        self.updatingInputState = true
        

        
        let attributedText = textAttributedStringForStateText(current.inputText, fontSize: inputTheme.fontSize, textColor: inputTheme.textColor, accentTextColor: inputTheme.accentColor, writingDirection: nil, spoilersRevealed: revealSpoilers, availableEmojis: Set())
        
        
        let textViewAttributed = textAttributedStringForStateText(view.attributedText.copy() as! NSAttributedString, fontSize: inputTheme.fontSize, textColor: inputTheme.textColor, accentTextColor: inputTheme.accentColor, writingDirection: nil, spoilersRevealed: revealSpoilers, availableEmojis: Set())


        
        let selectionRange = NSMakeRange(current.selectionRange.lowerBound, current.selectionRange.count)

        if attributedText.string != textViewAttributed.string || chatTextAttributes(from: attributedText) != chatTextAttributes(from: textViewAttributed) {
            let undoItem = InputViewUndoItem(was: textViewAttributed, be: attributedText, wasRange: self.view.selectedRange, beRange: selectionRange)
            self.view.addUndoItem(undoItem)
            if attributedText.length == 0 {
                self.view.removeAllUndoActions()
            }
        }
        
        refreshInputView()

        
        if notifyInputChange {
            self.interactions.inputDidUpdate(current)
        }
        self.updatingInputState = false

    }
    
    public var textAnchorHeight: CGFloat? {
        get { view.textAnchorHeight }
        set { view.textAnchorHeight = newValue }
    }

    public var animatesTextPlacement: Bool {
        get { view.animatesTextPlacement }
        set { view.animatesTextPlacement = newValue }
    }

    public func updateLayout(size: NSSize, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: self.view, frame: size.bounds)
        self.view.updateLayout(size: size, textHeight: textHeight, transition: transition)
    }
    
    public func height(for width: CGFloat) -> CGFloat {
        return self.view.textHeightForWidth(width)
    }

    public func numberOfLines(for width: CGFloat) -> Int {
        return self.view.numberOfLines(forWidth: width)
    }

    public func setToEnd() {
        self.interactions.update({ current in
            var current = current
            current.selectionRange = current.inputText.length ..< current.inputText.length
            return current
        })
    }
    
    public func selectAll() {
        self.interactions.update({ current in
            var current = current
            current.selectionRange = 0 ..< current.inputText.length
            return current
        })
    }
    
    public func makeFirstResponder() {
        self.window?.makeFirstResponder(self.inputView)
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        self.inputTheme = theme.inputTheme
    }

    deinit {
        presentationDisposable.dispose()
        delayDisposable.dispose()
    }
}
