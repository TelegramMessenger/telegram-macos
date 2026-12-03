import Cocoa
import LoomAppKit
import SwiftSignalKit

public final class ContextMenuRowView {
    public let size: NSSize
    public let interactive: Bool
    public let make: () -> NSView
    public let update: ((NSView, Bool) -> Void)?

    public init(size: NSSize, interactive: Bool = false, update: ((NSView, Bool) -> Void)? = nil, make: @escaping () -> NSView) {
        self.size = size
        self.interactive = interactive
        self.make = make
        self.update = update
    }
}

public class ContextSeparatorItem : ContextMenuItem {
    public init() {
        super.init("", handler: {}, image: nil)
    }
    
    public override var isSeparatorItem: Bool {
        return true
    }
    
    required public convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    

}

open class ContextMenuItem : NSMenuItem {
    private var _id: Int64?
    open var id: Int64 {
        if _id == nil {
            _id = arc4random64()
        }
        return _id!
    }
    
    open override func isEqual(_ object: Any?) -> Bool {
        if let object = object as? ContextMenuItem {
            return object.title == self.title && object.state == self.state
        }
        return false
    }

    public enum KeyEquiavalent: String {
        case none = ""
        case cmds = "⌘S"
        case cmdc = "⌘C"
        case cmde = "⌘E"
        case cmdr = "⌘R"
    }
    
    open var rowFields: [String: Any] {
        return [:]
    }

    open func rowEvent(_ name: String, value: Any?) -> Bool {
        return false
    }
    
    public var handler:(()->Void)?
    private let dynamicTitle:(()->String)?
    
    public var customTextView: (()->NSView?)?
    
    
    public var hover:(()->Void)?

    
    public var contextObject: Any? = nil
    
    public var itemImage: ((NSColor, ContextMenuItem)->AppMenuItemImageDrawable)? {
        didSet {
            redraw?()
        }
    }
    public var itemMode: AppMenu.ItemMode {
        didSet {
            redraw?()
        }
    }
    
    public var redraw:(()->Void)?
    
    public var stateOnImage: NSImage? {
        didSet {
            redraw?()
        }
    }

    /// Custom image for the trailing `locked` marker (defaults to the lock glyph when nil) — e.g. a
    /// premium badge on items whose result requires Telegram Premium.
    public var lockImage: NSImage? {
        didSet {
            redraw?()
        }
    }
    
    public let keyEquivalentValue: KeyEquiavalent
    public let richTitle: NSAttributedString?
    public let overrideWidth: CGFloat?
    public let removeTail: Bool
    public let locked: Bool
    
    
    public init(_ title:String, handler: (()->Void)? = nil, hover: (()->Void)? = nil, image:NSImage? = nil, dynamicTitle:(()->String)? = nil, state: NSControl.StateValue? = nil, itemMode: AppMenu.ItemMode = .normal, itemImage: ((NSColor, ContextMenuItem)->AppMenuItemImageDrawable)? = nil, keyEquivalent: KeyEquiavalent = .none, removeTail: Bool = true, overrideWidth: CGFloat? = nil, attributedTitle: NSAttributedString? = nil, customTextView: (()->NSView?)? = nil, locked: Bool = false) {
        self.handler = handler
        self.hover = hover
        self.dynamicTitle = dynamicTitle
        self.itemMode = itemMode
        self.itemImage = itemImage
        self.removeTail = removeTail
        self.overrideWidth = overrideWidth
        self.keyEquivalentValue = keyEquivalent
        self.customTextView = customTextView
        self.richTitle = attributedTitle
        self.locked = locked
        super.init(title: title, action: nil, keyEquivalent: "")
        
        self.title = title.prefixWithDots(removeTail ? cuttail ?? Int.max : Int.max)
        self.action = #selector(click)
        self.target = self
        self.isEnabled = true
        self.image = image
        if let state = state {
            self.state = state
        }
    }
    
    open var cuttail: Int? {
        return 30
    }
    
    public override var title: String {
        get {
            return self.dynamicTitle?() ?? super.title
        }
        set {
            super.title = newValue
        }
    }
    
    required public convenience init(coder decoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    @objc func click() -> Void {
        handler?()
    }
    
    deinit {
        if let disposable = (contextObject as? Disposable) {
            disposable.dispose()
        }
    }
    
}

public final class ContextMenu : NSMenu, NSMenuDelegate {

    public let presentation: AppMenu.Presentation
    public let betterInside: Bool
    public let bottomAnchor: Bool
    public let maxHeight: CGFloat
    public var isShown: Bool = false
    public init(presentation: AppMenu.Presentation = .current(PresentationTheme.current.colors), betterInside: Bool = false, maxHeight: CGFloat = 600, bottomAnchor: Bool = false) {
        self.presentation = presentation
        self.betterInside = betterInside
        self.maxHeight = maxHeight
        self.bottomAnchor = bottomAnchor
        super.init(title: "")
    }
    
    public var topWindow: Window?
    public var sideWindow: Window?
    
    public var name: String = ""
    
    public var loadMore: (()->Void)? = nil

    @objc public dynamic var _items:[NSMenuItem] {
        get {
            return super.items
        }
        set {
            super.removeAllItems()
            for item in newValue {
                super.addItem(item)
            }
        }
    }
    
    required convenience init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func addItem(_ newItem: NSMenuItem) {
        willChangeValue(forKey: #keyPath(ContextMenu._items))
        super.addItem(newItem)
        didChangeValue(forKey: #keyPath(ContextMenu._items))
    }

    public var asyncItemsProvider: ((@escaping ([NSMenuItem]) -> Void) -> Disposable)?

    private let asyncItemsDisposable = MetaDisposable()
    public private(set) var isLoadingAsyncItems = false
    public var asyncItemsLoaded: (() -> Void)?

    public func loadAsyncItems() {
        guard let asyncItemsProvider else {
            return
        }
        self.asyncItemsProvider = nil
        self.isLoadingAsyncItems = true
        asyncItemsDisposable.set(asyncItemsProvider({ [weak self] items in
            guard let self else {
                return
            }
            self.isLoadingAsyncItems = false
            self.items = items
            let loaded = self.asyncItemsLoaded
            self.asyncItemsLoaded = nil
            loaded?()
        }))
    }
    
    public override var items: [NSMenuItem] {
        get {
            return _items
        }
        set {
            _items = newValue
        }
    }
    
    public var contextItems: [ContextMenuItem] {
        return self.items.compactMap {
            $0 as? ContextMenuItem
        }
    }
    
    public var onShow:(ContextMenu)->Void = {(ContextMenu) in}
    public var onClose:()->Void = {() in}
        
    
    public static func show(items:[ContextMenuItem], view:NSView, event:NSEvent, onShow:@escaping(ContextMenu)->Void = {_ in}, onClose:@escaping()->Void = {}, presentation: AppMenu.Presentation = .current(PresentationTheme.current.colors)) -> Void {
        
        let menu = ContextMenu(presentation: presentation)
        menu.onShow = onShow
        menu.onClose = onClose
        
        for item in items {
            menu.addItem(item)
        }
        AppMenu(menu: menu).show(event: event, view: view)
    }
    
    
    public override class func popUpContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
        show(items: menu.items.compactMap {
            $0 as? ContextMenuItem
        }, view: view, event: event)
    }
    
    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        return true
    }
    
    public func menuWillOpen(_ menu: NSMenu) {
        onShow(self)
    }
    
    public func menuDidClose(_ menu: NSMenu) {
        onClose()
    }
    deinit {
        NotificationCenter.default.removeObserver(self)
        asyncItemsDisposable.dispose()
    }
    
}





public protocol AppMenuItemImageDrawable : NSView {
    func updateState(_ controlState: ControlState)
    func setColor(_ color: NSColor)
    func isEqual(to other: ContextMenuItem) -> Bool
}



