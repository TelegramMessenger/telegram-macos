import Cocoa

private class TitledContainerView : View {
    
    private var statusNode:(TextNodeLayout, TextNode)?
    private var titleNode:(TextNodeLayout, TextNode)?
    
    var inset:()->CGFloat = { 0 }
    
    var text:NSAttributedString? {
        didSet {
            self.updateLayouts()
        }
    }
    
    var status:NSAttributedString? {
        didSet {
            self.updateLayouts()
        }
    }
    
    func updateLayouts() {
        let previousTitle = titleNode?.0
        let previousStatus = statusNode?.0
                
        self.titleNode = TextNode.layoutText(maybeNode: titleNode?.1,  text, nil, 1, .end, NSMakeSize(frame.width - inset(), frame.height), nil,false, .left)

        self.statusNode = TextNode.layoutText(maybeNode: statusNode?.1,  status, nil, 1, .end, NSMakeSize(frame.width - inset(), frame.height), nil,false, .left)
        if previousTitle !== titleNode?.0 || previousStatus !== statusNode?.0 {
            self.setNeedsDisplay()
        }
    }
    
    var hiddenStatus:Bool = false {
        didSet {
            updateLayouts()
            if hiddenStatus != oldValue {
                self.setNeedsDisplay()
            }
        }
    }
    
    var textInset:CGFloat? = nil {
        didSet {
            updateLayouts()
            if textInset != oldValue {
                self.setNeedsDisplay()
            }
        }
    }
    
    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = presentation.colors.background
    }
    
    override func layout() {
        super.layout()
        self.updateLayouts()
        self.setNeedsDisplay()
    }
    
    fileprivate override func draw(_ layer: CALayer, in ctx: CGContext) {
        
        if let (textLayout, textApply) = titleNode, let superview = superview?.superview {
            var tY = focus(textLayout.size).minY
            
            if let (statusLayout, statusApply) = statusNode {
                
                
                let t = textLayout.size.height + statusLayout.size.height + 2.0
                tY = floorToScreenPixels(backingScaleFactor, (frame.height - t) / 2.0)
                
                let sY = tY + textLayout.size.height + 2.0
                if !hiddenStatus {
                    let point = convert( NSMakePoint(floorToScreenPixels(backingScaleFactor, (superview.frame.width - statusLayout.size.width)/2.0), tY), from: superview)
                    
                    statusApply.draw(NSMakeRect(textInset == nil ? point.x : textInset!, sY, statusLayout.size.width, statusLayout.size.height), in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: backgroundColor)
                }
            }
            
            let point = convert( NSMakePoint(floorToScreenPixels(backingScaleFactor, (superview.frame.width - textLayout.size.width)/2.0), tY), from: superview)
            let textRect = NSMakeRect(min(max(textInset == nil ? point.x : textInset!, 0), frame.width - textLayout.size.width), point.y, textLayout.size.width, textLayout.size.height)

            textApply.draw(textRect, in: ctx, backingScaleFactor: backingScaleFactor, backgroundColor: backgroundColor)
        }
    }
}

open class TitledBarView: BarView {
    
    open override var backgroundColor: NSColor {
        didSet {
            containerView.backgroundColor = .clear
        }
    }
    
    public var text:NSAttributedString? {
        didSet {
            _containerView.text = text
        }
    }
    
    public var status:NSAttributedString? {
        didSet {
            _containerView.status = status
        }
    }
    
    private let _containerView:TitledContainerView = TitledContainerView()
    public var containerView:View {
        return _containerView
    }
    
    public var hiddenStatus:Bool = false {
        didSet {
            _containerView.hiddenStatus = hiddenStatus
        }
    }
    
    open var inset:CGFloat {
        return 0
    }

    public var textInset:CGFloat? {
        didSet {
            _containerView.textInset = textInset
        }
    }
    
    open override func accessibilityLabel() -> String? {
        if let label = explicitAccessibilityLabel, !label.isEmpty {
            return label
        }
        return text?.string
    }

    open override func accessibilityValue() -> Any? {
        return status?.string
    }

    open override func accessibilityRole() -> NSAccessibility.Role? {
        guard isAccessibilityElement() else {
            return super.accessibilityRole()
        }
        return containsAccessibleControls ? .group : .staticText
    }

    open override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        containerView.setFrameSize(newSize)
        _containerView.updateLayouts()
    }
    open func update() {
        
    }
    
    
    public init(controller: ViewController, _ text:NSAttributedString? = nil, _ status:NSAttributedString? = nil, textInset:CGFloat? = nil) {
        self.text = text
        self.status = status
        self.textInset = textInset
        super.init(controller: controller)
        addSubview(containerView)
        _containerView.text = text
        _containerView.status = status
        _containerView.textInset = textInset
        
        _containerView.inset = { [weak self] in
            return self?.inset ?? 50
        }
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
    

    required public init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}
