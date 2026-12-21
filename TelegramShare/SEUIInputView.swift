import Cocoa
import LoomAppKit; import FoundationUtils; import TelegramThemeShare
import InputView
import ColorPalette
import SwiftSignalKit
import ObjcUtils

final class SE_TextView_Interactions {
    private(set) var presentation: Updated_ChatTextInputState
    private let presentationPromise: ValuePromise<Updated_ChatTextInputState>

    var presentationUpdates: Signal<Updated_ChatTextInputState, NoError> {
        presentationPromise.get()
    }
    
    var max_height: CGFloat = 50
    var min_height: CGFloat = 50
    var inputIsEnabled: Bool = true
    var canTransform: Bool = true
    var simpleTransform: Bool = false

    init(presentation: Updated_ChatTextInputState = .init()) {
        self.presentation = presentation
        self.presentationPromise = ValuePromise(presentation, ignoreRepeated: true)
    }
    
    func update(_ f:(Updated_ChatTextInputState)->Updated_ChatTextInputState)->Void {
        let oldValue = self.presentation
        let presentation = f(oldValue)
        self.presentation = presentation
        if oldValue != presentation {
            presentationPromise.set(presentation)
        }
    }
    
    var inputDidUpdate:((Updated_ChatTextInputState)->Void) = { _ in }
    var processEnter:(NSEvent)->Bool = { event in return isEnterAccessObjc(event, false) }
    var processPaste:(PlatformPasteboard)->Bool = { _ in return false }
    var processAttriburedCopy: (NSAttributedString) -> Bool = { _ in return false }
    var responderDidUpdate:()->Void = { }
    
    var filterEvent: (NSEvent)->Bool = { _ in return true }
}


final class SE_UITextView : View, ChatInputTextViewDelegate {
    func inputViewIsEnabled(_ event: NSEvent) -> Bool {
        return interactions.filterEvent(event) && interactions.inputIsEnabled
    }
    
    func inputViewProcessEnter(_ theEvent: NSEvent) -> Bool {
        return interactions.processEnter(theEvent)
    }
    
    func inputViewMaybeClosed() -> Bool {
        return false
    }
    func inputViewProcessPastepoard(_ pboard: PlatformPasteboard) -> Bool {
        return self.interactions.processPaste(pboard)
    }
    func inputViewCopyAttributedString(_ attributedString: NSAttributedString) -> Bool {
        return self.interactions.processAttriburedCopy(attributedString)
    }
    
    func inputViewResponderDidUpdate() {
        self.interactions.responderDidUpdate()
    }
    
    var inputTheme: InputViewTheme = theme.inputTheme {
        didSet {
            let placeholder = self.placeholder
            self.placeholder = placeholder
            self.view.theme = inputTheme
            self.chatInputTextViewDidUpdateText()
        }
    }
    var placeholderFontSize: CGFloat? = nil
    var placeholder: String = "" {
        didSet {
            self.view.placeholderString = .init(placeholder, font: .normal(placeholderFontSize ?? inputTheme.fontSize), color: inputTheme.grayTextColor)
        }
    }
    
    private var revealSpoilers: Bool = false {
        didSet {
            self.updateInput(current: self.interactions.presentation, notifyInputChange: false)
        }
    }
    
    private let delayDisposable = MetaDisposable()
    
    private var updatingInputState: Bool = false
    
    func chatInputTextViewDidUpdateText() {
        refreshInputView()
        
        let inputTextState = self.inputTextState
     
        self.interactions.update { _ in
            return inputTextState
        }
    }
    
    var inputTextState: Updated_ChatTextInputState {
        let selectionRange: Range<Int> = view.selectedRange.location ..< (view.selectedRange.location + view.selectedRange.length)
        return Updated_ChatTextInputState(storage: view.attributedText, selectionRange: selectionRange)
    }

    private func refreshInputView() {
        refreshTextInputAttributes(self.view.textView, theme: inputTheme, spoilersRevealed: revealSpoilers, availableEmojis: Set())
       // refreshChatTextInputTypingAttributes(self.view.textView, theme: inputTheme)
    }
    
    func chatInputTextViewDidChangeSelection(dueToEditing: Bool) {
        if !dueToEditing && !self.updatingInputState {
            refreshInputView()
            let inputTextState = self.inputTextState
            interactions.update { _ in
                inputTextState
            }
        }

    }
    
    func chatInputTextViewDidBeginEditing() {
        
    }
    
    func chatInputTextViewDidFinishEditing() {
        
    }
    
    func chatInputTextView(shouldChangeTextIn _: NSRange, replacementText _: String) -> Bool {
        return true
    }
    
    func inputTextCanTransform() -> Bool {
        return interactions.canTransform
    }
    
    func inputTextSimpleTransform() -> Bool {
        return interactions.simpleTransform
    }
    
    func inputViewRevealSpoilers() {
        self.revealSpoilers = true
        delayDisposable.set((Signal<NoValue, NoError>.complete() |> delay(5.0, queue: .mainQueue())).start(completed: { [weak self] in
            self?.revealSpoilers = false
        }))
    }
    
    func inputApplyTransform(_ reason: InputViewTransformReason) {
        
        if !interactions.canTransform {
            return
        }
        switch reason {
        case let .attribute(attribute):
            self.interactions.update({ current in
                return chatTextInputAddFormattingAttribute(current, style: attribute)
            })
        case .clear:
            self.interactions.update({ current in
                return chatTextInputClearFormattingAttributes(current)
            })
        case let .toggleQuote(quote, range):
            self.interactions.update({ current in
                return chatTextInputAddQuoteAttribute(current, selectionRange: range.min ..< range.max, collapsed: !quote.collapsed, doNotUpdateSelection: true)
            })
            if let window = self._window {
                SEModalToast.show(for: window, text: !quote.collapsed ? L.input.quoteCollapsed : L.input.quoteExpanded)
            }
        default:
            break
        }
    }
    
    var scrollView: NSScrollView {
        return self.view.scrollView
    }
    
    var max_height: CGFloat {
        return interactions.max_height
    }
    var min_height: CGFloat {
        return interactions.min_height
    }
    
    let view: ChatInputTextView
    
    private let presentationDisposable = MetaDisposable()

    var interactions: SE_TextView_Interactions {
        didSet {
            observeInput()
        }
    }

    private func observeInput() {
        var previous = interactions.presentation
        presentationDisposable.set((interactions.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] current in
            guard let self, current != previous else { return }
            previous = current
            self.updateInput(current: current)
        }))
    }
    
    required init(frame frameRect: NSRect, interactions: SE_TextView_Interactions) {
        self.view = ChatInputTextView(frame: frameRect.size.bounds)
        self.interactions = interactions
        super.init(frame: frameRect)
        observeInput()
        addSubview(scrollView)
        view.delegate = self
    }
    
    override func layout() {
        super.layout()
        layoutText(transition: .immediate)
    }

    func layoutText(transition: ContainedViewLayoutTransition) {
        let size = NSMakeSize(max(1, bounds.width), bounds.height)
        updateLayout(size: size, textHeight: height(for: size.width), transition: transition)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    required convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, interactions: .init())
    }
    
    private func updateInput(current: Updated_ChatTextInputState, notifyInputChange: Bool = true) {
        
        self.updatingInputState = true
        

        
        let attributedText = current.storageText(fontSize: inputTheme.fontSize, textColor: inputTheme.textColor, accentTextColor: inputTheme.accentColor, spoilersRevealed: revealSpoilers)
        
        
        let textViewAttributed = textAttributedStringForStateText(view.attributedText.copy() as! NSAttributedString, fontSize: inputTheme.fontSize, textColor: inputTheme.textColor, accentTextColor: inputTheme.accentColor, writingDirection: nil, spoilersRevealed: revealSpoilers, availableEmojis: Set())


        
        let selectionRange = NSMakeRange(current.selectionRange.lowerBound, current.selectionRange.count)

        let live = Updated_ChatTextInputState(storage: view.attributedText)
        if current.string != live.string || current.attributes != live.attributes {
            let undoItem = InputViewUndoItem(was: textViewAttributed, be: attributedText, wasRange: self.view.selectedRange, beRange: selectionRange)
            self.view.addUndoItem(undoItem)
        }
        
        refreshInputView()

        
        if notifyInputChange {
            self.interactions.inputDidUpdate(current)
        }
        self.updatingInputState = false

    }
    
    func updateLayout(size: NSSize, textHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: scrollView, frame: size.bounds)
        self.view.updateLayout(size: size, textHeight: textHeight, transition: transition)
    }
    
    func height(for width: CGFloat) -> CGFloat {
        return self.view.textHeightForWidth(width)
    }
    
    override func applyAppearance(_ theme: AnyObject) {
        super.applyAppearance(theme)
        if let theme = theme as? PresentationTheme { self.inputTheme = theme.inputTheme }
    }
    
    deinit {
        presentationDisposable.dispose()
        delayDisposable.dispose()
    }
}
