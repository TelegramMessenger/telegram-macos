import OnDeviceSpeech
import AppAnalytics
import Foundation
import FoundationUtils
import InputView
import ColorPalette
import SwiftSignalKit
import LottiePlayer
import TelegramCore
import Postbox
import InAppSettings
import TelegramUtils
import TelegramContext
import InlineStickerLayer
import TelegramTheme; import PlatformServices
import InputDataUI; import FeatureNavigation
import LoomCore
import LoomUI

public final class InputAnimatedEmojiAttach: InputEmojiLayerAttachment {
    public let attachmentLayer = SimpleLayer()
    public let renderSize: CGSize
    public var fileId: Int64 { attachment.fileId }

    private let attachment: TextInputTextCustomEmojiAttribute
    private let context: any AccountContextProtocol
    private let textColor: PlatformColor
    private weak var hostView: PlatformHost? { didSet { media?.superview = hostView } }
    private var media: InlineStickerItemLayer?

    init(attachment: TextInputTextCustomEmojiAttribute, size: CGSize, context: any AccountContextProtocol, textColor: PlatformColor, playPolicy: LottiePlayPolicy) {
        self.attachment = attachment
        self.renderSize = size
        self.context = context
        self.textColor = textColor
        attachmentLayer.masksToBounds = false
        updatePlayPolicy(playPolicy)
    }

    public func hosted(in view: LoomView?) {
        hostView = view
        if view != nil { media?.isPlayable = !isLite(.emoji) }
    }

    public func setRenderFrame(_ frame: CGRect) {
        media?.frame = frame
    }

    public func updatePlayPolicy(_ playPolicy: LottiePlayPolicy) {
        let previousFrame = media?.frame
        media?.removeFromSuperlayer()
        let media = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                           emoji: .init(fileId: fileId, file: attachment.file, emoji: ""),
                                           size: renderSize, playPolicy: playPolicy, textColor: textColor)
        media.superview = hostView
        media.isPlayable = hostView != nil && !isLite(.emoji)
        if let previousFrame { media.frame = previousFrame }
        attachmentLayer.addSublayer(media)
        self.media = media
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
    
    public func update(animated _: Bool = true, _ f:(Updated_ChatTextInputState)->Updated_ChatTextInputState)->Void {
        guard canMutateContent else { return }
        setPresentation(f(presentation))
    }

    fileprivate func setPresentation(_ presentation: Updated_ChatTextInputState) {
        let oldValue = self.presentation
        self.presentation = presentation
        if oldValue != presentation {
            presentationPromise.set(presentation)
        }
    }
    
    public func insertText(_ text: Updated_ChatTextInputState, selectedRange: Range<Int>? = nil) -> Updated_ChatTextInputState {
        guard canMutateContent else { return presentation }
        return presentation.replacingSelection(with: text, range: selectedRange)
    }
    
    public var inputDidUpdate:((Updated_ChatTextInputState)->Void) = { _ in }
    public var processEnter:(PlatformInputEvent)->Bool = { event in return FastSettings.checkSendingAbility(for: event) }
    public var processPaste: ((PlatformPasteboard) -> Bool)?
    public var processAttriburedCopy: (NSAttributedString) -> Bool = { _ in return false }
    public var responderDidUpdate:()->Void = { }
    
    var filterCharacters: (String?) -> Bool = { _ in true }
    public var filterEvent: (PlatformInputEvent) -> Bool = { _ in return true }
}


public final class InputEditingSession: ChatInputTextViewDelegate {
    weak var richInputControl: LoomRichInputControl?
    private static let loomSurfaceDocument = try? LoomScreenSource.bundled(id: "input.rich.surface", bundle: .module).bundledDocument()

    public func makeLoomSurface(nativeControl: (any LoomNativeControl)? = nil, document: Document? = nil) -> LoomView? {
        makeLoomSurface(nativeControl: nativeControl, document: document, frame: scrollView.frame, masksToBounds: true, images: nil)
    }

    func makeLoomSurface(images: LoomImageSource, masksToBounds: Bool) -> LoomView? {
        makeLoomSurface(nativeControl: nil, document: nil, frame: scrollView.frame, masksToBounds: masksToBounds, images: images)
    }

    private func makeLoomSurface(nativeControl: (any LoomNativeControl)?, document: Document?, frame: NSRect, masksToBounds: Bool, images: LoomImageSource?) -> LoomView? {
        guard let document = document ?? Self.loomSurfaceDocument else { return nil }
        let editor = scrollView
        let control = nativeControl ?? LoomPlatformInput(editor)
        var surfaceTheme = LoomTheme.light
        if images != nil { surfaceTheme.imageScale = System.backingScale }
        let surface = LoomView(document: document, theme: surfaceTheme, initialState: [
            "editorSize": [.double(Double(editor.frame.width)), .double(Double(editor.frame.height))],
        ], frame: frame, images: images, media: { _, _ in control }, trust: .app, rendersInitially: false)
        surface.backgroundToken = "clear"
        surface.acceptsFocus = false
        surface.usesAppKitAccessibility = true
        surface.structuralAnimation = 0
        surface.layer?.masksToBounds = masksToBounds
        if #available(macOS 14.0, *) { surface.clipsToBounds = false }
        surface.updateNow()
        return surface
    }

    private var inputWindow: HandlerWindow? { scrollView.window as? HandlerWindow }

    public var allowsContentMutation: (() -> Bool)? {
        get { interactions.allowsContentMutation }
        set {
            interactions.allowsContentMutation = newValue
            view.textView.allowsHistoryChanges = newValue
        }
    }

    public func inputViewIsEnabled(_ event: PlatformInputEvent) -> Bool {
        guard interactions.canMutateContent, interactions.filterEvent(event), interactions.inputIsEnabled else { return false }
        switch event.keyPress.flatMap(LoomKeyNames.navigation) {
        case "return": return interactions.filterCharacters("\r")
        case "space": return interactions.filterCharacters(" ")
        case nil: return event.modifiers.contains(.command) || interactions.filterCharacters(event.characters ?? "")
        default: return true
        }
    }

    public func inputViewProcessFormat(_ event: PlatformInputEvent) -> Bool {
        let commands = KeyboardShortcut(event: event).map(Shortcuts.shared.commands)?.filter { $0.hasPrefix("markdown_") } ?? []
        guard let command = commands.first else { return false }
        if let action = view.editorMenu([])?.formats?.children.first(where: { $0.command == command })?.action { view.performEditorAction(action) }
        return true
    }

    func allowsInput(_ characters: String?) -> Bool {
        interactions.canMutateContent && interactions.inputIsEnabled && interactions.filterCharacters(characters)
    }
    
    public func inputViewProcessEnter(_ theEvent: PlatformInputEvent) -> Bool { interactions.processEnter(theEvent) }
    public func inputViewMaybeClosed() -> Bool { false }
    public var acceptsPastedImages: Bool { interactions.processPaste != nil }
    public func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool { interactions.processPaste?(pboard) ?? richInputControl?.pasteReaction(pboard) ?? false }
    public func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool { interactions.processAttriburedCopy(attributedString) }
    public func inputViewResponderDidUpdate() { interactions.responderDidUpdate() }

    public func applyInputTheme(_ palette: LoomTheme, fontSize: CGFloat? = nil) {
        let base = theme.inputTheme
        func resolve(_ token: String, _ fallback: PlatformColor) -> PlatformColor {
            palette.colorOrNil(.token(token)).map { PlatformColor($0) } ?? fallback
        }
        let next = InputViewTheme(
            quote: base.quote,
            indicatorColor: resolve("fieldCaret", base.indicatorColor),
            backgroundColor: resolve("fieldSurface", base.backgroundColor),
            selectingColor: resolve("fieldSelection", base.selectingColor),
            textColor: resolve("fieldText", base.textColor),
            accentColor: resolve("fieldLink", base.accentColor),
            grayTextColor: resolve("fieldPlaceholder", base.grayTextColor),
            fontSize: fontSize ?? base.fontSize
        )
        if !inputTheme.isValueEqual(to: next) { inputTheme = next }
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
            self.view.placeholderString = LoomCoreTextBackend.Label(placeholder, font: .normal(placeholderFontSize ?? inputTheme.fontSize), color: inputTheme.grayTextColor.cgColor)
            self.inputView.setAccessibilityLabel(placeholder.isEmpty ? nil : placeholder)
        }
    }
    public var placeholderMaxLines: Int32 {
        get { return self.view.placeholderMaxLines }
        set { self.view.placeholderMaxLines = newValue }
    }
    
    private var revealSpoilers: Bool = false {
        didSet {
            self.updateInput(current: self.interactions.presentation, reason: .spoilers)
        }
    }
    
    private let delayDisposable = MetaDisposable()
    
    private var updatingInputState: Bool = false
    
    public var isEmpty: Bool {
        return self.inputView.string.isEmpty
    }
    
    public func chatInputTextViewDidUpdateText() {
        refreshInputView()
        publishInput()
    }

    private func publishInput() {
        let state = inputTextState
        let previous = publishingInput
        publishingInput = state
        defer { publishingInput = previous }
        interactions.update { _ in state }
    }
    
    public var inputTextState: Updated_ChatTextInputState {
        let selectionRange: Range<Int> = view.selectedRange.location ..< (view.selectedRange.location + view.selectedRange.length)
        return Updated_ChatTextInputState(storage: view.attributedText, selectionRange: selectionRange)
    }

    private func refreshInputView() {
        refreshTextInputAttributes(self.view.textView, theme: inputTheme, spoilersRevealed: revealSpoilers)
    }
    
    public func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {
        if !dueToEditing && !self.updatingInputState {
            refreshInputView()
            publishInput()
        }

    }
    
    public func chatInputTextViewDidBeginEditing() {}
    public func chatInputTextViewDidFinishEditing() {}
    public func chatInputTextView(shouldChangeTextIn _: NSRange, replacementText text: String) -> Bool { allowsInput(text) }
    public func inputTextCanTransform() -> Bool { interactions.canTransform }
    public func inputTextSimpleTransform() -> Bool { interactions.simpleTransform }

    public func inputViewRevealSpoilers() {
        self.revealSpoilers = true
        delayDisposable.set((Signal<NoValue, NoError>.complete() |> delay(5.0, queue: .mainQueue())).start(completed: { [weak self] in
            self?.revealSpoilers = false
        }))
    }

    public func inputTextCanTranslate() -> Bool {
        guard let context = self.context, !isSecretChat else { return false }
        let translateConfig = AppConfigTranslateState(rawValue: context.appConfiguration.getStringValue("translations_manual_enabled", orElse: "enabled")) ?? .disabled
        return translateConfig.canTranslate
    }

    public func inputTextTranslateLockIcon() -> LoomImage? {
        guard let context = self.context else { return nil }
        if context.isPremium {
            return nil
        }
        return themeImage(.iconPremiumLock)
    }

    public func inputTextShowMenu(_ items: [PlatformTextMenuItem], commands: [PlatformTextCommand], event: PlatformInputEvent) -> Bool {
        guard let editor = view.editorMount.view as? LoomView else { return false }
        func row(_ item: PlatformTextMenuItem) -> ContextMenuItem {
            guard !item.isSeparator else { return ContextMenuItem.separator() }
            let row = ContextMenuItem(item.title, handler: item.action.map { action in { [weak self] in self?.view.performEditorAction(action) } }, state: item.isChecked == true ? .on : nil)
            row.templateImage = item.icon as? LoomImage
            guard !item.children.isEmpty else { return row }
            let menu = LoomMenuHost()
            menu.items = item.children.map(row(_:))
            row.documentSubmenu = menu
            return row
        }
        func title(_ kind: PlatformTextCommand.Kind) -> String {
            switch kind {
            case let .correction(word): return word
            case .ignoreSpelling: return L.richTextEditor.menuIgnoreSpelling
            case .learnSpelling: return L.richTextEditor.menuLearnSpelling
            case .cut: return L.richTextEditor.menuCut
            case .copy: return L.richTextEditor.menuCopy
            case .paste: return L.richTextEditor.menuPaste
            case .selectAll: return L.richTextEditor.menuSelectAll
            case .checkSpelling: return L.generalSettings.spellingCheckWhileTyping
            }
        }
        let edits = commands.flatMap { command -> [ContextMenuItem] in
            let row = ContextMenuItem(title(command.kind), handler: command.perform, state: command.kind == .checkSpelling(isOn: true) ? .on : nil)
            switch command.kind {
            case .ignoreSpelling, .checkSpelling: return [ContextMenuItem.separator(), row]
            case .learnSpelling: return [row, ContextMenuItem.separator()]
            default: return [row]
            }
        }
        editor.showMenu(edits + items.flatMap { [ContextMenuItem.separator(), row($0)] }, event: event)
        return true
    }

    public func inputTextTranslateSelected() {
        guard let context = self.context, let window = inputWindow else { return }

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

        let selected = self.interactions.presentation.fragment(in: range)
        let selectedText = selected.string
        let selectedDraft = selected.textInputState()

        let inheritedAnalyticsExclusion = selectedDraft.hasExcludedAnalytics

        let language = Translate.detectLanguage(for: selectedText)

        InputTextViewAppActions.showTranslateObserved(context, window, language, selectedDraft, analyticsContext: analyticsContext, onUse: { [weak self] translated in
            guard let self else { return }
            let currentOrigin = self.captureInputAnalyticsContext(inherited: analyticsContext)
            let presentation = currentOrigin.beginPresentation()
            defer { presentation.end() }
            let excludeResult = inheritedAnalyticsExclusion || currentOrigin.isExcluded || currentOrigin.scope?.isValid != true
            self.interactions.update { current in
                return chatTextInputReplaceSelectedText(current, selectionRange: textRange.min..<textRange.max, text: translated.textInputState(), inheritedAnalyticsExclusion: excludeResult)
            }
        })
    }

    public func inputApplyTransform(_ reason: InputViewTransformReason) {
        
        if !interactions.canTransform || !interactions.canMutateContent {
            return
        }
        publishInput()
        switch reason {
        case let .attribute(attribute):
            self.interactions.update({ current in
                return chatTextInputAddFormattingAttribute(current, style: attribute)
            })
        case .url:
            let range = self.interactions.presentation.selectionRange
            let textRange = NSMakeRange(range.lowerBound, range.upperBound - range.lowerBound)
            guard textRange.min != textRange.max, let window = inputWindow else {
                return
            }
            
            let text = self.interactions.presentation.fragment(in: range)
            let inheritedAnalyticsExclusion = text.hasExcludedAnalytics
            let link = text.attributes.compactMap { attribute -> (Int, String)? in
                if case let .url(range, url) = attribute { return (range.lowerBound, url) }
                return nil
            }.max { $0.0 < $1.0 }?.1

            guard let environment = InputDataUIHooks.loomEnvironment(theme),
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
                                  current = chatTextInputClearFormattingAttributes(current, style: .url)
                              }
                              return current
                          }
                      }
                  ) as? ModalPresentable else { return }
            LoomScreens.present(modal, for: window)
            
        case .date:
            let range = self.interactions.presentation.selectionRange
            let textRange = NSMakeRange(range.lowerBound, range.upperBound - range.lowerBound)
            guard textRange.min != textRange.max, let window = inputWindow, let context = self.context else {
                return
            }

            let existingDate = self.interactions.presentation.fragment(in: range).attributes.compactMap { attribute -> (Int, Int32)? in
                if case let .date(range, date, _) = attribute { return (range.lowerBound, date) }
                return nil
            }.max { $0.0 < $1.0 }?.1

            let defaultDate: Date
            if let existingDate = existingDate {
                defaultDate = Date(timeIntervalSince1970: TimeInterval(existingDate))
            } else {
                defaultDate = Date(timeIntervalSince1970: Date().timeIntervalSince1970 + 60 * 60)
            }
            presentDateSelector(context: context, window: window, defaultDate: defaultDate, request: .date(title: L.edit.postSuggestionDateTitle, doneTitle: L.modal.done), selectedAt: { [weak self] date, _ in
                self?.interactions.update { current in
                    return chatTextInputAddDateAttribute(current, selectionRange: textRange.min ..< textRange.max, date: Int32(date.timeIntervalSince1970))
                }
            })
        case .clear:
            self.interactions.update({ current in
                return chatTextInputClearFormattingAttributes(current)
            })
        case let .toggleQuote(quote, range):
            self.interactions.update({ current in
                return chatTextInputAddQuoteAttribute(current, selectionRange: range.min ..< range.max, collapsed: !quote.collapsed, doNotUpdateSelection: true)
            })
            if let window = inputWindow {
                LoomAppUI.toast(!quote.collapsed ? L.input.quoteCollapsed : L.input.quoteExpanded, for: window)
            }
        }
    }
    
    public func insertText(_ string: Updated_ChatTextInputState, range: Range<Int>? = nil) {
        if range == nil { publishInput() }
        let updatedText = self.interactions.insertText(string, selectedRange: range)
        self.interactions.update { _ in
            updatedText
        }
    }
    
    public func scrollToCursor() { view.scrollToCursor() }
    public func string() -> String { inputView.string }
    public func highlight(for range: NSRange) -> NSRect { view.highlight(for: range) }
    public var inputView: PlatformTextEditor { view.inputView }
    public var selectedRange: NSRange { view.selectedRange }
    public var tokens: InputTextTokens? {
        get { view.tokens }
        set { view.tokens = newValue }
    }
    public var scrollView: LoomView { view.scrollView }
    public var max_height: CGFloat { interactions.max_height }
    public var min_height: CGFloat { interactions.min_height }

    public let view: ChatInputTextView
    
    private var passNext: Bool = false
    private var correction: ChatTextInputState?
    private let presentationDisposable = MetaDisposable()

    public var interactions: TextView_Interactions {
        didSet {
            if oldValue !== interactions {
                observeInput()
            }
        }
    }

    private func observeInput() {
        var previous = interactions.presentation
        if !previous.string.isEmpty || !isEmpty {
            updateInput(current: previous, reason: .attachment)
        }
        view.removeAllUndoActions()
        presentationDisposable.set((interactions.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] current in
            guard let self, current != previous else { return }
            previous = current
            self.passNext = true
            self.updateInput(current: current, reason: .presentation)
            self.passNext = false
            if let next = self.correction.take(), !self.hasMarkedText {
                let caret = max(0, next.inputText.utf16.count - self.view.attributedText.length + NSMaxRange(self.view.selectedRange))
                self.set(ChatTextInputState(inputText: next.inputText, selectionRange: caret ..< caret, attributes: next.attributes))
            }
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
    private var publishingInput: Updated_ChatTextInputState?

    private func captureInputAnalyticsContext(inherited: AnalyticsContext? = nil) -> AnalyticsContext {
        guard let context, !isSecretChat, !interactions.presentation.hasExcludedAnalytics else {
            return Analytics.shared.unresolvedContext()
        }
        let current = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: analyticsContextProvider?() ?? Analytics.shared.unresolvedContext())
        guard let inherited else { return current }
        guard !current.isExcluded, current.scope?.isValid == true else { return Analytics.shared.unresolvedContext() }
        return Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited)
    }

    public init(size: NSSize, interactions: TextView_Interactions = .init(), view reused: ChatInputTextView? = nil) {
        self.view = reused ?? ChatInputTextView(frame: size.bounds)
        self.interactions = interactions
        view.delegate = self

        self.view.emojiLayerProvider = { [weak self] attachment, size, theme in
            guard let self, let context = self.context else { return nil }
            return InputAnimatedEmojiAttach(attachment: self.withKnownFile(attachment), size: size, context: context,
                                            textColor: theme.textColor, playPolicy: self.interactions.emojiPlayPolicy)
        }
        observeInput()
    }
    
    public func updatePlayPolicy(_ playPolicy: LottiePlayPolicy) {
        for emoji in emojis {
            emoji.updatePlayPolicy(playPolicy)
        }
    }
    
    public var emojis:[InputAnimatedEmojiAttach] {
        return view.emojiAttachments.compactMap { $0 as? InputAnimatedEmojiAttach }
    }
    
    
    public func set(_ input: ChatTextInputState, correcting: Bool = false) {
        if passNext {
            if correcting { correction = input }
            return
        }
        let inputState = input.textInputState()
        if self.interactions.presentation != inputState {
            self.interactions.setPresentation(inputState)
        }
    }
    
    private enum InputUpdateReason {
        case attachment
        case presentation
        case spoilers
    }

    private func updateInput(current: Updated_ChatTextInputState, reason: InputUpdateReason) {
        let wasUpdating = self.updatingInputState
        self.updatingInputState = true
        defer { self.updatingInputState = wasUpdating }

        if reason == .presentation, let publishingInput, publishingInput == current {
            self.interactions.inputDidUpdate(current)
            return
        }

        applyDraft(current, updateSelection: reason != .spoilers)
        refreshInputView()
        if reason == .presentation {
            self.interactions.inputDidUpdate(current)
        }
    }

    private func applyDraft(_ current: Updated_ChatTextInputState, updateSelection: Bool) {
        let live = view.attributedText
        let selection = NSRange(current.selectionRange.clamped(to: 0 ..< live.length))
        let sameText = current.string.utf16.elementsEqual(live.string.utf16)
        let liveAttributes = Updated_ChatTextInputState(storage: live, selectionRange: current.selectionRange).attributes
        if !sameText || current.attributes != liveAttributes {
            let attributedText = current.storageText(fontSize: inputTheme.fontSize, textColor: inputTheme.textColor, accentTextColor: inputTheme.accentColor, spoilersRevealed: revealSpoilers, reusing: live)
            view.replaceContent(attributedText, selectedRange: NSRange(current.selectionRange.clamped(to: 0 ..< attributedText.length)))
            if attributedText.length == 0 {
                view.removeAllUndoActions()
            }
            return
        }
        if updateSelection && !inputView.hasMarkedText() {
            view.selectedRange = selection
        }
    }
    
    public var textAnchorHeight: CGFloat? {
        get { view.textAnchorHeight }
        set { view.textAnchorHeight = newValue }
    }

    public var animatesTextPlacement: Bool {
        get { view.animatesTextPlacement }
        set { view.animatesTextPlacement = newValue }
    }

    public func updateLayout(frame: NSRect, textHeight: CGFloat, curve: LoomCurve? = nil) {
        LoomViewSlot(scrollView).move(to: frame, curve: curve)
        view.updateLayout(size: frame.size, textHeight: textHeight, curve: curve)
    }
    
    public func height(for width: CGFloat) -> CGFloat {
        return self.view.textHeightForWidth(width)
    }

    public func setToEnd() {
        self.interactions.update({ current in
            var current = current
            current.selectionRange = current.length ..< current.length
            return current
        })
    }
    
    public func selectAll() {
        self.interactions.update({ current in
            var current = current
            current.selectionRange = 0 ..< current.length
            return current
        })
    }
    
    public func makeFirstResponder() {
        focus()
    }

    public var responder: LoomFocusTarget { view.editorResponder }

    public var layout: PlatformTextLayout { inputView.layout }

    public var editorWindow: LoomHostWindow? { view.editorMount.view.window }

    @discardableResult
    public func focus() -> Bool {
        let editor = view.editorMount.view
        return editor.window?.makeFirstResponder(editor) ?? false
    }

    public var isEditable: Bool {
        get { inputView.isEditable }
        set { inputView.isEditable = newValue }
    }

    public var hasMarkedText: Bool { inputView.hasMarkedText() }

    public func setMarkedText(_ text: String, selectedRange: NSRange, replacementRange: NSRange) {
        inputView.setMarkedText(text, selectedRange: selectedRange, replacementRange: replacementRange)
    }

    public func unmarkText() {
        inputView.unmarkText()
    }

    public var editorString: String { inputView.string }


    public var textStorage: NSMutableAttributedString { layout.text }

    public func select(_ range: NSRange) {
        inputView.setSelectedRange(range)
    }

    public func reveal(_ range: NSRange) {
        view.reveal(range)
    }

    public func typeText(_ text: String) {
        inputView.insertText(text, replacementRange: inputView.selectedRange())
    }

    public func setEditorAccessibilityLabel(_ label: String?) {
        inputView.setAccessibilityLabel(label)
    }

    public var visibleEditorRect: NSRect { view.editorMount.view.visibleRect }

    public func windowPoint(fromEditor point: NSPoint) -> NSPoint {
        view.editorMount.view.convert(point, to: nil)
    }

    public func windowRect(fromEditor rect: NSRect) -> NSRect {
        view.editorMount.view.convert(rect, to: nil)
    }

    deinit {
        presentationDisposable.dispose()
        delayDisposable.dispose()
    }
}
