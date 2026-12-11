import Cocoa

open class BarView: Control {
    
    var buttonMetrics = NavigationBarButtonMetrics.standard

    func updateButtonCorners(_ button: ImageButton) {
        let radius = buttonMetrics.cornerRadius ?? buttonMetrics.height / 2
        if button.layer?.cornerRadius != radius {
            button.layer?.cornerRadius = radius
        }
        (button.interactiveGlassView as? LiquidGlassView)?.cornerRadius = buttonMetrics.cornerRadius ?? 999
    }

    public var minWidth:CGFloat = 20
    public private(set) weak var controller: ViewController?
    
    
    @discardableResult
    open func fit(to maxWidth: CGFloat, transition: ContainedViewLayoutTransition = .immediate) -> CGFloat {
        return frame.width
    }

    open func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
    }
    
    open override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        self.setNeedsDisplay()
    }
    
    public init(_ width:CGFloat = 20, controller: ViewController) {
        self.minWidth = width
        self.controller = controller
        super.init(frame: NSMakeRect(0, 0, minWidth, 50))
        self.layer?.masksToBounds = false
        animates = false
        updateLocalizationAndTheme(theme: presentation)
    }
    
    override open func updateLocalizationAndTheme(theme: PresentationTheme) {
        guard let _ = self.controller else {
            return
        }
        self.layer?.backgroundColor = NSColor.clear.cgColor
    }
    
    public override var style: ControlStyle {
        didSet {
            updateLocalizationAndTheme(theme: presentation)
        }
    }
    

    open override func isAccessibilityElement() -> Bool {
        guard super.isAccessibilityElement(), let label = accessibilityLabel() else {
            return false
        }
        return !label.isEmpty
    }

    required public init(frame frameRect: NSRect) {
        super.init(frame:frameRect)
        self.layer?.masksToBounds = false
        updateLocalizationAndTheme(theme: presentation)
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
}
