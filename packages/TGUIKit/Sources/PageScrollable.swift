import Cocoa

public protocol PageScrollable: AnyObject {
    var pageClipView: NSClipView? { get }
    var pageOffset: NSPoint { get }
    var pageTargetOffset: NSPoint { get }
    var pageInsets: NSEdgeInsets { get set }
    var pageElasticity: NSScrollView.Elasticity { get set }
    var pageExternalScroll: ((NSEvent) -> Bool)? { get set }
    func pageScrollWheel(with event: NSEvent)
    func pageScroll(toY y: CGFloat)
    func pageScrollToTop(animated: Bool, completion: @escaping (Bool) -> Void)
    func pageReload()
}

extension TableView: PageScrollable {
    public var pageClipView: NSClipView? { clipView }
    public var pageOffset: NSPoint { liveDocumentOffset }
    public var pageTargetOffset: NSPoint { documentOffset }
    public var pageInsets: NSEdgeInsets {
        get { contentInsets }
        set { contentInsets = newValue }
    }
    public var pageElasticity: NSScrollView.Elasticity {
        get { verticalScrollElasticity }
        set { verticalScrollElasticity = newValue }
    }
    public var pageExternalScroll: ((NSEvent) -> Bool)? {
        get { applyExternalScroll }
        set { applyExternalScroll = newValue }
    }
    public func pageScrollWheel(with event: NSEvent) {
        scrollWheel(with: event)
    }
    public func pageScroll(toY y: CGFloat) {
        clipView.scroll(to: NSMakePoint(0, y))
        reflectScrolledClipView(clipView)
    }
    public func pageScrollToTop(animated: Bool, completion: @escaping (Bool) -> Void) {
        scroll(to: .upOffset(animated, 0), completion: completion)
    }
    public func pageReload() {
        reloadData()
    }
}
