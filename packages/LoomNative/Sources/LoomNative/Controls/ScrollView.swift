import Cocoa
import Foundation
import IdentifiedEquatable
public enum ScrollDirection {
    case top;
    case bottom;
    case none;
}

public struct ScrollPosition : ValueEquatable {
    public private(set) var rect:NSRect
    public private(set) var visibleRows: NSRange
    public private(set) var direction:ScrollDirection
    public init(_ rect:NSRect = NSZeroRect, _ direction:ScrollDirection = .none, _ visibleRows: NSRange = NSMakeRange(NSNotFound, 0)) {
        self.rect = rect
        self.visibleRows = visibleRows
        self.direction = direction
    }
}

extension ScrollPosition {
    public func isValueEqual(to rhs: ScrollPosition) -> Bool {
        let lhs = self
        return NSEqualRects(lhs.rect, rhs.rect) && lhs.direction == rhs.direction && NSEqualRanges(lhs.visibleRows, rhs.visibleRows)
    }
}

open class ScrollView: NSScrollView{
    private var currentpos:ScrollPosition = ScrollPosition()
    
    public var applyExternalScroll:((NSEvent)->Bool)? = nil
  
    override public static var isCompatibleWithResponsiveScrolling: Bool {
        return true
    }
    
//    open override var translatesAutoresizingMaskIntoConstraints: Bool {
//        get {
//            return false
//        }
//        set {
//
//        }
//    }

    public func scrollPosition(_ visibleRange: NSRange = NSMakeRange(NSNotFound, 0))  -> (current: ScrollPosition, previous: ScrollPosition) {
        
        let contentView = self.contentView
        let bounds = contentView.bounds
        let documentRect = contentView.documentRect
        let rect = NSMakeRect(bounds.minX, bounds.maxY, documentRect.width, documentRect.height)
        
        var d:ScrollDirection = currentpos.direction
                
        if(currentpos.rect.minY > rect.minY) {
            d = .top
        } else if(currentpos.rect.minY < rect.minY) {
            d = .bottom
        }
        
        let n = ScrollPosition(rect, d, visibleRange)
        let previous = currentpos
        currentpos = n
        return (n, previous)
    }
    
    open override func isAccessibilityElement() -> Bool {
        return false
    }

    open override func accessibilityParent() -> Any? {
        return TGUIKitAccessibility.parent(of: self, default: { super.accessibilityParent() })
    }
    
    public func resetScroll(_ visibleRange: NSRange = NSMakeRange(NSNotFound, 0)) -> Void {
        let contentView = self.contentView
        let bounds = contentView.bounds
        let documentRect = contentView.documentRect
        self.currentpos = ScrollPosition(NSMakeRect(bounds.minX, bounds.maxY, documentRect.width, documentRect.height), .none, visibleRange)
    }
    
    public var documentOffset:NSPoint {
        return clipView.documentOffset
    }
    
    public var liveDocumentOffset:NSPoint {
        return clipView.bounds.origin
    }
    
    open override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        return super.knowsPageRange(range)
    }
    
    public var documentSize:NSSize {
        return self.contentView.documentRect.size;
    }
//    
//
//    open override func draw(_ dirtyRect: NSRect) {
//       
//    }
    
    
    open var _mouseDownCanMoveWindow: Bool = false
    open override var mouseDownCanMoveWindow: Bool {
        return _mouseDownCanMoveWindow
    }
    
    public var clipView:TGClipView {
        return self.contentView as! TGClipView
    }
    

     override public init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        
      

       // self.layer?.delegate = self
//        self.canDrawSubviewsIntoLayer = true
//        self.layer?.drawsAsynchronously = System.drawAsync
        
    //    self.contentView.wantsLayer = true
     //   self.contentView.layerContentsRedrawPolicy = .onSetNeedsDisplay
     //   self.contentView.layer?.drawsAsynchronously = System.drawAsync
        
       // self.layerContentsRedrawPolicy = .never;
        //self.layer?.isOpaque = true
        
        let clipView = TGClipView(frame:self.contentView.frame)
        self.contentView = clipView;
         
         self.automaticallyAdjustsContentInsets = false
         self.disableSystemScrollPockets()
        
        drawsBackground = false
        layerContentsRedrawPolicy = .never
        
       // self.hasHorizontalScroller = false
       // self.horizontalScrollElasticity = .automatic
      //  self.verticalScroller?.scrollerStyle = .overlay
        autoresizingMask = []
        self.wantsLayer = true;
        layer?.backgroundColor = presentation.colors.background.cgColor
      //  verticalScrollElasticity = .automatic
        //allowsMagnification = true
        //self.hasVerticalScroller = false
        
        self.scrollerStyle = .overlay

    }
    
    
    
    open override func draw(_ dirtyRect: NSRect) {

    }

    // Same as TGFlipableTableView: the scroll view never draws (drawsBackground
    // is off and the layer color is set directly), so take the updateLayer path
    // instead of holding a viewport-sized backing store. updateLayer stays a
    // no-op on purpose: NSScrollView's implementation would reset the layer
    // background that TableView manages itself.
    open override var wantsUpdateLayer: Bool {
        return true
    }

    open override func updateLayer() {

    }
//
    
    open override func scrollWheel(with event: NSEvent) {
        
        guard let window = window as? Window else {
            super.scrollWheel(with: event)
            return
        }
        
        if let applyExternalScroll = self.applyExternalScroll {
            if applyExternalScroll(event) {
                return
            }
        }
        
        if !window.inLiveSwiping {
            super.scrollWheel(with: event)
        }
//
    }
    
//    open override func setNeedsDisplay(_ invalidRect: NSRect) {
//
//    }
//    
    open override var scrollerStyle: NSScroller.Style {
        set {
            super.scrollerStyle = .overlay
        }
        get {
            return .overlay
        }
    }
    
  
//    
//    open override var hasVerticalScroller: Bool {
//        get {
//            return true
//        }
//        set {
//            super.hasVerticalScroller = newValue
//        }
//    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        assertOnMainThread()
    }
    
    private func disableSystemScrollPockets() {
        let selector = NSSelectorFromString("setAllowedPocketEdges:")
        guard self.responds(to: selector) else {
            return
        }
        typealias SetAllowedPocketEdges = @convention(c) (AnyObject, Selector, Int) -> Void
        let setAllowedPocketEdges = unsafeBitCast(self.method(for: selector), to: SetAllowedPocketEdges.self)
        setAllowedPocketEdges(self, selector, 0)
    }
    
    public func change(pos position: NSPoint, animated: Bool, _ save:Bool = true, removeOnCompletion: Bool = true, duration:Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion:((Bool)->Void)? = nil) -> Void  {
        super._change(pos: position, animated: animated, save, removeOnCompletion: removeOnCompletion, duration: duration, timingFunction: timingFunction, completion: completion)
    }
    
    open func change(size: NSSize, animated: Bool, _ save:Bool = true, removeOnCompletion: Bool = true, duration:Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion:((Bool)->Void)? = nil) {
        super._change(size: size, animated: animated, save, removeOnCompletion: removeOnCompletion, duration: duration, timingFunction: timingFunction, completion: completion)
    }
    public func change(opacity to: CGFloat, animated: Bool = true, _ save:Bool = true, removeOnCompletion: Bool = true, duration:Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion:((Bool)->Void)? = nil) {
        super._change(opacity: to, animated: animated, save, removeOnCompletion: removeOnCompletion, duration: duration, timingFunction: timingFunction, completion: completion)
        
    }
    
}

public extension NSScrollView {
    func additionalBottomScrollerInset(for minimumClearance: CGFloat) -> CGFloat {
        return max(0, minimumClearance - contentInsets.bottom)
    }
}
