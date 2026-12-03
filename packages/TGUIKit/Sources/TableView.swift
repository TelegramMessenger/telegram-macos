import Cocoa
import SwiftSignalKit
import AVFoundation
import AppKit

private let duration: Double = 0.2

public class RowAnimateView: View {
    public var stableId:AnyHashable?
}

public protocol RevealTableView {
    var width: CGFloat { get }
    
    func initRevealState()
    
    func moveReveal(delta: CGFloat)
    func completeReveal(direction: SwipeDirection)
}

public class UpdateTransition<T> {
    public let inserted:[(Int,T)]
    public let updated:[(Int,T)]
    public let deleted:[Int]
    public let animateVisibleOnly: Bool
    public init(deleted:[Int], inserted:[(Int,T)], updated:[(Int,T)], animateVisibleOnly: Bool = true) {
        self.inserted = inserted
        self.updated = updated
        self.deleted = deleted
        self.animateVisibleOnly = animateVisibleOnly
    }
    
    deinit {
        var bp:Int = 0
        bp += 1
    }
    
    public var isEmpty:Bool {
        return inserted.isEmpty && updated.isEmpty && deleted.isEmpty
    }
    
    public var description: String {
        return "inserted: \(inserted.count), updated:\(updated.count), deleted:\(deleted.count)"
    }
}
public class TableUpdateTransition : UpdateTransition<TableRowItem> {
    public let state:TableScrollState
    public let animated:Bool
    public let grouping:Bool
    public let isPartOfTransition: Bool
    fileprivate let uniqueId = arc4random64()
    public init(deleted:[Int], inserted:[(Int,TableRowItem)], updated:[(Int,TableRowItem)], animated:Bool = false, state:TableScrollState = .none(nil), grouping:Bool = true, animateVisibleOnly: Bool = false, isPartOfTransition: Bool = false) {
        self.animated = animated
        self.state = state
        self.grouping = grouping
        self.isPartOfTransition = isPartOfTransition
        super.init(deleted: deleted, inserted: inserted, updated: updated, animateVisibleOnly: animateVisibleOnly)
    }
    public override var description: String {
        return "inserted: \(inserted.count), updated:\(updated.count), deleted:\(deleted.count), state: \(state), animated: \(animated)"
    }
    
    public static var Empty: TableUpdateTransition {
        return .init(deleted: [], inserted: [], updated: [])
    }
    deinit {
        var bp:Int = 0
        bp += 1
    }
}

public protocol TableViewDelegate : AnyObject {
    
    func selectionDidChange(row:Int, item:TableRowItem, byClick:Bool, isNew:Bool) -> Void;
    func selectionWillChange(row:Int, item:TableRowItem, byClick:Bool) -> Bool;
    func isSelectable(row:Int, item:TableRowItem) -> Bool;
    
    func findGroupStableId(for stableId: AnyHashable) -> AnyHashable?
}

public extension TableViewDelegate {
    func findGroupStableId(for stableId: AnyHashable) -> AnyHashable? {
        return nil
    }
}

public enum TableSavingSide : Equatable {
    case lower
    case upper
    case aroundIndex(AnyHashable)
}

public func ==(lhs: TableSavingSide, rhs: TableSavingSide) -> Bool {
    switch lhs {
    case .lower:
        if case .lower = rhs {
            return true
        } else {
            return false
        }
    case .upper:
        if case .upper = rhs {
            return true
        } else {
            return false
        }
    case let .aroundIndex(id):
        if case .aroundIndex(id) = rhs {
            return true
        } else {
            return false
        }
    }
}

public struct TableScrollFocus : Equatable {
    public static func == (lhs: TableScrollFocus, rhs: TableScrollFocus) -> Bool {
        return lhs.focus == rhs.focus
    }
    public let focus:Bool
    public let string: String?
    public let range: NSRange?
    public let innerId: AnyHashable?
    public let action:((NSView)->Void)?
    public var isWholeRow: Bool {
        return innerId == nil && string == nil
    }
    public init(focus: Bool, string: String? = nil, range: NSRange? = nil, innerId: AnyHashable? = nil, action: ((NSView)->Void)? = nil) {
        self.focus = focus
        self.action = action
        self.string = string
        self.range = range
        self.innerId = innerId
    }
    
    
}

public enum TableScrollState :Equatable {
    case top(id: AnyHashable, innerId: AnyHashable?, animated: Bool, focus: TableScrollFocus, inset: CGFloat)
    case bottom(id: AnyHashable, innerId: AnyHashable?, animated: Bool, focus: TableScrollFocus, inset: CGFloat)
    case center(id: AnyHashable, innerId: AnyHashable?, animated: Bool, focus: TableScrollFocus, inset: CGFloat)
    case saveVisible(TableSavingSide, Bool)
    case none(TableAnimationInterface?);
    case down(Bool);
    case up(Bool);
    case upOffset(Bool, CGFloat);
    case animate
    
    public static var CenterEmpty: TableScrollState {
        return .center(id: 0, innerId: nil, animated: true, focus: .init(focus: true), inset: 0)
    }
    public static func CenterActionEmpty(_ f:@escaping(NSView)->Void) -> TableScrollState {
        return .center(id: 0, innerId: nil, animated: true, focus: .init(focus: true, action: f), inset: 0)
    }
}

public extension TableScrollState {
    
    func swap(to stableId:AnyHashable, innerId: AnyHashable? = nil) -> TableScrollState {
        switch self {
        case let .top(_, _, animated, focus, inset):
            return .top(id: stableId, innerId: innerId, animated: animated, focus: focus, inset: inset)
        case let .bottom(_, _, animated, focus, inset):
            return .bottom(id: stableId, innerId: innerId, animated: animated, focus: focus, inset: inset)
        case let .center(_, _, animated, focus, inset):
            return .center(id: stableId, innerId: innerId, animated: animated, focus: focus, inset: inset)
        default:
            return self
        }
    }
    
    func focus(action: @escaping(NSView)->Void) -> TableScrollState {
        switch self {
        case let .top(id, innerId, animated, focus, inset):
            return .top(id: id, innerId: innerId, animated: animated, focus: .init(focus: focus.focus, string: focus.string, range: focus.range, innerId: focus.innerId, action: action), inset: inset)
        case let .bottom(id, innerId, animated, focus, inset):
            return .bottom(id: id, innerId: innerId, animated: animated, focus: .init(focus: focus.focus, string: focus.string, range: focus.range, innerId: focus.innerId, action: action), inset: inset)
        case let .center(id, innerId, animated, focus, inset):
            return .center(id: id, innerId: innerId, animated: animated, focus: .init(focus: focus.focus, string: focus.string, range: focus.range, innerId: focus.innerId, action: action), inset: inset)
        default:
            return self
        }
    }
    
    var action: ((NSView)->Void)? {
        switch self {
        case let .top(_, _, _, focus, _):
            return focus.action
        case let .bottom(_, _, _, focus, _):
            return focus.action
        case let .center(_, _, _, focus, _):
            return focus.action
        default:
            return nil
        }
    }
    
    func text(string: String?, range: NSRange? = nil, innerId _innerId: AnyHashable?) -> TableScrollState {
        switch self {
        case let .top(stableId, innerId, animated, focus, inset):
            return .top(id: stableId, innerId: innerId, animated: animated, focus: .init(focus: focus.focus, string: string, range: range, innerId: _innerId, action: focus.action), inset: inset)
        case let .bottom(stableId, innerId, animated, focus, inset):
            return .bottom(id: stableId, innerId: innerId, animated: animated, focus: .init(focus: focus.focus, string: string, range: range, innerId: _innerId, action: focus.action), inset: inset)
        case let .center(stableId, innerId, animated, focus, inset):
            return .center(id: stableId, innerId: innerId, animated: animated, focus: .init(focus: focus.focus, string: string, range: range, innerId: _innerId, action: focus.action), inset: inset)
        default:
            return self
        }
    }
    
    func offset(_ inset: CGFloat) -> TableScrollState {
        switch self {
        case let .top(stableId, innerId, animated, focus, v):
            return .top(id: stableId, innerId: innerId, animated: animated, focus: focus, inset: v + inset)
        case let .bottom(stableId, innerId, animated, focus, v):
            return .bottom(id: stableId, innerId: innerId, animated: animated, focus: focus, inset: v + inset)
        case let .center(stableId, innerId, animated, focus, v):
            return .center(id: stableId, innerId: innerId, animated: animated, focus: focus, inset: v + inset)
        default:
            return self
        }
    }
    
    var isNone: Bool {
        switch self {
        case let .none(animation):
            return animation != nil
        case .animate:
            return true
        case let .saveVisible(_, value):
            return value
        default:
            return false
        }
    }
    
    var animated: Bool {
        switch self {
        case let .top(_, _, animated, _, _):
            return animated
        case let .bottom(_, _, animated, _, _):
            return animated
        case let .center(_, _, animated, _, _):
            return animated
        case .down(let animated):
            return animated
        case .up(let animated):
            return animated
        case let .upOffset(animated, _):
            return animated
        case .animate:
            return true
        case let .saveVisible(_, animated):
            return animated
        case .none:
            return true
        }
    }
}

protocol SelectDelegate : AnyObject {
    func selectRow(index:Int) -> Void;
}

class TGFlipableTableView : NSTableView, CALayerDelegate {
    
    var bottomInset:CGFloat = 0
    public var flip:Bool = true
    
    public weak var sdelegate:SelectDelegate?
    weak var table:TableView?
    var border:BorderType?

    
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        backgroundColor = .clear
        self.autoresizesSubviews = false
        usesAlternatingRowBackgroundColors = false
        layerContentsRedrawPolicy = .never
        usesAutomaticRowHeights = false
    }
    
    override func becomeFirstResponder() -> Bool {
        return false
    }
    
    override func rect(ofRow row: Int) -> NSRect {
        return super.rect(ofRow: row)
    }
    override func row(at point: NSPoint) -> Int {
        return super.row(at: point)
    }
    override func rows(in rect: NSRect) -> NSRange {
        return super.rows(in: rect)
    }
    
    var realVisibleRect: NSRect {
        return super.visibleRect
    }
    
    override var visibleRect: NSRect {
        let rect = super.visibleRect
        var result = rect
        if let animatingContentRect = self.table?.clipView.animatingContentRect {
            result = result.union(animatingContentRect)
        }
        if let keep = self.table?.resizeKeepRect {
            result = result.union(keep)
        }
        return result == rect ? rect : result.intersection(self.bounds)
    }
    
    override func isAccessibilityElement() -> Bool {
        return TGUIKitAccessibility.isEnabled
    }
    override func accessibilityParent() -> Any? {
        return TGUIKitAccessibility.parent(of: self, default: { super.accessibilityParent() })
    }
    override func accessibilityRole() -> NSAccessibility.Role? {
        return TGUIKitAccessibility.isEnabled ? (table?.accessibilityListRole ?? .list) : super.accessibilityRole()
    }
    override func accessibilityPerformCancel() -> Bool {
        return table?.accessibilityCancel?() ?? false
    }
    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformCancel) {
            return TGUIKitAccessibility.isEnabled && table?.accessibilityCancel != nil
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }
    override func accessibilityChildren() -> [Any]? {
        return TGUIKitAccessibility.isEnabled ? accessibilityRowElements() : nil
    }
    override func accessibilityRows() -> [any NSAccessibilityRow]? {
        return TGUIKitAccessibility.isEnabled ? accessibilityRowElements().compactMap { $0 as? NSAccessibilityRow } : nil
    }
    override func accessibilityVisibleRows() -> [any NSAccessibilityRow]? {
        return accessibilityRows()
    }
    private func accessibilityRowArray(_ attribute: NSAccessibility.Attribute) -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return nil
        }
        switch attribute {
        case .children, .rows, .visibleRows, .visibleChildren, NSAccessibility.Attribute(rawValue: "AXChildrenInNavigationOrder"):
            return accessibilityRowElements()
        case .selectedRows, .selectedChildren, .columns, .visibleColumns, .selectedColumns, .visibleCells, .selectedCells, .columnHeaderUIElements:
            return []
        default:
            return nil
        }
    }
    override func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any? {
        if let rows = accessibilityRowArray(attribute) {
            return rows
        }
        return super.accessibilityAttributeValue(attribute)
    }
    override func accessibilityArrayAttributeCount(_ attribute: NSAccessibility.Attribute) -> Int {
        if let rows = accessibilityRowArray(attribute) {
            return rows.count
        }
        return super.accessibilityArrayAttributeCount(attribute)
    }
    override func accessibilityArrayAttributeValues(_ attribute: NSAccessibility.Attribute, index: Int, maxCount: Int) -> [Any] {
        if let rows = accessibilityRowArray(attribute) {
            guard index >= 0, index < rows.count, maxCount > 0 else {
                return []
            }
            return Array(rows[index ..< min(rows.count, index + maxCount)])
        }
        return super.accessibilityArrayAttributeValues(attribute, index: index, maxCount: maxCount)
    }
    override func accessibilityIndex(ofChild child: Any) -> Int {
        if TGUIKitAccessibility.isEnabled, let index = accessibilityRowElements().firstIndex(where: { ($0 as AnyObject) === (child as AnyObject) }) {
            return index
        }
        return super.accessibilityIndex(ofChild: child)
    }
    override func accessibilitySelectedRows() -> [any NSAccessibilityRow]? {
        return []
    }
    override func accessibilityRowCount() -> Int {
        return accessibilityRowViews().count
    }
    override func accessibilityColumns() -> [Any]? {
        return []
    }
    override func accessibilityVisibleColumns() -> [Any]? {
        return []
    }
    override func accessibilitySelectedColumns() -> [Any]? {
        return []
    }
    override func accessibilityColumnCount() -> Int {
        return 0
    }
    override func accessibilityVisibleCells() -> [Any]? {
        return []
    }
    override func accessibilitySelectedCells() -> [Any]? {
        return []
    }
    override func accessibilityCell(forColumn column: Int, row: Int) -> Any? {
        return nil
    }
    override func accessibilityHeader() -> Any? {
        return nil
    }
    override func accessibilityColumnHeaderUIElements() -> [Any]? {
        return []
    }

    private var accessibilityProxies: [AnyHashable: TableRowAccessibilityElement] = [:]
    static let accessibilityRowWindow = 100

    func accessibilityRowElements() -> [Any] {
        guard let table = table, numberOfRows > 0 else {
            return []
        }
        let visible = rows(in: visibleRect)
        let center = visible.location == NSNotFound ? 0 : visible.location
        let lower = max(0, center - TGFlipableTableView.accessibilityRowWindow)
        let upper = min(numberOfRows, table.count, center + max(visible.length, 0) + TGFlipableTableView.accessibilityRowWindow)
        var result: [Any] = []
        var alive: Set<AnyHashable> = []
        guard lower < upper else {
            return []
        }
        for row in lower ..< upper {
            if NSLocationInRange(row, visible), let view = rowView(atRow: row, makeIfNecessary: false) as? TableRowView, !view.isHidden {
                if view.isAccessibilityElement() {
                    result.append(view.accessibilityStandIn)
                } else {
                    result.append(contentsOf: NSAccessibility.unignoredChildren(from: [view]))
                }
                continue
            }
            let item = table.item(at: row)
            guard item.accessibilityHasContent, !item.accessibilityIsSpacer else {
                continue
            }
            alive.insert(item.stableId)
            let proxy: TableRowAccessibilityElement
            if let current = accessibilityProxies[item.stableId] {
                proxy = current
            } else {
                proxy = TableRowAccessibilityElement(table: self, item: item)
                accessibilityProxies[item.stableId] = proxy
            }
            proxy.item = item
            result.append(proxy)
        }
        accessibilityProxies = accessibilityProxies.filter { alive.contains($0.key) }
        return isFlipped ? result : result.reversed()
    }

    func accessibilityRowViews() -> [TableRowView] {
        let range = rows(in: visibleRect)
        guard range.location != NSNotFound, range.length > 0 else {
            return []
        }
        var result: [TableRowView] = []
        for row in range.location ..< range.location + range.length {
            if let view = rowView(atRow: row, makeIfNecessary: false) as? TableRowView, !view.isHidden {
                result.append(view)
            }
        }
        return result
    }
    
    override public static var isCompatibleWithResponsiveScrolling: Bool {
        return true
    }
    
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    var _mouseDownCanMoveWindow: Bool = false
    override var mouseDownCanMoveWindow: Bool {
        return _mouseDownCanMoveWindow
    }
    
    override var isFlipped: Bool {
        return flip
    }
    

    override var wantsUpdateLayer: Bool {
        return true
    }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    override var isOpaque: Bool {
        return false
    }

    
    override func hitTest(_ point: NSPoint) -> NSView? {
        return super.hitTest(point)
    }
    
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }
    
    
    func draw(_ layer: CALayer, in ctx: CGContext) {

        
       
        if let border = border {
            
            ctx.setFillColor(presentation.colors.border.cgColor)
            
            if border.contains(.Top) {
                ctx.fill(NSMakeRect(0, NSHeight(self.frame) - .borderSize, NSWidth(self.frame), .borderSize))
            }
            if border.contains(.Bottom) {
                ctx.fill(NSMakeRect(0, 0, NSWidth(self.frame), .borderSize))
            }
            if border.contains(.Left) {
                ctx.fill(NSMakeRect(0, 0, .borderSize, NSHeight(self.frame)))
            }
            if border.contains(.Right) {
                ctx.fill(NSMakeRect(NSWidth(self.frame) - .borderSize, 0, .borderSize, NSHeight(self.frame)))
            }
            
        }
    }

    private var beforeRange: NSRange = NSMakeRange(NSNotFound, 0)
    private var mouseDown: Bool = false

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 1 {
            mouseDown = true
            let point = self.convert(event.locationInWindow, from: nil)
            let beforeRange = self.rows(in: NSMakeRect(point.x, point.y, 1, 1))
            self.beforeRange = beforeRange
        }
    }
    
    override func mouseUp(with event: NSEvent) {
        let point = self.convert(event.locationInWindow, from: nil)
        let range = self.rows(in: NSMakeRect(point.x, point.y, 1, 1));
        if range.length > 0, table != nil, mouseDown {
            mouseDown = false
            if beforeRange.location == range.location {
                sdelegate?.selectRow(index: range.location)
            }
        }
        mouseDown = false
    }
    
    var liveWidth:CGFloat = 0
    
    override func viewWillStartLiveResize() {
        super.viewWillStartLiveResize()
        liveWidth = frame.width
    }
    
    
    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        if liveWidth != frame.width {
            liveWidth = frame.width
            table?.layoutItems()
        }
    }
    
    override func layout() {
        super.layout()
    }
    
    
   

}

public class TableScrollListener : NSObject {
    fileprivate let uniqueId:UInt32 = arc4random()
    public var handler:(ScrollPosition)->Void
    public let dispatchWhenVisibleRangeUpdated: Bool
    fileprivate var first: Bool = true
    fileprivate var dispatchRange: NSRange = NSMakeRange(NSNotFound, 0)
    public init(dispatchWhenVisibleRangeUpdated: Bool = true, _ handler:@escaping(ScrollPosition)->Void) {
        self.dispatchWhenVisibleRangeUpdated = dispatchWhenVisibleRangeUpdated
        self.handler = handler
    }
    
}

open class TableView: ScrollView, NSTableViewDelegate,NSTableViewDataSource,SelectDelegate,InteractionContentViewProtocol, AppearanceViewProtocol {
    
    private var rightBorder: View? = nil
    public var accessibilityListRole: NSAccessibility.Role = .list
    public var accessibilityCancel: (() -> Bool)?
    
    
    public var getBackgroundColor:()->NSColor = { presentation.colors.background } {
        didSet {
            if super.layer?.backgroundColor != .clear {
                super.layer?.backgroundColor = self.getBackgroundColor().cgColor
            }
            self.needsDisplay = true

        }
    }
    
    public var supplyment: InteractionContentViewProtocol? = nil

    var list:[TableRowItem] = [TableRowItem]()

    public func enumerateExistingItemViews(with callback:(TableRowItem, TableRowView)->Void) {
        let count = self.count
        var pairs: [(TableRowItem, TableRowView)] = []
        var hasStaleIndex = false
        self.tableView.enumerateAvailableRowViews({ rowView, row in
            if row >= 0 && row < count, let view = rowView as? TableRowView {
                let item = self.list[row]
                if item.index == row {
                    pairs.append((item, view))
                } else {
                    hasStaleIndex = true
                }
            }
        })
        if hasStaleIndex {
            for item in list {
                if let view = viewNecessary(at: item.index) {
                    callback(item, view)
                }
            }
        } else {
            for (item, view) in pairs {
                callback(item, view)
            }
        }
    }

    private func enumerateExistingViews(with callback:(TableRowView)->Void) {
        let count = self.count
        self.tableView.enumerateAvailableRowViews({ rowView, row in
            if row >= 0 && row < count, let view = rowView as? TableRowView {
                callback(view)
            }
        })
    }
    var tableView:TGFlipableTableView
    
    public var allItems:[TableRowItem] {
        return list
    }
    
    public var view: NSTableView {
        return tableView
    }
    
    
    weak public var delegate:TableViewDelegate?
    private var listhash:[AnyHashable:TableRowItem] = [AnyHashable:TableRowItem]();
    
    private let mergePromise:Promise<TableUpdateTransition> = Promise()
    private let mergeDisposable:MetaDisposable = MetaDisposable()
    
    public var selectedhash:AnyHashable? = nil
    public var highlitedHash:AnyHashable? = nil

    public var isUpdating: Bool {
        return self.updating
    }
    private var updating:Bool = false
    
    private var previousScroll:ScrollPosition?
    public var needUpdateVisibleAfterScroll:Bool = false
    private var scrollHandler:(_ scrollPosition:ScrollPosition) ->Void = {_ in}
    
    private var scrollListeners:[TableScrollListener] = []
    
    public var emptyChecker: (([TableRowItem]) -> Bool)? = nil
    
    public var updatedItems:(([TableRowItem])->Void)? {
        didSet {
            updatedItems?(self.list)
        }
    }
    
    public private(set) var mergingTransition: TableUpdateTransition?
    public var afterSetupItem:((TableRowView, TableRowItem)->Void)?
    
    public var emptyItem:TableRowItem? {
        didSet {
            emptyItem?.table = self
            updateEmpties()
        }
    }
    private var emptyView:TableRowView?
    
    public func addScroll(listener:TableScrollListener) {
        var found: Bool = false
        for enumerate in scrollListeners {
            if enumerate.uniqueId == listener.uniqueId {
                found = true
                break
            }
        }
        if !found {
            scrollListeners.append(listener)
        }
    }
    
    
    public var bottomInset:CGFloat = 0 {
        didSet {
            tableView.bottomInset = bottomInset
        }
    }
    
    open override func viewDidChangeBackingProperties() {
        
    }
    
    open func updateLocalizationAndTheme(theme: PresentationTheme) {
        if super.layer?.backgroundColor != .clear {
            super.layer?.backgroundColor = self.getBackgroundColor().cgColor
        }
        rightBorder?.backgroundColor = theme.colors.border
        self.needsDisplay = true
    }
    
    
    public func removeScroll(listener:TableScrollListener) {
        var index:Int = 0
        var found:Bool = false
        for enumerate in scrollListeners {
            if enumerate.uniqueId == listener.uniqueId {
                found = true
                break
            }
            index += 1
        }
        
        if found {
            scrollListeners.remove(at: index)
        }
        
    }
    
    public var count:Int {
        get {
            return self.list.count
        }
    }
    

    open override var isFlipped: Bool {
        return true
    }

    public var isAtBottom: Bool {
        let offset = clipView.destination?.y ?? clipView.bounds.minY
        if tableView.isFlipped {
            return offset >= max(-contentInsets.top, documentSize.height - clipView.bounds.height) - 0.5
        }
        return offset <= 0.5
    }
    
    public override init(frame frameRect: NSRect) {
        self.tableView = TGFlipableTableView(frame: frameRect.size.bounds)
        self.tableView.wantsLayer = true
        self.tableView.autoresizesSubviews = false
        super.init(frame: frameRect)
        self.autoresizingMask = []
        updateAfterInitialize(isFlipped:true, drawBorder: false)
    }
    
    public init(frame frameRect: NSRect, isFlipped:Bool = true, bottomInset:CGFloat = 0, drawBorder: Bool = false) {
        self.tableView = TGFlipableTableView(frame: frameRect.size.bounds)
        self.tableView.wantsLayer = true
        self.tableView.autoresizesSubviews = false
        super.init(frame: frameRect)
        self.autoresizingMask = []
        updateAfterInitialize(isFlipped: isFlipped, drawBorder: drawBorder)
    }

    public convenience init() {
        self.init(frame: NSZeroRect)
    }
    
    public var border:BorderType? {
        didSet {
            self.clipView.border = border
            self.tableView.border = border
            
            if border == [.Right] {
                if rightBorder == nil {
                    rightBorder = View()
                    rightBorder?.backgroundColor = presentation.colors.border
                    addSubview(rightBorder!)
                    needsLayout = true
                }
            } else {
                rightBorder?.removeFromSuperview()
                rightBorder = nil
            }
        }
    }
    
    open override var backgroundColor: NSColor {
        didSet {
        }
    }
    
    public func setIsFlipped(_ flipped: Bool)  {
        self.tableView.flip = flipped
    }
    
    public func updateAfterInitialize(isFlipped:Bool = true, bottomInset:CGFloat = 0, drawBorder: Bool = false) {

        
        self.tableView.flip = isFlipped
        if #available(macOS 11.0, *) {
            self.tableView.style = .fullWidth
        }
        self.automaticallyAdjustsContentInsets = false

        clipView.autoresizingMask = []
        clipView.autoresizesSubviews = false
        
        self.tableView.autoresizingMask = []
        self.tableView.rowSizeStyle = .custom

        self.autoresizesSubviews = false

        self.tableView.table = self
        
        self.bottomInset = bottomInset
        self.tableView.bottomInset = bottomInset
        
        if drawBorder {
            self.clipView.border = BorderType([.Right])
            self.tableView.border = BorderType([.Right])
        }
     
        self.hasVerticalScroller = true;

        self.documentView = self.tableView;
        

        
        self.tableView.delegate = self;
        self.tableView.dataSource = self;
        self.tableView.sdelegate = self
        self.tableView.allowsColumnReordering = false
        self.tableView.headerView = nil;
        self.tableView.intercellSpacing = NSMakeSize(0, 0)
        self.tableView.columnAutoresizingStyle = .noColumnAutoresizing

       
        
        mergeDisposable.set(mergePromise.get().start(next: { [weak self] (transition) in
            self?.merge(with: transition)
        }))
        
    }
    
    
    
    
    open override func layout() {
        super.layout()
        
        self.beginTableUpdates()
        let item = TableRowItem(.zero, stableId: arc4random64())
        let _ = self.addItem(item: item)
        self.remove(at: self.count - 1)
        self.endTableUpdates()
        
        if let emptyView = emptyView, let superview = superview {
            emptyView.frame = bounds
            emptyView.centerX(y: superview.frame.height - emptyView.frame.height)
        }
       
        if needsLayouItemsOnNextTransition {
            layoutItems()
        }
        if let rightBorder = rightBorder {
            rightBorder.frame = NSMakeRect(frame.width - .borderSize, 0, .borderSize, frame.height)
        }
    }
    
    
    func layoutIfNeeded(with range:NSRange, oldWidth:CGFloat) {
        
        
        let visibleItems = self.visibleItems()
        beginTableUpdates()
        for i in range.min ..< range.max {
            let item = self.item(at: i)
            let before = item.heightValue
            let updated = item.makeSize(frame.width, oldWidth: oldWidth)
            let after = item.heightValue
            let needsHeightUpdate = (before != after && updated) || item.instantlyResize || inLiveResize
            if needsHeightUpdate {
                reloadData(row: i, animated: false, animateIfAlreadyAnimating: false)
                noteHeightOfRow(i, false)
            } else if oldWidth != frame.width, let view = item.view {
                view.setFrameSize(NSSize(width: frame.width, height: after))
                view.updateLayout(size: view.frame.size, transition: .immediate)
            }
        }
        endTableUpdates()
        if !tableView.inLiveResize && oldWidth != 0 {
            saveScrollState(visibleItems)
        }
        
        for listener in scrollListeners {
            listener.handler(self.scrollPosition().current)
        }
    }
    
    public var _scrollWillStartLiveScrolling:(()->Void)?
    public var _scrollDidLiveScrolling:(()->Void)?
    public var _scrollDidEndLiveScrolling:(()->Void)?
    
    public private(set) var liveScrolling: Bool = false

    open func scrollWillStartLiveScrolling() {
        self.clipView.cancelScrolling()
        _scrollWillStartLiveScrolling?()
        liveScrolling = true
    }

    open func scrollDidLiveScrolling() {
        _scrollDidLiveScrolling?()
    }
    
    
    public var updateScrollPoint:((NSPoint)->NSPoint)? = nil
    private var beginPendingTime:CFAbsoluteTime?
    
    public var scrollDidUpdate: ((ScrollPosition)->Void)? = nil
    
    
    private var scrollUpdateScheduled: Bool = false

    private func updateScroll() {

        self.scrollDidChangedBounds()

        if self.updating == true {
            return
        }
        var isNextCallLocked: Bool {
            if let beginPendingTime = beginPendingTime {
                if CFAbsoluteTimeGetCurrent() - beginPendingTime < 0.05 {
                    return true
                }
            }
            beginPendingTime = CFAbsoluteTimeGetCurrent()
            return false
        }
        
        let reqCount = self.count / 6
        
        let scroll = self.scrollPosition(self.visibleRows())
        
        if (!self.updating && !self.clipView.isAnimateScrolling) {
            
            let range = scroll.current.visibleRows
            
            if range.location == NSNotFound {
                return;
            }
            
            if(scroll.current.rect != self.previousScroll?.rect) {

                switch(scroll.current.direction) {
                case .top:
                    if(range.location  <= reqCount) {
                        if !isNextCallLocked {
                            self.scrollHandler(scroll.current)
                        }
                        self.previousScroll = scroll.current
                    }
                case .bottom:
                    if(self.count - (range.location + range.length) <= reqCount) {
                        if !isNextCallLocked {
                            self.scrollHandler(scroll.current)
                        }
                        self.previousScroll = scroll.current
                    }
                case .none:
                    if !isNextCallLocked {
                        self.scrollHandler(scroll.current)
                    }
                    self.previousScroll = scroll.current
                }
            }
            
        }
        
        for listener in self.scrollListeners {
            if !listener.dispatchWhenVisibleRangeUpdated || listener.first || !NSEqualRanges(scroll.current.visibleRows, listener.dispatchRange) {
                listener.handler(scroll.current)
                listener.first = false
                listener.dispatchRange = scroll.current.visibleRows
            }
        }
        
        if self.needUpdateVisibleAfterScroll {
            let range = self.visibleRows()
            for i in range.location ..< range.location + range.length {
                if let view = self.viewNecessary(at: i) {
                    view.updateMouse(animated: false)
                }
            }
        }
    }
    
    open func scrollDidChangedBounds() {
        self.scrollDidLiveScrolling()
        
        
        var point = self.clipView.bounds.origin
        if let updateScrollPoint = updateScrollPoint {
            point = updateScrollPoint(point)
        }
        if self.scrollDidUpdate != nil {
            let documentRect = contentView.documentRect
            let position = ScrollPosition(NSMakeRect(point.x, point.y, documentRect.width, documentRect.height), .none, NSMakeRange(0, 0))
            self.scrollDidUpdate?(position)
        }

    }
    
    open func scrollDidEndLiveScrolling() {
        liveScrolling = false
        _scrollDidEndLiveScrolling?()
    }
    
    private var scrollObservers: [NSObjectProtocol] = []

    private func clipBoundsChanged() {
        if self.scrollUpdateScheduled {
            return
        }
        self.scrollUpdateScheduled = true
        DispatchQueue.main.async {
            self.scrollUpdateScheduled = false
            self.updateScroll()
        }
    }
    
    private func removeScrollObservers() {
        for observer in scrollObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        scrollObservers.removeAll()
    }
    
    open override func viewDidMoveToSuperview() {
        removeScrollObservers()
        if superview != nil {
            let clipView = self.contentView
            
            scrollObservers.append(NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: self, queue: nil, using: { [weak self] _ in
                self?.scrollDidEndLiveScrolling()
            }))
            
            scrollObservers.append(NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: self, queue: nil, using: { [weak self] _ in
                self?.scrollWillStartLiveScrolling()
            }))
            
            scrollObservers.append(NotificationCenter.default.addObserver(forName: NSScrollView.didLiveScrollNotification, object: self, queue: nil, using: { [weak self] _ in
                self?.scrollDidLiveScrolling()
            }))
            

            scrollObservers.append(NotificationCenter.default.addObserver(forName: NSScrollView.boundsDidChangeNotification, object: clipView, queue: nil, using: { [weak self] _ in
                guard let self = self, self.superview != nil else {
                    return
                }
                self.clipBoundsChanged()
            }))
            
        } else {
           NotificationCenter.default.removeObserver(self)
        }
    }
    
    
    @inline(__always)
    public func optionalItem(at: Int) -> TableRowItem? {
        guard at >= 0 else { return nil }
        let items = list
        return at < items.count ? items[at] : nil
    }
    
    private var needsLayouItemsOnNextTransition:Bool = false
   
    public func layoutItems() {

        let visibleItems = self.visibleItems()
        
        self.beginTableUpdates()
        self.enumerateItems { item in
            _ = item.makeSize(frame.width, oldWidth: item.width)
            reloadData(row: item.index, animated: false)
            return true
        }
        self.endTableUpdates()
        
        
        self.saveScrollState(visibleItems)
        
        self.needsLayouItemsOnNextTransition = false
    }
    
    public override var _mouseDownCanMoveWindow: Bool {
        didSet {
            clipView._mouseDownCanMoveWindow = _mouseDownCanMoveWindow
            tableView._mouseDownCanMoveWindow = _mouseDownCanMoveWindow
        }
    }
    
    open override var mouseDownCanMoveWindow: Bool {
        return _mouseDownCanMoveWindow
    }
    
    public func saveScrollState(_ visibleItems: [(TableRowItem,CGFloat,CGFloat)]) -> Void {
        if !visibleItems.isEmpty {
            var nrect:NSRect = NSZeroRect
            
            let strideTo:StrideTo<Int> = stride(from: visibleItems.count - 1, to: -1, by: -1)
            
            for i in strideTo {
                let visible = visibleItems[i]
                if let item = self.item(stableId: visible.0.stableId) {
                    
                    nrect = rectOf(item: item)
                    
                    if let view = viewNecessary(at: i) {
                        if view.isInsertionAnimated {
                            break
                        }
                    }
                    
                    let y:CGFloat
                    if !tableView.isFlipped {
                        y = nrect.minY - (frame.height - visible.1) + nrect.height
                    } else {
                        y = nrect.minY - visible.1
                    }
                    
                    self.clipView.updateBounds(to: NSMakePoint(0, y))
                    break
                }
            }
        }
    }
    
    
  
    
    
    public func resetScrollNotifies() ->Void {
        self.previousScroll = nil
        resetScroll()
    }
    
    public func scrollUp(offset: CGFloat = 30.0) {
        let baseY = clipView.destination?.y ?? clipView.bounds.minY
        self.clipView.scroll(to: NSMakePoint(0, min(baseY + offset, clipView.bounds.maxY)), animated: true, timingFunction: .linear, duration: 0.35)
        self.reflectScrolledClipView(clipView)
    }

    public func scrollDown(offset: CGFloat = 30.0) {
        let baseY = clipView.destination?.y ?? clipView.bounds.minY
        self.clipView.scroll(to: NSMakePoint(0, max(baseY - offset, 0)), animated: true, timingFunction: .linear, duration: 0.35)
        self.reflectScrolledClipView(clipView)
    }
    
    public func notifyScrollHandlers() -> Void {
        let scroll = scrollPosition(visibleRows()).current
        for listener in scrollListeners {
            listener.handler(scroll)
        }
    }

    public var topVisibleRow:Int? {
        let visible = visibleItems()
        if !isFlipped {
            return visible.first?.0.index
        } else {
            return visible.last?.0.index
        }
    }
    
    open override func setFrameOrigin(_ newOrigin: NSPoint) {
        super.setFrameOrigin(newOrigin);
        self.updateTrackingAreas();
    }
    
    required public convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public func isSelected(_ item:TableRowItem) ->Bool {
        return selectedhash == item.stableId
    }
    
    public func item(stableId:AnyHashable) -> TableRowItem? {
        return self.listhash[stableId];
    }
    
    public func index(of:TableRowItem) -> Int? {
        if let it = self.listhash[of.stableId] {
            return self.list.firstIndex(of: it)
        }
        return nil
    }
    
    private var _window:Window? {
        return window as? Window
    }
    
    public func insert(item:TableRowItem, at:Int = 0, redraw:Bool = true, animation:NSTableView.AnimationOptions = .none) -> Bool {
        self.listhash[item.stableId] = item;
        let at = min(at, list.count)
        self.list.insert(item, at: at);
        item.table = self;
        item._index = at
        if frame.width > 0 {
            if item.premeasuredWidth != frame.width {
                _ = item.makeSize(frame.width, oldWidth: item.oldWidth)
            }
            item.premeasuredWidth = nil
        }
        let animation = animation != .none ? item.animatable ? animation : .none : .none
        
        NSAnimationContext.current.duration = animation != .none ? duration : 0.0
        NSAnimationContext.current.timingFunction = animation == .none ? nil : CAMediaTimingFunction(name: .easeOut)
        if(redraw) {
            self.tableView.insertRows(at: IndexSet(integer: at), withAnimation: animation)
        }
        
        return true;
        
    }
    
    public func addItem(item:TableRowItem, redraw:Bool = true, animation:NSTableView.AnimationOptions = .none) -> Bool {
        return self.insert(item: item, at: self.count, redraw: redraw, animation:animation)
    }
    
    public func insert(items:[TableRowItem], at:Int = 0, redraw:Bool = true, animation:NSTableView.AnimationOptions = .none) -> Void {
        
        
        var current:Int = 0;
        for item in items {
            
            if(self.insert(item: item, at: at + current, redraw: false)) {
                current += 1;
            }
            
        }
        
        if(current != 0 && redraw) {
            self.tableView.insertRows(at: IndexSet(integersIn: at ..< current + at), withAnimation: animation)
            self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: at ..< current + at))

        }
        
    }
    
    
    public var firstItem:TableRowItem? {
        return self.list.first
    }
    
    public var lastItem:TableRowItem? {
        return self.list.last
    }
    
    public func noteHeightOfRowWithVerticalAnimation(_ row: Int) {
        var previous: [(view: TableRowView, stableId: AnyHashable, y: CGFloat)] = []
        enumerateExistingViews(with: { view in
            if let item = view.item {
                previous.append((view, item.stableId, view.frame.minY))
            }
        })
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            noteHeightOfRow(row, false)
            layoutSubtreeIfNeeded()
        }
        var shifts: [(index: Int, shift: CGFloat)] = []
        var handled = Set<ObjectIdentifier>()
        for entry in previous where entry.view.superview === tableView && entry.view.item?.stableId == entry.stableId {
            handled.insert(ObjectIdentifier(entry.view))
            let shift = entry.view.frame.minY - entry.y
            if let item = entry.view.item {
                shifts.append((item.index, shift))
            }
            entry.view.layer?.animateTableRowShift(shift, duration: duration)
        }
        guard !shifts.isEmpty else {
            return
        }
        enumerateVisibleViews(with: { view in
            guard !handled.contains(ObjectIdentifier(view)), let item = view.item else {
                return
            }
            if let shift = TableRowShiftPlan.nearestShift(to: item.index, pivot: row, in: shifts) {
                view.layer?.animateTableRowShift(shift, duration: duration)
            }
        }, force: true)
    }

    public func noteHeightOfRow(_ row:Int, _ animated:Bool = true) {
        guard row >= 0 && row < self.count else {
            return
        }
        coordinated {
            self.applyHeightOfRow(row, animated)
        }
    }

    private func applyHeightOfRow(_ row: Int, _ animated: Bool) {
        guard row >= 0 && row < self.count else {
            return
        }
        let geometryAnimated = animated && !instantRowGeometry
        if !geometryAnimated {
            NSAnimationContext.current.duration = 0
            NSAnimationContext.current.timingFunction = nil
        }
        tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        let item = self.item(at: row)
        let height = item.heightValue
        
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: duration, curve: .easeOut) : .immediate
        if let view = item.view {
            view.set(item: item, animated: animated)
            view.updateLayout(size: NSMakeSize(frame.width, height), transition: transition)
            (geometryAnimated ? transition : .immediate).updateFrame(view: view, frame: CGRect(origin: view.frame.origin, size: NSMakeSize(frame.width, height)))
        }
    }
    
    
    
    public func reloadData(row:Int, animated:Bool = false, options: NSTableView.AnimationOptions = .effectFade, presentAsNew: Bool = false, animateIfAlreadyAnimating: Bool = true) -> Void {
        if let view = self.viewNecessary(at: row) {
            let item = self.item(at: row)

            if view.isKind(of: item.viewClass()) && !presentAsNew {
                
                let height:CGFloat = item.heightValue
                let width:CGFloat = frame.width

                let rect = CGRect(origin: view.frame.origin, size: CGSize(width: width, height: height))
                
                let animated = (animated || (animateIfAlreadyAnimating && view.layer?.animation(forKey: "position") != nil)) && view.canAnimateUpdate(item)
                let geometryAnimated = animated && !instantRowGeometry

                
                let transition: ContainedViewLayoutTransition = animated ? .animated(duration: duration, curve: .easeOut) : .immediate
                
                
                view.set(item: item, animated: animated)
                view.updateLayout(size: rect.size, transition: transition)
                (geometryAnimated ? transition : .immediate).updateFrame(view: view, frame: rect)
                NSAnimationContext.current.duration = geometryAnimated ? duration : 0.0
                NSAnimationContext.current.timingFunction = geometryAnimated ? CAMediaTimingFunction(name: .easeOut) : nil
                self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
                
                return
            }
        }
        if let item = self.optionalItem(at: row) {
            let animated = visibleRows().contains(row) && item.view != nil && animated
            let geometryAnimated = animated && !instantRowGeometry
            NSAnimationContext.current.duration = geometryAnimated ? duration : 0.0
            NSAnimationContext.current.timingFunction = geometryAnimated ? CAMediaTimingFunction(name: .easeOut) : nil
            self.tableView.beginUpdates()
            self.tableView.removeRows(at: IndexSet(integer: row), withAnimation: geometryAnimated ? options : [.none])
            self.tableView.insertRows(at: IndexSet(integer: row), withAnimation: geometryAnimated ? options : [.none])
            self.tableView.endUpdates()
            if animated, !geometryAnimated, let view = self.viewNecessary(at: row) {
                view.layer?.animateAlpha(from: 0, to: 1, duration: duration)
            }
        }

    }
    
    fileprivate func reloadHeightItems() {
        beginTableUpdates()
        self.enumerateItems { item -> Bool in
            if item.reloadOnTableHeightChanged {
                self.reloadData(row: item.index)
            }
            return true
        }
        endTableUpdates()
    }
    
    public func moveItem(from:Int, to:Int, redraw:Bool = true, animation:NSTableView.AnimationOptions = .none) -> Void {
        let item:TableRowItem = self.item(at:from);
        let animation: NSTableView.AnimationOptions = animation != .none ? item.animatable ? animation : .none : .none
        NSAnimationContext.current.duration = animation != .none ? duration : 0.0
        NSAnimationContext.current.timingFunction = animation != .none ? CAMediaTimingFunction(name: .easeOut) : nil
        
        self.list.remove(at: from);
        
        self.list.insert(item, at: to);
        
        item._index = to
        
        if(redraw) {
            self.reloadData(row: to)
        }
        
    }
    
    public func beginUpdates() -> Void {
        updating = true
        resetScroll(visibleRows())
        self.previousScroll = nil
    }
    
    public func endUpdates() -> Void {
        updating = false
        resetScroll(visibleRows())
        self.previousScroll = nil
    }
    
    public func rectOf(item:TableRowItem) -> NSRect {
        let index = item.index
        if index >= 0, index < self.list.count, self.list[index] === item {
            let rect = self.tableView.rect(ofRow: index)
            return CGRect(origin: CGPoint(x: round(rect.minX), y: round(rect.minY)), size: rect.size)
        }
        guard let item = self.item(stableId: item.stableId) else {
            return .zero
        }
        let rect = self.tableView.rect(ofRow: item.index)

        return CGRect(origin: CGPoint(x: round(rect.minX), y: round(rect.minY)), size: rect.size)
    }
    
    public func rectOf(index:Int) -> NSRect {
        if index >= 0 && index < list.count {
            return self.tableView.rect(ofRow: index)
        }
        return .zero
    }
    
    public func remove(at:Int, redraw:Bool = true, animation:NSTableView.AnimationOptions = .none) -> Void {
        if at < count {
            let item = self.list.remove(at: at);
            self.listhash.removeValue(forKey: item.stableId)
            
                        
            item._index = nil

            let animation: NSTableView.AnimationOptions = animation != .none ? item.animatable ? animation : .none : .none
            NSAnimationContext.current.duration = animation == .none ? 0.0 : duration
            NSAnimationContext.current.timingFunction = animation == .none ? nil : CAMediaTimingFunction(name: .easeOut)

            if(redraw) {
                self.tableView.removeRows(at: IndexSet(integer:at), withAnimation: animation)
            }
        }
    }
    
    public func removeAll(redraw:Bool = true, animation:NSTableView.AnimationOptions = .none) -> Void {
        let count:Int = self.count;
       
        self.beginTableUpdates()
        if(redraw) {
            self.tableView.removeRows(at: IndexSet(integersIn: 0 ..< count), withAnimation:  animation != .none ? .effectFade : .none)
        }
        self.list.removeAll()
        self.listhash.removeAll()
        self.endTableUpdates()
        
        var bp = 0
        bp += 1
    }
    
    public var isEmpty:Bool {
        
        if let emptyChecker = emptyChecker {
            return emptyChecker(self.list)
        }
        
        return self.list.isEmpty || (!tableView.isFlipped && list.count == 1)
    }
    
    public func reloadData(width: CGFloat? = nil) -> Void {
        self.beginTableUpdates()
        self.enumerateItems { item -> Bool in
            _ = item.makeSize(width ?? frame.width)
            self.reloadData(row: item.index)
            return true
        }
        self.endTableUpdates()
    }
    
    public func item(at:Int) -> TableRowItem {
        return self.list[at]
    }
    
    public func visibleRows(_ insetHeight:CGFloat = 0) -> NSRange {
        let visibleRect = self.tableView.realVisibleRect
        var rect = NSMakeRect(0, documentOffset.y, visibleRect.width, visibleRect.height).insetBy(dx: 0, dy: -insetHeight)
        if insetHeight == 0, contentInsets.top > 0 {
            rect.size.height -= contentInsets.top
        }
        let range = self.tableView.rows(in: rect)
        return range
    }
    
    public var listHeight:CGFloat {
        var height:CGFloat = 0
        for item in list {
            height += item.heightValue
        }
        return height
    }
    
    public func row(at point:NSPoint) -> Int {
        return tableView.row(at: NSMakePoint(point.x, point.y - bottomInset))
    }
    
    public func viewNecessary(at row:Int, makeIfNecessary: Bool = false) -> TableRowView? {
        if row < 0 || row >= count {
            if row == -1000 {
                return emptyView
            }
            return nil
        }
        return self.tableView.rowView(atRow: row, makeIfNecessary: makeIfNecessary) as? TableRowView
    }
    
    public func select(item:TableRowItem, notify:Bool = true, byClick:Bool = false) -> Bool {

        if let delegate = delegate, delegate.isSelectable(row: item.index, item: item) {
            if(self.item(stableId:item.stableId) != nil) {
                if !notify || delegate.selectionWillChange(row: item.index, item: item, byClick: byClick) {
                    let new = item.stableId != selectedhash
                    if new {
                        self.cancelSelection();
                    }
                    self.selectedhash = item.stableId
                    self.cancelHighlight()
                    item.prepare(true)
                    self.reloadData(row:item.index, animated: true)
                    self.reloadAdjacent(row: item.index, animated: true)
                    if notify {
                        delegate.selectionDidChange(row: item.index, item: item, byClick:byClick, isNew:new)
                    }
                    return true;
                }
            }
        }
        return false;

    }

    private func reloadAdjacent(row: Int, animated: Bool) {
        if row > 0 {
            self.reloadData(row: row - 1, animated: animated)
        }
        if row < self.list.count - 1 {
            self.reloadData(row: row + 1, animated: animated)
        }
    }
    
    public func highlight(item:TableRowItem, notify:Bool = true, byClick:Bool = false) -> Bool {

        if let delegate = delegate, delegate.isSelectable(row: item.index, item: item) {
            if(self.item(stableId:item.stableId) != nil) {
                if !notify || delegate.selectionWillChange(row: item.index, item: item, byClick: byClick) {
                    let new = item.stableId != selectedhash
                    if new {
                        self.cancelHighlight();
                    }
                    highlitedHash = item.stableId
                    item.prepare(true)
                    self.reloadData(row:item.index, animated: true)
                    self.reloadAdjacent(row: item.index, animated: true)
                    return true;
                }
            }
        }
        return false;

    }
    
    public func cancelSelection() -> Void {
        if let hash = selectedhash {
            if let item = self.item(stableId: hash) {
                item.prepare(false)
                selectedhash = nil
                self.reloadData(row:item.index, animated: true)
                self.reloadAdjacent(row: item.index, animated: true)
            } else {
                selectedhash = nil
            }
        }

    }
    
    public func cancelHighlight() -> Void {
        if let hash = highlitedHash {
            if let item = self.item(stableId: hash) {
                item.prepare(false)
                highlitedHash = nil
                self.reloadData(row: item.index, animated: true)
                self.reloadAdjacent(row: item.index, animated: true)
            } else {
                highlitedHash = nil
            }
        }

    }
    
    
    func rowView(item:TableRowItem) -> TableRowView {
        let identifier:String = item.identifier
        
        
        var view: NSView? = self.tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(rawValue: identifier), owner: self.tableView)

        if(view == nil) {
            view = makeView(for: item)
            view?.identifier = NSUserInterfaceItemIdentifier(rawValue: identifier)
        }
        if view!.frame.height != item.heightValue {
            view?.setFrameSize(NSMakeSize(frame.width, item.heightValue))
        }
        return view as! TableRowView;
    }
    
    private func makeView(for item: TableRowItem) -> TableRowView {
        let vz = item.viewClass() as! TableRowView.Type
        let view = vz.init(frame:NSMakeRect(0, 0, frame.width, item.heightValue))
        return view
    }
    
    public func numberOfRows(in tableView: NSTableView) -> Int {
        return self.count;
    }
    
    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        return max(self.item(at: row).heightValue, 1)
    }
    
    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        return false;
    }
    
    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        
        return nil
    }
    

  
    public func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let item = self.item(at: row)
        
        let view: TableRowView = self.rowView(item: item);
        
        let size = NSMakeSize(item.width, item.height)
        
        if view.frame.size != size {
            view.setFrameSize(size)
        }
        view.set(item: item, animated: false)
        view.updateLayout(size: NSMakeSize(item.width, item.height), transition: .immediate)
        self.afterSetupItem?(view, item)

        
        return view
    }

    
    public func visibleItems() -> [(TableRowItem,CGFloat,CGFloat)]  {
        
        var list:[(TableRowItem,CGFloat,CGFloat)] = []
        
        let visible = visibleRows()
        
        for i in visible.min ..< visible.max {
            let item = self.item(at: i)
            let rect = rectOf(index: i)
            if !tableView.isFlipped {
                let top = frame.height - (rect.minY - documentOffset.y) - rect.height
                let bottom = (rect.minY - documentOffset.y)
                list.append((item,top,bottom))
            } else {
                let top = rect.minY - documentOffset.y
                let bottom = frame.height - (rect.minY - documentOffset.y) - rect.height
                list.append((item,top,bottom))
            }
            
        }
        
        
        return list;

    }
    
    public func beginTableUpdates() {
        self.tableView.beginUpdates()
    }
    
    public func endTableUpdates() {
        self.tableView.endUpdates()
    }
    
    public func merge(with transition:Signal<TableUpdateTransition, NoError>) {
        mergePromise.set(transition |> deliverOnMainQueue)
    }
    
    private var first:Bool = true
    
   
    
    @discardableResult public func merge(with transition:TableUpdateTransition, appearAnimated: Bool = false) -> Bool {
        var result = false
        coordinated {
            result = self.merge(with: transition, forceApply: false, appearAnimated: appearAnimated)
        }
        return result
    }
    
    
    private var processedIds: [Int64] = []
    public var mergesSaveVisibleInOneGroup: Bool = false
    public var instantRowGeometry: Bool = false
    public var changeCoordinator: ((() -> Void) -> Void)?
    private var coordinatingChange = false

    public static var rowContentDuration: Double {
        return duration
    }

    private func coordinated(_ change: () -> Void) {
        guard let changeCoordinator, !coordinatingChange else {
            change()
            return
        }
        coordinatingChange = true
        changeCoordinator(change)
        coordinatingChange = false
    }
    private var pendingAnimatedScrollListener: TableScrollListener?
    
    private var lastAppliedScroll: TableScrollState?
    
    @discardableResult private func merge(with transition:TableUpdateTransition, forceApply: Bool, appearAnimated: Bool) -> Bool {
        
        
        if processedIds.contains(transition.uniqueId)  {
            return false
        }
        self.processedIds.append(transition.uniqueId)
        if self.processedIds.count > 32 {
            self.processedIds.removeFirst(self.processedIds.count - 32)
        }
        
        if transition.isEmpty, lastAppliedScroll == transition.state {
            return false
        }
            
        self.lastAppliedScroll = transition.state
        
        assertOnMainThread()
        assert(!updating)

        let outerMergingTransition = mergingTransition
        mergingTransition = transition
        defer { mergingTransition = outerMergingTransition }

        let deleted = transition.deleted
        let updated = transition.updated

        var groupInOne = false
        var groupedListHeight: CGFloat?
        if !groupInOne, mergesSaveVisibleInOneGroup, !appearAnimated, !transition.animated, case let .saveVisible(side, false) = transition.state {
            switch side {
            case .aroundIndex:
                break
            case .lower, .upper:
                let rows = tableView.numberOfRows
                let current = rows > 0 ? tableView.rect(ofRow: 0).union(tableView.rect(ofRow: rows - 1)).height : 0
                let removed = deleted.reduce(CGFloat(0)) { $0 + ($1 < list.count ? list[$1].heightValue : 0) }
                let added = transition.inserted.reduce(CGFloat(0)) { $0 + $1.1.heightValue }
                let next = current - removed + added
                let clipHeight = clipView.bounds.height
                if tableView.frame.height == current, current > clipHeight, next > clipHeight {
                    groupInOne = true
                    groupedListHeight = next
                }
            }
        }
        
        if case .saveVisible = transition.state {
            clipView.cancelScrolling()
        }
        
        resetScrollNotifies()

        
        let oldEmpty = self.isEmpty
        
        self.beginUpdates()
        
        let documentOffset = self.documentOffset
        
        
        let visibleItems = self.visibleItems()
        let visibleRange = self.visibleRows()
        let resizeAnchor = self.resizeAnchor(for: transition)

        for (_, item) in list.enumerated() {
            item._index = nil
        }
        
        

        var inserted:[(TableRowItem, NSTableView.AnimationOptions)] = []
        var removed:[(Int, TableRowItem)] = []
        
        if groupInOne {
            self.tableView.beginUpdates()
        }
        
                
        if transition.grouping && !transition.isEmpty, !transition.state.isNone, !groupInOne {
            self.tableView.beginUpdates()
        }
        
        for rdx in deleted.reversed() {
            let effect:NSTableView.AnimationOptions
            if instantRowGeometry {
                effect = .none
            } else if case let .none(interface) = transition.state, interface != nil {
                effect = (visibleRange.indexIn(rdx) || !transition.animateVisibleOnly) ? .effectFade : .none
            } else {
                effect = transition.animated && (visibleRange.indexIn(rdx) || !transition.animateVisibleOnly) ? .effectFade : .none
            }
            if rdx < visibleRange.location {
                removed.append((rdx, item(at: rdx)))
            }
            self.remove(at: rdx, redraw: true, animation:effect)
        }
        
        for (i, item) in list.enumerated() {
            item._index = i
        }
        
        if transition.grouping && !transition.isEmpty, !transition.state.isNone, !groupInOne {
            self.tableView.endUpdates()
        }
                

        if transition.grouping && !transition.isEmpty, !transition.state.isNone, !groupInOne {
            self.tableView.beginUpdates()
        }
        
        for (idx, item) in transition.inserted {
            let effect:NSTableView.AnimationOptions
            if instantRowGeometry {
                effect = .none
            } else if case let .none(interface) = transition.state, interface != nil {
                effect = .none
            } else {
                effect = transition.animated && (visibleRange.indexIn(idx) || visibleRange.isNone || !transition.animateVisibleOnly) ? .effectFade : .none
            }
            _ = self.insert(item: item, at:idx, redraw: true, animation: effect)

            if item.animatable {
                inserted.append((item, effect))
            }
        }
        if groupInOne, !transition.inserted.isEmpty {
            self.tableView.noteHeightOfRows(withIndexesChanged: IndexSet(transition.inserted.map { $0.0 }))
        }
        if let groupedListHeight, tableView.frame.height != groupedListHeight {
            self.tableView.setFrameSize(NSSize(width: tableView.frame.width, height: groupedListHeight))
        }
        
        for (i, item) in list.enumerated() {
            item._index = i
        }
        
        if transition.grouping && !transition.isEmpty, !transition.state.isNone, !groupInOne {
            self.tableView.endUpdates()
        }
        
        
        for inserted in inserted {
            var accept: Bool = true
            let index = inserted.0.index
            
            let item: TableRowItem?
            
            if let current = removed.first(where: { $0.0 == index })?.1 {
                item = current
            } else if let current = updated.first(where: { $0.0 == index })?.1 {
                item = current
            } else {
                item = nil
            }
            
            if let item = item {
                if object_getClassName(item) == object_getClassName(inserted.0) {
                    accept = false
                }
            }
            if case let .none(interface) = transition.state, interface != nil {
                accept = false
            }
            inserted.0.view?.onInsert(inserted.1, appearAnimated: appearAnimated && accept && !deleted.contains(inserted.0.index))
            if instantRowGeometry, transition.animated, let layer = inserted.0.view?.layer {
                layer.animateAlpha(from: 0, to: 1, duration: duration)
            }
        }
        
                
        let state: TableScrollState
        
        if case .none = transition.state, !transition.deleted.isEmpty || !transition.inserted.isEmpty {
            state = transition.state
        } else {
            state = transition.state
        }
        
        
        func saveVisible(_ side: TableSavingSide) {

            self.clipView.cancelScrolling()
            var nrect:NSRect = NSZeroRect
            
            let strideTo:StrideTo<Int>
            
            var aroundIndex: AnyHashable?
            
            if !tableView.isFlipped {
                switch side {
                case .lower:
                    strideTo = stride(from: 0, to: visibleItems.count, by: 1)
                case .upper:
                    strideTo = stride(from: visibleItems.count - 1, to: -1, by: -1)
                case .aroundIndex(let index):
                    aroundIndex = index
                    strideTo = stride(from: 0, to: visibleItems.count, by: 1)
                }
            } else {
                switch side {
                case .upper:
                    strideTo = stride(from: visibleItems.count - 1, to: -1, by: -1)
                case .lower:
                    strideTo = stride(from: 0, to: visibleItems.count, by: 1)
                case .aroundIndex(let index):
                    aroundIndex = index
                    strideTo = stride(from: 0, to: visibleItems.count, by: 1)
                }
            }
                        
            for i in strideTo {
                let visible = visibleItems[i]
                
                if let aroundIndex = aroundIndex {
                    if aroundIndex != visible.0.stableId {
                        continue
                    }
                }
                
                var item = self.item(stableId: visible.0.stableId)
                if item == nil {
                    if let groupStableId = delegate?.findGroupStableId(for: visible.0.stableId) {
                        item = self.item(stableId: groupStableId)
                    }
                }
                if let item = item {
                    
                    if !item.canBeAnchor {
                        continue
                    }
                    

                    
                    nrect = rectOf(item: item)
                    
                    if let view = viewNecessary(at: i) {
                        if view.isInsertionAnimated {
                            break
                        }
                    }
                    
                    let y:CGFloat
                    
                    if !tableView.isFlipped {
                        y = nrect.minY - (frame.height - visible.1) + nrect.height
                    } else {
                        y = nrect.minY - visible.1
                    }
                    self.clipView.updateBounds(to: NSMakePoint(0, y), cancel: true)
                    break
                }
            }
        }
        switch state {
        case .none:
            break
        case .bottom, .top, .center:
            self.scroll(to: transition.state, previousDocumentOffset: documentOffset)
        case .up, .down, .upOffset:
            self.scroll(to: transition.state, previousDocumentOffset: documentOffset)
        case let .saveVisible(side, animated):
            if case .aroundIndex = side, !animated {
                break
            }
            saveVisible(side)
        case .animate:
            break
        }
              
        var nonAnimatedItems: [(Int, TableRowItem)] = []
        var animatedItems: [(Int, TableRowItem)] = []
        var resizeItems: [(Int, TableRowItem, Bool)] = []

        for (index,item) in updated {
            var animated: Bool
            animated = (visibleRange.indexIn(index) || !transition.animateVisibleOnly)
            if case .saveVisible = state {
                animated = transition.animated
            } else if case .none(nil) = state {
                animated = transition.animated
            }
            if let resizeAnchor = resizeAnchor, resizeAnchor.stableId == item.stableId {
                if resizeAnchor.animated {
                    resizeItems.append((index, item, true))
                    continue
                }
                animated = false
            }
            if let resizeAnchor, !instantRowGeometry {
                let heightIsChanging = resizeAnchor.presented[item.stableId].map { abs($0.height - item.heightValue) > 0.5 } ?? false
                resizeItems.append((index, item, resizeAnchor.animated && (animated || heightIsChanging)))
            } else if animated {
                animatedItems.append((index, item))
            } else {
                nonAnimatedItems.append((index, item))
            }
        }
        
        listhash.removeAll(keepingCapacity: true)
        for item in list {
            listhash[item.stableId] = item
        }
        
        let visible = self.visibleItems()

        if !groupInOne {
            self.beginTableUpdates()
        }
        for (index, item) in nonAnimatedItems {
            replace(item: item, at: index, animated: false)
        }
        for (index, item, animated) in resizeItems {
            replaceForResize(item: item, at: index, animated: animated)
        }
        if !groupInOne {
            self.endTableUpdates()
        }
        if !tableView.isFlipped, !nonAnimatedItems.isEmpty, changeCoordinator == nil {
            switch transition.state {
            case .none, .top:
                saveScrollState(visible)
            default:
                break
            }
        }

        for (index, item) in animatedItems {
            replace(item: item, at: index, animated: true)
        }
       
        if groupInOne {
            self.tableView.endUpdates()
        }
        
        self.endUpdates()

        if case let .none(animation) = state, !oldEmpty {
            let result = animation?.animate(table: self, documentOffset: documentOffset, added: inserted.map { $0.0 }, removed: removed.map { $0.1 }, previousRange: visibleRange)
            if let result, result.isEmpty, !transition.isEmpty, contentView.bounds.minY > 0 {
                saveVisible(.lower)
            }
        }

        if case let .saveVisible(side, animated) = state, case .aroundIndex = side, !animated {
            saveVisible(side)
        }

        if let resizeAnchor = resizeAnchor {
            apply(resizeAnchor)
        }
        
        
        self.updatedItems?(self.list)
        

        if oldEmpty != isEmpty || first {
            updateEmpties(animated: !first)
        }
        
        first = false
        performScrollEvent(transition.animated)
        return true
    }
    
    private struct PendingResizeAnchor {
        let stableId: AnyHashable
        let anchor: TableRowResizeAnchor
        let oldRect: NSRect
        let offset: CGFloat
        let animated: Bool
        let presented: [AnyHashable: NSRect]
    }

    private static let resizeAnimationKey = "tableRowResize.position"
    fileprivate var resizeKeepRect: NSRect?
    private var resizeKeepToken = 0

    private static let resizeBoundsKey = "tableRowResize.bounds"

    private func presentedFrame(_ view: NSView) -> NSRect {
        if let layer = view.layer, let animation = layer.animation(forKey: TableView.resizeAnimationKey), layer.animationKeys()?.count == 1 {
            return view.frame.offsetBy(dx: 0, dy: TableRowResizeAnchor.inflightOffset(animation, now: layer.convertTime(CACurrentMediaTime(), from: nil)))
        }
        return view.layer?.presentation()?.frame ?? view.frame
    }

    private func resizeAnchor(for transition: TableUpdateTransition) -> PendingResizeAnchor? {
        switch transition.state {
        case let .none(interface):
            if interface != nil, !transition.inserted.isEmpty || !transition.deleted.isEmpty {
                return nil
            }
        case let .saveVisible(side, _):
            if case .aroundIndex = side {
                return nil
            }
        default:
            return nil
        }
        let visibleRange = tableView.rows(in: tableView.visibleRect)
        func distance(_ index: Int) -> Int {
            guard visibleRange.length > 0 else {
                return 0
            }
            if index < visibleRange.location {
                return visibleRange.location - index
            }
            if index >= visibleRange.location + visibleRange.length {
                return index - (visibleRange.location + visibleRange.length - 1)
            }
            return 0
        }
        let candidates = transition.updated.enumerated().sorted { lhs, rhs in
            let left = distance(lhs.element.0), right = distance(rhs.element.0)
            return left != right ? left < right : lhs.offset < rhs.offset
        }.map(\.element)
        for (_, item) in candidates {
            guard let previous = self.item(stableId: item.stableId), let anchor = item.resizeAnchor(previous: previous) else {
                continue
            }
            let oldRect = rectOf(item: previous)
            guard oldRect.height > 0 else {
                continue
            }
            var animated = transition.animated
            if case let .none(interface) = transition.state, interface != nil {
                animated = true
            }
            if animated {
                if let view = viewNecessary(at: previous.index), view.isKind(of: item.viewClass()) {
                    animated = view.canAnimateUpdate(item) && !liveScrolling
                } else {
                    animated = false
                }
            }
            var presented: [AnyHashable: NSRect] = [:]
            if animated {
                let updatedHeight = transition.updated.reduce(CGFloat(0)) { height, update in
                    guard let previous = self.item(stableId: update.1.stableId) else {
                        return height
                    }
                    return height + abs(update.1.heightValue - previous.heightValue)
                }
                let removedHeight = transition.deleted.reduce(CGFloat(0)) { $0 + (self.optionalItem(at: $1)?.heightValue ?? 0) }
                let insertedHeight = transition.inserted.reduce(CGFloat(0)) { $0 + $1.1.heightValue }
                let range = tableView.rows(in: tableView.visibleRect.insetBy(dx: 0, dy: -(updatedHeight + removedHeight + insertedHeight)))
                let clip = clipView.layer?.presentation()?.bounds.minY ?? clipView.bounds.minY
                for index in range.location ..< NSMaxRange(range) {
                    if let row = self.optionalItem(at: index) {
                        let frame = viewNecessary(at: index).map(presentedFrame) ?? rectOf(index: index)
                        presented[row.stableId] = frame.offsetBy(dx: 0, dy: -clip)
                    }
                }
            }
            let offset = clipView.destination?.y ?? clipView.bounds.minY
            return PendingResizeAnchor(stableId: item.stableId, anchor: anchor, oldRect: oldRect, offset: offset, animated: animated, presented: presented)
        }
        return nil
    }

    private func replaceForResize(item: TableRowItem, at index: Int, animated: Bool) {
        guard index < count else {
            return
        }
        let view = viewNecessary(at: index, makeIfNecessary: animated)
        let prev = list[index]
        listhash.removeValue(forKey: prev.stableId)
        list[index] = item
        listhash[item.stableId] = item
        item.table = self
        item._index = index
        if frame.width > 0 {
            if item.premeasuredWidth != frame.width {
                _ = item.makeSize(frame.width, oldWidth: prev.oldWidth)
            }
            item.premeasuredWidth = nil
        }
        guard let view, view.isKind(of: item.viewClass()) else {
            reloadData(row: index, animated: false, animateIfAlreadyAnimating: false)
            return
        }
        let animated = animated && view.canAnimateUpdate(item)
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: duration, curve: .easeOut) : .immediate
        view.set(item: item, animated: animated)
        view.updateLayout(size: NSMakeSize(frame.width, item.heightValue), transition: transition)
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.timingFunction = nil
        tableView.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
    }

    private func apply(_ pending: PendingResizeAnchor) {
        guard let item = self.item(stableId: pending.stableId) else {
            return
        }
        let newRect = rectOf(item: item)
        let height = clipView.bounds.height
        let minimum: CGFloat = tableView.isFlipped ? -contentInsets.top : 0
        let maximum = max(minimum, documentSize.height - height)
        let target = TableRowResizeAnchor.offset(anchor: pending.anchor, oldRect: pending.oldRect, newRect: newRect, offset: pending.offset, viewport: height, flipped: tableView.isFlipped, range: minimum ... maximum)
        let transition: ContainedViewLayoutTransition = pending.animated && !instantRowGeometry ? .animated(duration: duration, curve: .easeOut) : .immediate
        item.view?.applyResizeAnchor(pending.anchor, transition: transition)
        if changeCoordinator == nil {
            let current = clipView.destination?.y ?? clipView.bounds.minY
            if abs(target - current) > 0.25 || clipView.isAnimateScrolling {
                clipView.updateBounds(to: NSMakePoint(0, target), cancel: pending.animated)
            }
        }
        guard pending.animated, !instantRowGeometry else {
            return
        }
        resizeKeepToken &+= 1
        let token = resizeKeepToken
        let afterShift = newRect.maxY - pending.oldRect.maxY
        let visibleNow = NSMakeRect(0, target, frame.width, height)
        let visibleBefore = NSMakeRect(0, pending.offset, frame.width, height)
        let viewport = NSRect(origin: .zero, size: clipView.bounds.size)
        var keepRect = visibleNow.union(visibleBefore).union(visibleBefore.offsetBy(dx: 0, dy: afterShift))
        for (stableId, frame) in pending.presented where frame.intersects(viewport) {
            if let row = self.item(stableId: stableId) {
                keepRect = keepRect.union(rectOf(item: row))
            }
        }
        resizeKeepRect = keepRect
        tableView.needsLayout = true
        tableView.layoutSubtreeIfNeeded()
        let rows = tableView.rows(in: keepRect)
        CATransaction.begin()
        for index in rows.location ..< rows.location + rows.length {
            guard let row = optionalItem(at: index), let view = viewNecessary(at: index, makeIfNecessary: true), let layer = view.layer else {
                continue
            }
            let isAnchored = row.stableId == pending.stableId
            let model = rectOf(index: index)
            let usesMaxY = !isAnchored && tableView.isFlipped
            let edge = usesMaxY ? model.maxY : model.minY
            let now = edge - target
            let old: CGFloat
            if let presented = pending.presented[row.stableId] {
                old = usesMaxY ? presented.maxY : presented.minY
            } else {
                old = edge - (index > item.index ? afterShift : 0) - pending.offset
            }
            let delta = old - now
            layer.removeAnimation(forKey: TableView.resizeAnimationKey)
            layer.removeAnimation(forKey: TableView.resizeBoundsKey)
            let oldHeight = pending.presented[row.stableId]?.height ?? (isAnchored ? pending.oldRect.height : nil)
            if let oldHeight, abs(oldHeight - layer.bounds.height) > 0.25 {
                let bounds = CABasicAnimation(keyPath: "bounds")
                bounds.fromValue = NSValue(rect: NSMakeRect(layer.bounds.minX, layer.bounds.minY, layer.bounds.width, oldHeight))
                bounds.toValue = NSValue(rect: layer.bounds)
                bounds.duration = duration
                bounds.timingFunction = CAMediaTimingFunction(name: .easeOut)
                bounds.isRemovedOnCompletion = true
                layer.add(bounds, forKey: TableView.resizeBoundsKey)
            }
            guard abs(delta) > 0.25 else {
                continue
            }
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: NSMakePoint(0, delta))
            animation.toValue = NSValue(point: .zero)
            animation.isAdditive = true
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.isRemovedOnCompletion = true
            layer.add(animation, forKey: TableView.resizeAnimationKey)
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) { [weak self] in
            guard let self = self, self.resizeKeepToken == token else {
                return
            }
            self.resizeKeepRect = nil
            self.tableView.needsLayout = true
        }
    }

    public func updateEmpties(animated: Bool = false) {
        if let emptyItem = emptyItem {
            if isEmpty {
                if let empt = emptyView, !empt.isKind(of: emptyItem.viewClass()) || empt.item != emptyItem {
                    emptyView?.removeFromSuperview()
                    emptyView = nil
                }
                if emptyView == nil {
                    let vz = emptyItem.viewClass() as! TableRowView.Type
                    emptyView = vz.init(frame:bounds)
                    emptyView?.identifier = identifier
                    if animated, let emptyView = emptyView {
                        emptyView.layer?.animateAlpha(from: 0, to: 1, duration: duration)
                    }
                }
                
                if emptyView?.superview == nil {
                    addSubview(emptyView!)
                }
                
                if let emptyView = emptyView, let superview = superview {
                    emptyView.frame = bounds
                    emptyView.centerX(y: superview.frame.height - emptyView.frame.height)
                    
                    if animated {
                        emptyView.layer?.animatePosition(from: emptyView.frame.origin.offsetBy(dx: 0, dy: 25), to: emptyView.frame.origin)
                    }
                }
               
                
                emptyView?.set(item: emptyItem)
                emptyView?.needsLayout = true
                
                tableView._change(opacity: 0, animated: animated)
            } else {
                if let emptyView = emptyView {
                    self.emptyView = nil
                    if animated {
                        emptyView.layer?.animateAlpha(from: 1, to: 0, duration: duration, removeOnCompletion: false, completion: { [weak emptyView] completed in
                            emptyView?.removeFromSuperview()
                        })
                        if animated {
                            emptyView.layer?.animatePosition(from: emptyView.frame.origin, to: emptyView.frame.origin.offsetBy(dx: 0, dy: 25), removeOnCompletion: false)
                        }
                    } else {
                        emptyView.removeFromSuperview()
                    }
                }
                tableView._change(opacity: 1, animated: animated)
            }
        }
        
    }
    
    
    public func replace(item:TableRowItem, at index:Int, animated:Bool) {
        if index < count {
            let prev = list[index]
            listhash.removeValue(forKey: list[index].stableId)
            list[index] = item
            listhash[item.stableId] = item
            item.table = self
            item._index = index
            if frame.width > 0 {
                if item.premeasuredWidth != frame.width {
                    _ = item.makeSize(frame.width, oldWidth: prev.oldWidth)
                }
                item.premeasuredWidth = nil
            }
            reloadData(row: index, animated: animated, presentAsNew: false)
        }
    }

    public func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        
        if let supplyment = supplyment {
            return supplyment.contentInteractionView(for: stableId, animateIn: animateIn)
        }
        var item = self.item(stableId: stableId)
        if item == nil {
            if let groupStableId = delegate?.findGroupStableId(for: stableId) {
                item = self.item(stableId: groupStableId)
            }
        }
        
        if let item = item {
            let view = viewNecessary(at:item.index)
            if let view = view, !NSIsEmptyRect(view.visibleRect) {
                return view.interactionContentView(for: stableId, animateIn: animateIn)
            }
        }
        return nil
    }
    
    public func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        
        if let supplyment = supplyment {
            return supplyment.interactionControllerDidFinishAnimation(interactive: interactive, for: stableId)
        }
        
        var item = self.item(stableId: stableId)
        
        if item == nil {
            if let groupStableId = delegate?.findGroupStableId(for: stableId) {
                item = self.item(stableId: groupStableId)
            }
        }
        
        if let item = item {
            let view = viewNecessary(at:item.index)
            if let view = view, !NSIsEmptyRect(view.visibleRect) {
                view.interactionControllerDidFinishAnimation(interactive: interactive, innerId: stableId)
            }
        }
    }
    
    public func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
        
        if let supplyment = supplyment {
            return supplyment.addAccesoryOnCopiedView(for: stableId, view: view)
        }
        
        var item = self.item(stableId: stableId)

        if item == nil {
            if let groupStableId = delegate?.findGroupStableId(for: stableId) {
                item = self.item(stableId: groupStableId)
            }
        }
        
        if let item = item {
            let rowView = viewNecessary(at:item.index)
            if let rowView = rowView, !NSIsEmptyRect(view.visibleRect) {
                rowView.addAccesoryOnCopiedView(innerId: stableId, view: view)
            }
        }
    }
    
    public func videoTimebase(for stableId: AnyHashable) -> CMTimebase? {
        var item = self.item(stableId: stableId)
        
        if item == nil {
            if let groupStableId = delegate?.findGroupStableId(for: stableId) {
                item = self.item(stableId: groupStableId)
            }
        }
        
        if let item = item {
            let view = viewNecessary(at:item.index)
            if let view = view, !NSIsEmptyRect(view.visibleRect) {
                return view.videoTimebase(for: stableId)
            }
            
        }
        
        return nil
    }
    
    public func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {
        
        if let supplyment = supplyment {
            return supplyment.applyTimebase(for: stableId, timebase: timebase)
        }
        
        var item = self.item(stableId: stableId)
        
        if item == nil {
            if let groupStableId = delegate?.findGroupStableId(for: stableId) {
                item = self.item(stableId: groupStableId)
            }
        }
        
        if let item = item {
            let view = viewNecessary(at:item.index)
            if let view = view, !NSIsEmptyRect(view.visibleRect) {
                view.applyTimebase(for: stableId, timebase: timebase)
            }
        }
        
    }

    func selectRow(index: Int) {
        if self.count > index {
            _ = self.select(item: self.item(at: index), byClick:true)
        }
    }
    
    public override func change(size: NSSize, animated: Bool, _ save:Bool = true, removeOnCompletion: Bool = true, duration:Double = 0.2, timingFunction: CAMediaTimingFunctionName = CAMediaTimingFunctionName.easeOut, completion:((Bool)->Void)? = nil) {
        
        
        if animated {

            if !tableView.isFlipped {
                
                if self.frame.size != size {
                    let bounds = self.layer?.presentation()?.bounds ?? self.bounds
                    let y = (size.height - bounds.height)

                    self.layer?.animateBoundsOriginYAdditive(from: -y, to: 0, duration: duration)

                    
                    if let layer = contentView.layer {
                        let animation = layer.makeAnimation(from: NSNumber(value: -y), to: NSNumber(value: 0), keyPath: "bounds.size.height", timingFunction: timingFunction, duration: duration, additive: true)
                        layer.add(animation, forKey: "height")
                    }
                }
                return
            }
        }
        
        super.change(size: size, animated: animated, removeOnCompletion: removeOnCompletion, duration: duration, timingFunction: timingFunction, completion: completion)
    }
        
    public func scroll(to state:TableScrollState, inset:NSEdgeInsets = NSEdgeInsets(), timingFunction: CAMediaTimingFunctionName = .spring, toVisible:Bool = false, ignoreLayerAnimation: Bool = false, previousDocumentOffset: CGPoint? = nil, completion: @escaping(Bool)->Void = { _ in }) {
        
        var rowRect:NSRect = bounds
        let documentOffset = previousDocumentOffset
        
        let findItem:(AnyHashable)->TableRowItem? = { [weak self] stableId in
            var item: TableRowItem? = self?.item(stableId: stableId)
            if item == nil {
                if let groupStableId = self?.delegate?.findGroupStableId(for: stableId) {
                    item = self?.item(stableId: groupStableId)
                }
            }
            return item
        }
        
        var item:TableRowItem?
        var targetStableId: AnyHashable?
        var animate:Bool = false
        var focus: TableScrollFocus = .init(focus: false)
        var relativeInset: CGFloat = 0
        var innerId: AnyHashable? = nil
        var addition: CGFloat = 0
        switch state {
        case let .center(stableId, _innerId, _animate, _focus, _inset):
            item = findItem(stableId)
            targetStableId = stableId
            animate = _animate
            relativeInset = _inset
            focus = _focus
            innerId = _innerId
        case let .bottom(stableId, _innerId, _animate, _focus, _inset):
            item = findItem(stableId)
            targetStableId = stableId
            animate = _animate
            relativeInset = _inset
            focus = _focus
            innerId = _innerId
        case let .top(stableId, _innerId, _animate, _focus, _inset):
            item = findItem(stableId)
            targetStableId = stableId
            animate = _animate
            relativeInset = _inset
            focus = _focus
            innerId = _innerId
            addition = -contentInsets.top
        case let .down(_animate):
            animate = _animate
            if !tableView.isFlipped {
                rowRect.origin = NSZeroPoint
            } else {
                rowRect.origin = NSMakePoint(0, max(0, documentSize.height - frame.height + contentInsets.bottom))
            }
        case let .up(_animate):
            animate = _animate
            if !tableView.isFlipped {
                rowRect.origin = NSMakePoint(0, max(documentSize.height,frame.height))
            } else {
               rowRect.origin = NSZeroPoint
            }
        case let .upOffset(_animate, offset):
            animate = _animate
            if !tableView.isFlipped {
                rowRect.origin = NSMakePoint(0, max(documentSize.height,frame.height))
            } else {
                rowRect.origin = NSMakePoint(0,  -contentInsets.top)
            }
            relativeInset = offset
        default:
            fatalError("for scroll to item, you can use only .top, center, .bottom enumeration")
        }
        
        innerId = innerId ?? focus.innerId.flatMap(AnyHashable.init)
        
        let bottomInset = self.bottomInset != 0 ? (self.bottomInset) : 0
        let contentBottomInset: CGFloat = tableView.isFlipped ? contentInsets.bottom : 0
        let height:CGFloat = max(0, frame.height - contentBottomInset)

        let documentHeight = documentSize.height
        
        if documentHeight < height {
            if focus.focus, let targetStableId = targetStableId {
                DispatchQueue.main.async { [weak self] in
                    if let item = findItem(targetStableId), let view = self?.viewNecessary(at: item.index, makeIfNecessary: true) {
                        view.focusAnimation(innerId, text: focus.string, range: focus.range)
                        focus.action?(view.interactableView)
                    }
                }
            }
            completion(item != nil)
            return
        }
        
        if let item = item {
            rowRect = self.rectOf(item: item)
            var state = state
            if case let .center(id, innerId, animated, focus, inset) = state, rowRect.height > height {
                state = .top(id: id, innerId: innerId, animated: animated, focus: focus, inset: inset)
            }
            switch state {
            case .bottom:
                if tableView.isFlipped {
                    rowRect.origin.y -= (height - rowRect.height) - bottomInset
                }
            case .top:
                if !tableView.isFlipped {
                    rowRect.origin.y -= (height - rowRect.height) - bottomInset - contentInsets.top
                }
            case .center:
                if !tableView.isFlipped {
                    rowRect.origin.y -= floorToScreenPixels(backingScaleFactor, (height - rowRect.height) / 2.0) - bottomInset
                } else {
                    
                    if rowRect.maxY > height/2.0 {
                        rowRect.origin.y -= floorToScreenPixels(backingScaleFactor, (height - rowRect.height) / 2.0) - bottomInset
                    } else {
                        rowRect.origin.y = 0
                    }
                    

                }
    
            default:
                fatalError("not implemented")
            }
            
            if toVisible  {
                let view = self.viewNecessary(at: item.index)
                if let view = view, view.visibleRect.height == item.heightValue, contentBottomInset == 0 || self.rectOf(item: item).maxY <= clipView.bounds.maxY - contentBottomInset {
                    if focus.focus {
                        DispatchQueue.main.async {
                            view.focusAnimation(innerId, text: focus.string, range: focus.range)
                            focus.action?(view.interactableView)
                        }
                    }
                    completion(true)
                    return
                }
            }
        }
        
        rowRect.origin.y = round(min(max(rowRect.minY + relativeInset, (!tableView.isFlipped ? 0 : -contentInsets.top)), documentSize.height - height) + inset.top)
        
      
        
        if self.tableView.isFlipped {
            rowRect.origin.y = min(rowRect.origin.y, documentSize.height - clipView.bounds.height + contentBottomInset)
        }
        
        if let string = focus.string, let item {
            let inset = item.inset(for: string, range: focus.range)
            rowRect.origin.y -= inset
        }
        
        if clipView.bounds.minY != rowRect.minY {
            
            var applied = false
            let scrollListener = TableScrollListener({ [weak self, weak item] position in
                if let item = item, !applied {
                    DispatchQueue.main.async {
                        if let view = self?.viewNecessary(at: item.index), view.visibleRect.height > 10 {
                            applied = true
                            if focus.focus {
                                view.focusAnimation(innerId, text: focus.string, range: focus.range)
                            }
                        }
                    }
                }
            })
            
            if let pending = pendingAnimatedScrollListener {
                removeScroll(listener: pending)
                pendingAnimatedScrollListener = nil
            }
            addScroll(listener: scrollListener)
            
            let bounds = NSMakeRect(0, rowRect.minY + addition, clipView.bounds.width, clipView.bounds.height)
                        
            if animate {
                pendingAnimatedScrollListener = scrollListener
                clipView.scroll(to: bounds.origin, animated: animate, completion: { [weak self, weak item] completed in
                    if let `self` = self {
                        if completed {
                            scrollListener.handler(self.scrollPosition().current)
                        }
                        self.removeScroll(listener: scrollListener)
                        if self.pendingAnimatedScrollListener?.uniqueId == scrollListener.uniqueId {
                            self.pendingAnimatedScrollListener = nil
                        }
                        completion(completed)
                        self.scrollDidChangedBounds()
                        if completed {
                            self.notifyScrollHandlers()
                        }
                        if completed, let action = focus.action, let view = (item ?? targetStableId.flatMap(findItem))?.view?.interactableView {
                            action(view)
                        }
                    }
                })
            } else {
                self.clipView.updateBounds(to: bounds.origin)
                removeScroll(listener: scrollListener)
                scrollListener.handler(self.scrollPosition().current)
            }
        } else {
            if let targetStableId = targetStableId, item != nil {
                if focus.focus {
                    DispatchQueue.main.async { [weak self] in
                        if let item = findItem(targetStableId), let view = self?.viewNecessary(at: item.index, makeIfNecessary: true) {
                            view.focusAnimation(innerId, text: focus.string, range: focus.range)
                            focus.action?(view.interactableView)
                        }
                    }
                }
                completion(true)
            } else {
                if let documentOffset = documentOffset, documentOffset != clipView.documentOffset {
                    clipView.scroll(to: documentOffset, animated: false)
                    clipView.scroll(to: rowRect.origin, animated: animate)
                }
            }
        }
        
    }
    
    open override func accessibilityParent() -> Any? {
        return TGUIKitAccessibility.parent(of: self, default: { super.accessibilityParent() })
    }
    
    open override func setFrameSize(_ newSize: NSSize) {
        let visible = visibleItems()
        let oldWidth = frame.width
        let oldHeight = frame.height
        super.setFrameSize(newSize)
       
        if newSize.width > 0 || newSize.height > 0 {
            if oldWidth != frame.width, newSize.width > 0 && newSize.height > 0 {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0
                    context.allowsImplicitAnimation = false
                    self.tile()
                    self.tableView.setFrameSize(NSSize(width: frame.width, height: self.tableView.frame.height))
                    self.layoutIfNeeded(with: self.visibleRows(), oldWidth: oldWidth)
                }
            } else if oldHeight != frame.height {
                self.reloadHeightItems()
            }
        }

        if oldWidth != newSize.width, !inLiveResize && newSize.width > 0 && newSize.height > 0 {
            saveScrollState(visible)
        }
        if oldWidth != newSize.width, newSize.width > 0, !inLiveResize {
            scheduleStaleRowsLayout()
        }
    }

    private var staleRowsLayout: DispatchWorkItem?

    private func scheduleStaleRowsLayout() {
        staleRowsLayout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.staleRowsLayout = nil
            self?.layoutStaleRows()
        }
        staleRowsLayout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: work)
    }

    private func layoutStaleRows() {
        let width = frame.width
        guard width > 0, !inLiveResize else {
            return
        }
        let stale = list.indices.filter { list[$0].oldWidth > 0 && list[$0].oldWidth != width }
        guard !stale.isEmpty else {
            return
        }
        let visibleItems = self.visibleItems()
        beginTableUpdates()
        for index in stale {
            let item = list[index]
            _ = item.makeSize(width, oldWidth: item.oldWidth)
            reloadData(row: index, animated: false)
        }
        endTableUpdates()
        saveScrollState(visibleItems)
    }
    
    public func setScrollHandler(_ handler: @escaping (_ scrollPosition:ScrollPosition) ->Void) -> Void {
        
        scrollHandler = handler
        
    }
    
    
    public func enumerateItems(with callback:(TableRowItem)->Bool) {
        for item in list {
            if !callback(item) {
                break
            }
        }
    }
    
    public func enumerateItems(reversed: Bool = false, with callback:(TableRowItem)->Bool) {
        if reversed {
            for item in list.reversed() {
                if !callback(item) {
                    break
                }
            }
        } else {
            for item in list {
                if !callback(item) {
                    break
                }
            }
        }
    }
    
    public func enumerateVisibleItems(reversed: Bool = false, inset: CGFloat = 0, with callback: (TableRowItem) -> Bool) {
        let visible = visibleRows(inset)
        guard visible.length > 0, visible.location >= 0 else { return }
        let (sum, overflow) = visible.location.addingReportingOverflow(visible.length)
        let end = overflow ? Int.max : sum
        if reversed {
            let count = list.count
            guard visible.location < count else { return }
            for index in (visible.location..<min(end, count)).reversed() {
                guard let item = optionalItem(at: index), callback(item) else { break }
            }
        } else {
            for index in visible.location..<end {
                guard let item = optionalItem(at: index), callback(item) else { break }
            }
        }
    }

    public func enumerateViews(with callback:(TableRowView)->Bool) {
        for index in 0 ..< list.count {
            if let view = viewNecessary(at: index) {
                if !callback(view) {
                    break
                }
            }
        }
    }
    
    public func enumerateVisibleViews(with callback:(TableRowView)->Void, force: Bool = false) {
        let visibleRows = self.visibleRows()
        for index in visibleRows.location ..< visibleRows.location + visibleRows.length {
            if let view = viewNecessary(at: index, makeIfNecessary: force) {
                callback(view)
            }
        }
    }

    public func performScrollEvent(_ animated: Bool = false) -> Void {
        self.resetScroll(visibleRows())
    }
    
    deinit {
        mergeDisposable.dispose()
        removeScrollObservers()
    }
    
    
}

final class TableRowAccessibilityElement: NSAccessibilityElement {
    private weak var tableView: TGFlipableTableView?
    weak var item: TableRowItem?

    init(table: TGFlipableTableView, item: TableRowItem) {
        self.tableView = table
        self.item = item
        super.init()
    }

    private var row: Int? {
        guard let item = item, let tableView = tableView, let table = tableView.table else {
            return nil
        }
        let index = table.index(of: item)
        return index
    }

    override func isAccessibilityElement() -> Bool {
        return item?.accessibilityHasContent == true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return item?.accessibilityRole ?? .group
    }

    override func accessibilityLabel() -> String? {
        return item?.accessibilitySpokenLabel
    }

    override func accessibilityValue() -> Any? {
        return item?.accessibilitySpokenValue
    }

    override func accessibilityHelp() -> String? {
        return item?.accessibilityHelp
    }

    override func isAccessibilityEnabled() -> Bool {
        return item?.accessibilityIsEnabled ?? false
    }

    override func isAccessibilitySelected() -> Bool {
        return item?.accessibilityIsSelected ?? false
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let item else {
            return nil
        }
        let result = item.accessibilityCustomActions ?? []
        return result.isEmpty ? nil : result
    }

    override func accessibilityParent() -> Any? {
        return tableView
    }

    override func accessibilityIndex() -> Int {
        return row ?? 0
    }

    override func accessibilityFrame() -> NSRect {
        guard let tableView = tableView, let row = row, let window = tableView.window else {
            return .zero
        }
        let rect = tableView.convert(tableView.rect(ofRow: row), to: nil)
        return window.convertToScreen(rect)
    }

    override func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        if accessibilityFocused {
            scrollToVisible()
        }
        super.setAccessibilityFocused(accessibilityFocused)
    }

    override func accessibilityPerformPress() -> Bool {
        scrollToVisible()
        return item?.accessibilityPerformPress() ?? false
    }

    override func accessibilityPerformIncrement() -> Bool {
        return item?.accessibilityPerformIncrement() ?? false
    }

    override func accessibilityPerformDecrement() -> Bool {
        return item?.accessibilityPerformDecrement() ?? false
    }

    override func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformIncrement) || selector == #selector(accessibilityPerformDecrement) {
            return item?.accessibilityIsAdjustable == true
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override func accessibilityActionNames() -> [NSAccessibility.Action] {
        let actions: [NSAccessibility.Action] = [.press, .showMenu, NSAccessibility.Action(rawValue: "AXScrollToVisible")]
        return item?.accessibilityIsAdjustable == true ? actions + [.increment, .decrement] : actions
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let tableView = tableView, let row = row else {
            return false
        }
        tableView.scrollRowToVisible(row)
        tableView.layoutSubtreeIfNeeded()
        guard let view = tableView.rowView(atRow: row, makeIfNecessary: false) as? TableRowView else {
            return false
        }
        return view.accessibilityPerformShowMenu()
    }

    override func accessibilityPerformAction(_ action: NSAccessibility.Action) {
        if action.rawValue == "AXScrollToVisible" {
            scrollToVisible()
        } else if action == .press {
            _ = accessibilityPerformPress()
        } else if action == .showMenu {
            _ = accessibilityPerformShowMenu()
        } else if action == .increment {
            _ = accessibilityPerformIncrement()
        } else if action == .decrement {
            _ = accessibilityPerformDecrement()
        }
    }

    private func scrollToVisible() {
        guard let tableView = tableView, let row = row else {
            return
        }
        tableView.scrollRowToVisible(row)
    }
}

public final class TableRowViewAccessibilityElement: NSAccessibilityElement {
    private weak var view: TableRowView?

    init(view: TableRowView) {
        self.view = view
        super.init()
    }

    override public func isAccessibilityElement() -> Bool {
        return view?.isAccessibilityElement() ?? false
    }

    override public func accessibilityRole() -> NSAccessibility.Role? {
        return view?.accessibilityRole()
    }

    override public func accessibilitySubrole() -> NSAccessibility.Subrole? {
        return view?.accessibilitySubrole()
    }

    override public func accessibilityRoleDescription() -> String? {
        return view?.accessibilityRoleDescription()
    }

    override public func accessibilityLabel() -> String? {
        return view?.accessibilityLabel()
    }

    override public func accessibilityTitle() -> String? {
        return view?.accessibilityTitle()
    }

    override public func accessibilityValue() -> Any? {
        return view?.accessibilityValue()
    }

    override public func accessibilityHelp() -> String? {
        return view?.accessibilityHelp()
    }

    override public func isAccessibilityEnabled() -> Bool {
        return view?.isAccessibilityEnabled() ?? false
    }

    override public func isAccessibilitySelected() -> Bool {
        return view?.isAccessibilitySelected() ?? false
    }

    override public func accessibilityFrame() -> NSRect {
        return view?.accessibilityFrame() ?? .zero
    }

    override public func accessibilityParent() -> Any? {
        return view?.superview
    }

    override public func accessibilityWindow() -> Any? {
        return view?.window
    }

    override public func accessibilityTopLevelUIElement() -> Any? {
        return view?.window
    }

    override public func accessibilityChildren() -> [Any]? {
        return view?.accessibilityChildren()
    }

    override public func accessibilityIndex() -> Int {
        guard let view, let table = view.superview as? NSTableView else {
            return 0
        }
        return max(0, table.row(for: view))
    }

    override public func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        return view?.accessibilityCustomActions()
    }

    override public func isAccessibilityFocused() -> Bool {
        return view?.isAccessibilityFocused() ?? false
    }

    override public func setAccessibilityFocused(_ accessibilityFocused: Bool) {
        view?.setAccessibilityFocused(accessibilityFocused)
    }

    override public func accessibilityPerformPress() -> Bool {
        return view?.accessibilityPerformPress() ?? false
    }

    override public func accessibilityPerformShowMenu() -> Bool {
        return view?.accessibilityPerformShowMenu() ?? false
    }

    override public func accessibilityPerformIncrement() -> Bool {
        return view?.accessibilityPerformIncrement() ?? false
    }

    override public func accessibilityPerformDecrement() -> Bool {
        return view?.accessibilityPerformDecrement() ?? false
    }

    override public func isAccessibilitySelectorAllowed(_ selector: Selector) -> Bool {
        if selector == #selector(accessibilityPerformIncrement) || selector == #selector(accessibilityPerformDecrement) {
            return view?.isAccessibilitySelectorAllowed(selector) ?? false
        }
        return super.isAccessibilitySelectorAllowed(selector)
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        guard let view else {
            return nil
        }
        let hit = view.accessibilityHitTest(point)
        return (hit as AnyObject?) === view ? self : hit
    }
}
