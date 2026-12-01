import Cocoa
import SwiftSignalKit
import AppKit
import ColorPalette

private final class ProgressModalView : NSVisualEffectView {
    private let progressView = ProgressIndicator(frame: NSMakeRect(0, 0, 32, 32))
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.cornerRadius = 20
        self.autoresizingMask = []
        self.autoresizesSubviews = false
        self.addSubview(self.progressView)
        self.material = presentation.colors.isDark ? .dark : .light
        self.blendingMode = .withinWindow
        self.state = .active
    }
    
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(NSMakeSize(80, 80))
    }
    
    required convenience init?(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        self.progressView.center()
        self.center()
    }
}

class ProgressModalController: ModalViewController {

    private var progressView:ProgressIndicator?
    override var background: NSColor {
        return .clear
    }
    
    override var contentBelowBackground: Bool {
        return true
    }
    
    override func becomeFirstResponder() -> Bool? {
        return nil
    }
    
    override func close(animationType: ModalAnimationCloseBehaviour = .common) {
        super.close(animationType: animationType)
        disposable.dispose()
    }
    
    
    override var containerBackground: NSColor {
        return .clear
    }
    
    override func viewClass() -> AnyClass {
        return ProgressModalView.self
    }
    
    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        readyOnce()
    }
    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
    }
    
    deinit {
        disposable.dispose()
    }
    
    fileprivate let disposable: Disposable
    
    init(_ disposable: Disposable) {
        self.disposable = disposable
        super.init(frame:NSMakeRect(0,0,80,80))
        self.bar = .init(height: 0)
    }
    
    
}


private final class SuccessModalView : View {
    private let imageView:ImageView = ImageView()
    private let textView: TextView = TextView()
    private let glassView = LiquidGlassView(frame: NSZeroRect, cornerRadius: 20, hasShadow: System.liquidGlass, hasBorder: System.liquidGlass, tintAlpha: 0.9)
    private let overlay = View()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(glassView)
        addSubview(textView)
        addSubview(imageView)
        addSubview(overlay)
        self.autoresizingMask = []
        self.autoresizesSubviews = false
    }
    
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        glassView.customTint = theme.colors.background.withAlphaComponent(0.9)
        super.updateLocalizationAndTheme(theme: theme)

        layer?.masksToBounds = theme.colors.isDark
        layer?.shadowColor = theme.colors.text.cgColor
        layer?.shadowOpacity = theme.colors.isDark ? 0 : 0.12
        layer?.shadowRadius = 8
        layer?.shadowOffset = NSMakeSize(0, -2)
        overlay.layer?.borderColor = theme.colors.text.withAlphaComponent(0.12).cgColor
        overlay.layer?.borderWidth = theme.colors.isDark ? 0 : System.pixel
    }
    
    override func layout() {
        super.layout()
        let radius = min(bounds.height / 2, 20)
        layer?.cornerRadius = radius
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        overlay.frame = bounds
        overlay.layer?.cornerRadius = radius
        glassView.frame = bounds
        glassView.cornerRadius = radius
        
        if !textView.isHidden {
            imageView.centerY(x: 20)
            textView.centerY(x: imageView.frame.maxX + 20)
        } else {
            imageView.center()
        }
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func updateIcon(icon: CGImage, text: TextViewLayout?) {
        imageView.image = icon
        imageView.sizeToFit()
        textView.isSelectable = false
        textView.isHidden = text == nil
        textView.update(text)
        needsLayout = true
    }
}

class SuccessModalController : ModalViewController {
    override var background: NSColor {
        return .clear
    }
    
    override var contentBelowBackground: Bool {
        return true
    }
    
    override var containerBackground: NSColor {
        return .clear
    }
    
    override func viewClass() -> AnyClass {
        return SuccessModalView.self
    }
    private var genericView: SuccessModalView {
        return self.view as! SuccessModalView
    }
    
    override var redirectMouseAfterClosing: Bool {
        return true
    }

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        genericView.updateLocalizationAndTheme(theme: presentation)
        genericView.updateIcon(icon: icon, text: text)
        readyOnce()
    }
    
//    override var handleEvents: Bool {
//        return false
//    }
//    
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
    }
    
    private let icon: CGImage
    private let text: TextViewLayout?
    private let _backgroundColor: NSColor
    init(_ icon: CGImage, text: TextViewLayout? = nil, background: NSColor) {
        self.icon = icon
        self.text = text
        self._backgroundColor = background
        super.init(frame:NSMakeRect(0, 0, text != nil ? 100 + text!.layoutSize.width : 80, text != nil ? max(icon.backingSize.height + 20, text!.layoutSize.height + 20) : 80))
        self.bar = .init(height: 0)
    }
}

public func showModalProgress<T, E>(signal:Signal<T,E>, for window:Window, disposeAfterComplete: Bool = true, timeout: Double = 1.0, shouldPresent: @escaping () -> Bool = { true }) -> Signal<T,E> {
    return Signal { subscriber in
        
        var signal = signal |> deliverOnMainQueue
        let beforeDisposable:DisposableSet = DisposableSet()

        let modal = ProgressModalController(beforeDisposable)
        func presentation(after delay: Double) -> Signal<Void, Void> {
            return (Signal<Void, Void>.single(Void()) |> SwiftSignalKit.delay(delay, queue: Queue.mainQueue()))
            |> mapToSignal { _ -> Signal<Void, Void> in
                if shouldPresent() {
                    return .single(Void())
                }
                return presentation(after: 0.25)
            }
        }
        let beforeModal:Signal<Void,Void> = presentation(after: timeout)
        
        
        beforeDisposable.add(beforeModal.startStandalone(completed: {
            showModal(with: modal, for: window, animationType: .scaleCenter)
        }))
        
        signal = signal |> afterDisposed {
            modal.close()
        }
        
        beforeDisposable.add(signal.start(next: { next in
            subscriber.putNext(next)
        }, error: { error in
            subscriber.putError(error)
            if disposeAfterComplete {
                beforeDisposable.dispose()
            }
            modal.close()
        }, completed: {
            subscriber.putCompletion()
            if disposeAfterComplete {
                beforeDisposable.dispose()
            }
            modal.close()
        }))
        
        return beforeDisposable
    }
}

public func showModalSuccess(for window: Window, icon: CGImage, text: TextViewLayout? = nil, background: NSColor = presentation.colors.background, delay _delay: Double) -> Signal<Void, NoError> {
    
    let modal = SuccessModalController(icon, text: text, background: background)
    showModal(with: modal, for: window, animationType: .scaleCenter)

    return Signal<Void, NoError>({ [weak modal] _ -> Disposable in
        return ActionDisposable {
            modal?.close()
        }
    }) |> timeout(_delay, queue: Queue.mainQueue(), alternate: Signal<Void, NoError>({ [weak modal] subscriber -> Disposable in
        modal?.close()
        subscriber.putCompletion()
        return EmptyDisposable
    }))
}


private final class TextAndLabelModalView : View {
    private let textView: TextView = TextView()
    private var titleView: TextView?
    private var glassView: LiquidGlassView?
    private let overlay = Control()
    private var button: TextButton?
    private var theme: PresentationTheme = presentation
    private var forceDark = false
    private var colors: ColorPalette { forceDark ? darkPalette : theme.colors }
    private var content: (text: String, title: String?, button: String?, callback: ((String) -> Void)?, maxSize: NSSize)?
    private let themeDisposable = MetaDisposable()
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)

        self.textView.disableBackgroundDrawing = true
        self.textView.isSelectable = false
        self.textView.userInteractionEnabled = true
        addSubview(self.textView)
        layer?.cornerRadius = System.liquidGlass ? 20 : 10

        addSubview(overlay)

        self.textView.set(handler: { [weak self] _ in
            self?.button?.send(event: .Down)
        }, for: .Down)

        themeDisposable.set(presentationThemeUpdates.signal().start(next: { [weak self] theme in
            self?.updateLocalizationAndTheme(theme: theme)
        }))
    }

    deinit {
        themeDisposable.dispose()
    }

    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
    }

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        super.resize(withOldSuperviewSize: oldSize)
        center()
    }

    func configure(theme: PresentationTheme, forceDark: Bool) {
        self.forceDark = forceDark
        let glassView = LiquidGlassView(frame: bounds, cornerRadius: 20, hasShadow: System.liquidGlass,
                                       hasBorder: System.liquidGlass, tintAlpha: 0.9,
                                       forceAppearance: forceDark ? .forceDark : nil)
        self.glassView = glassView
        addSubview(glassView, positioned: .below, relativeTo: textView)
        updateLocalizationAndTheme(theme: theme)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        self.theme = theme
        glassView?.customTint = colors.background.withAlphaComponent(0.9)
        super.updateLocalizationAndTheme(theme: theme)

        layer?.masksToBounds = colors.isDark
        layer?.shadowColor = colors.text.cgColor
        layer?.shadowOpacity = colors.isDark ? 0 : 0.12
        layer?.shadowRadius = 8
        layer?.shadowOffset = NSMakeSize(0, -2)
        overlay.layer?.borderColor = colors.text.withAlphaComponent(0.12).cgColor
        overlay.layer?.borderWidth = colors.isDark ? 0 : System.pixel

        if let content = content {
            _ = update(text: content.text, title: content.title, button: content.button, callback: content.callback, maxSize: content.maxSize)
        }
    }

    func update(text: String, title: String?, button: String?, callback: ((String)->Void)?, maxSize: NSSize) -> NSSize {
        self.content = (text, title, button, callback, maxSize)

        let textColor: NSColor = forceDark ? .white : colors.text
        let linkColor = colors.link

        if let title = title {
            if self.titleView == nil {
                self.titleView = TextView()
                addSubview(self.titleView!)
            }

            self.titleView?.disableBackgroundDrawing = true
            self.titleView?.isSelectable = false
            self.titleView?.userInteractionEnabled = false
            let titleFont: NSFont = forceDark ? .bold(.title) : .medium(.title)
            let titleLayout = TextViewLayout(.initialize(string: title, color: textColor, font: titleFont), maximumNumberOfLines: 1)
            titleLayout.measure(width: min(380, maxSize.width - 120))
            self.titleView?.update(titleLayout)
        } else if let titleView = self.titleView {
            titleView.removeFromSuperview()
            self.titleView = nil
        }

        let attr = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .normal(.text), textColor: textColor), bold: MarkdownAttributeSet(font: .bold(.text), textColor: textColor), link: MarkdownAttributeSet(font: .normal(.title), textColor: linkColor), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, contents)
        })).mutableCopy() as! NSMutableAttributedString

        attr.detectBoldColorInString(with: .medium(.title))

        let textLayout = TextViewLayout(attr)
        textLayout.interactions = .init(processURL: { contents in
            if let string = contents as? String {
                callback?(string)
            }
        })

        overlay.setSingle(handler: { _ in
            callback?("")
        }, for: .Down)

        textLayout.measure(width: min(400, maxSize.width - 80))
        self.textView.update(textLayout)

        if let button = button {
            let current: TextButton
            if let view = self.button {
                current = view
            } else {
                current = TextButton()
                current.scaleOnClick = true
                self.button = current
                addSubview(current)
                current.set(handler: { _ in
                    callback?("action")
                }, for: .Down)
            }

            current.set(font: .medium(.text), for: .Normal)
            current.set(color: linkColor, for: .Normal)
            current.set(text: button, for: .Normal)
            current.sizeToFit(NSMakeSize(10, 0))
            
           
            addSubview(current)
        } else if let view = self.button {
            performSubviewRemoval(view, animated: false)
            self.button = nil
        }


        var size: NSSize = .zero

        if let titleView = self.titleView {
            size.width = max(textView.frame.width, titleView.frame.width) + 20
            size.height = textView.frame.height + titleView.frame.height + 5 + 20
        } else {
            size.width = textView.frame.width + 20
            size.height = textView.frame.height + 20
        }

        if let button = self.button {
            size.width += button.frame.width
        }

        needsLayout = true
        return size
    }

    override func layout() {
        super.layout()
        let radius = min(bounds.height / 2, 20)
        layer?.cornerRadius = radius
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        overlay.frame = bounds
        overlay.layer?.cornerRadius = radius
        glassView?.frame = bounds
        glassView?.cornerRadius = radius

        if let titleView = titleView {
            titleView.setFrameOrigin(NSMakePoint(10, 10))
            textView.setFrameOrigin(NSMakePoint(10, titleView.frame.maxY + 5))
        } else {
            textView.centerY(x: 10)
        }
        if let button = button {
            button.centerY(x: frame.width - button.frame.width - 10)
        }
    }

}

class TextAndLabelModalController: ModalViewController {

    override var background: NSColor {
        return .clear
    }

    override var redirectMouseAfterClosing: Bool {
        return true
    }
    

    override func becomeFirstResponder() -> Bool? {
        return nil
    }

    override var contentBelowBackground: Bool {
        return true
    }


    override var containerBackground: NSColor {
        return .clear
    }

    override func viewClass() -> AnyClass {
        return TextAndLabelModalView.self
    }

    override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
    }

    private var genericView: TextAndLabelModalView {
        return self.view as! TextAndLabelModalView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        self.genericView.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        self.genericView.configure(theme: initialTheme, forceDark: forceDark)
        let size = self.genericView.update(text: text, title: title, button: button, callback: self.callback, maxSize: windowSize)
        self.modal?.resize(with: size, animated: false)

        readyOnce()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        
        
    }
    
    override var responderPriority: HandlerPriority {
        return .modal
    }
    
    override var redirectUserInterfaceCalls: Bool {
        return true
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
    }
    
    override var canBecomeResponder: Bool {
        return false
    }
    
    override func firstResponder() -> NSResponder? {
        return nil
    }

    deinit {
    }

    private let text: String
    private let title: String?
    private let button: String?
    private let windowSize: NSSize
    private let callback:((String)->Void)?
    private let initialTheme: PresentationTheme
    private let forceDark: Bool
    init(text: String, title: String?, button: String?, theme: PresentationTheme, forceDark: Bool, callback:((String)->Void)?, windowSize: NSSize) {
        self.text = text
        self.windowSize = windowSize
        self.title = title
        self.callback = callback
        self.button = button
        self.initialTheme = theme
        self.forceDark = forceDark
        super.init(frame:NSMakeRect(0, 0, 80, 80))
        self.bar = .init(height: 0)
    }


}

public func showModalText(for window: Window, text: String, title: String? = nil, button: String? = nil, theme: PresentationTheme = presentation, forceDark: Bool = false, onPresented: ((ModalViewController) -> Void)? = nil, callback:((String)->Void)? = nil) {
    let target = modalWindowRedirect?(window) ?? window
    let modal = TextAndLabelModalController(text: text, title: title, button: button, theme: theme, forceDark: forceDark, callback: callback, windowSize: modalParentViewRedirect?(target)?.frame.size ?? target.frame.size)

    showModal(with: modal, for: window, isOverlay: true, animationType: .scaleCenter)
    onPresented?(modal)

    let words = (text + " " + (title ?? "")).trimmingCharacters(in: CharacterSet.alphanumerics.inverted)

    let msPerChar: TimeInterval = 60 / 180 / 6

    let showTime = max(min(msPerChar * TimeInterval(words.length), 10), 5)


    let signal = Signal<Void, NoError>({ _ -> Disposable in
        return ActionDisposable {
           
        }
    }) |> timeout(showTime, queue: Queue.mainQueue(), alternate: Signal<Void, NoError>({ [weak modal] subscriber -> Disposable in
        modal?.close()
        subscriber.putCompletion()
        return EmptyDisposable
    }))

    _ = signal.start()
}

