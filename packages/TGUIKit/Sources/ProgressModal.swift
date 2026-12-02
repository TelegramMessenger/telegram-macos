import Cocoa
import SwiftSignalKit
import AppKit
import ColorPalette

private typealias HostedProgressText = (view: NSView, update: (NSAttributedString, CGFloat, PresentationTheme) -> Void)

private final class TextAndLabelModalView : View {
    private var hostedText: HostedProgressText?
    private lazy var legacyTextView: TextView = {
        let view = TextView()
        view.disableBackgroundDrawing = true
        view.isSelectable = false
        view.userInteractionEnabled = true
        view.set(handler: { [weak self] _ in
            self?.button?.send(event: .Down)
        }, for: .Down)
        return view
    }()
    private var textView: NSView { hostedText?.view ?? legacyTextView }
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

        layer?.cornerRadius = System.liquidGlass ? 20 : 10

        addSubview(overlay)

        themeDisposable.set(presentationThemeSignal.start(next: { [weak self] theme in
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

    func configure(theme: PresentationTheme, forceDark: Bool, hostedText: HostedProgressText?) {
        self.forceDark = forceDark
        self.hostedText = hostedText
        addSubview(textView, positioned: .below, relativeTo: overlay)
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

        let textWidth = min(400, maxSize.width - 80)
        if let hostedText {
            hostedText.update(attr, textWidth, theme)
        } else {
            let textLayout = TextViewLayout(attr)
            textLayout.interactions = .init(processURL: { contents in
                if let string = contents as? String {
                    callback?(string)
                }
            })
            textLayout.measure(width: textWidth)
            legacyTextView.update(textLayout)
        }

        overlay.setSingle(handler: { _ in
            callback?("")
        }, for: .Down)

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
        guard content != nil else { return }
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

private final class TextAndLabelModalController: ModalViewController {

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
        self.genericView.configure(theme: initialTheme, forceDark: forceDark, hostedText: hostedText)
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
    private let hostedText: HostedProgressText?
    init(text: String, title: String?, button: String?, theme: PresentationTheme, forceDark: Bool, callback:((String)->Void)?, windowSize: NSSize, hostedText: HostedProgressText?) {
        self.text = text
        self.windowSize = windowSize
        self.title = title
        self.callback = callback
        self.button = button
        self.initialTheme = theme
        self.forceDark = forceDark
        self.hostedText = hostedText
        super.init(frame:NSMakeRect(0, 0, 80, 80))
        self.bar = .init(height: 0)
    }


}

private func presentTextModal(for window: Window, text: String, title: String? = nil, button: String? = nil, theme: PresentationTheme, forceDark: Bool = false, callback: ((String) -> Void)? = nil, hostedText: HostedProgressText? = nil) -> () -> Void {
    let target = modalWindowRedirect?(window) ?? window
    let size = modalParentViewRedirect?(target)?.frame.size ?? target.frame.size
    let modal = TextAndLabelModalController(text: text, title: title, button: button, theme: theme, forceDark: forceDark, callback: callback, windowSize: size, hostedText: hostedText)
    showModal(with: modal, for: window, isOverlay: true, animationType: .scaleCenter)
    return { [weak modal] in modal?.close() }
}

public func showHostedModalText(for window: Window, text: String, textView: NSView, updateText: @escaping (NSAttributedString, CGFloat, PresentationTheme) -> Void) {
    let theme = presentation
    showModalText(for: window, text: text, theme: theme, presentLoom: {
        presentTextModal(for: window, text: text, theme: theme, hostedText: (textView, updateText))
    })
}


func installLegacyTextModal() {
    ProgressModalExternal.presentLegacyText = { window, text, title, button, theme, forceDark, callback in
        presentTextModal(for: window, text: text, title: title, button: button, theme: theme, forceDark: forceDark, callback: callback)
    }
}
