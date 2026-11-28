import Cocoa
import SwiftSignalKit

open class TableRowItem: NSObject, Comparable, Identifiable {
    
    public static func < (lhs: TableRowItem, rhs: TableRowItem) -> Bool {
        return lhs.index < rhs.index
    }
    
    open override func isEqual(_ object: Any?) -> Bool {
        if let object = object as? TableRowItem {
            return self.stableId == object.stableId
        } else {
            return false
        }
    }
    
    public weak var table:TableView? {
        didSet {
            tableViewDidUpdated()
        }
    }
    public let initialSize:NSSize
    
    open func tableViewDidUpdated() {
        
    }
    
    open var canBeAnchor: Bool {
        return true
    }

    open func resizeAnchor(previous: TableRowItem) -> TableRowResizeAnchor? {
        return nil
    }
    
    open var isUniqueView: Bool {
        return false
    }
    
    open var animatable:Bool {
        return true
    }
    
    open var ignoreAtInitialization: Bool {
        return false
    }
    
    open var instantlyResize:Bool {
        return false
    }
    open var reloadOnTableHeightChanged: Bool {
        return false
    }
    
    open private(set) var height:CGFloat = 60;
    
    open var backdorColor: NSColor {
        return presentation.colors.background
    }
    open var borderColor: NSColor {
        return presentation.colors.border
    }
    
    public var size:NSSize  {
        return NSMakeSize(width, height)
    }
    
    public var oldWidth:CGFloat = 0
    public var premeasuredWidth: CGFloat?
    
    private var _stableIdValue: AnyHashable = 0
    
    open var width:CGFloat  {
        if Thread.isMainThread, let table = table, table.frame.width > 0 {
            return table.frame.width
        } else if oldWidth == 0 {
            return initialSize.width
        }
        return oldWidth
    }
    
    open var stableId:AnyHashable {
        return _stableIdValue
    }
    
    open func copyAndUpdate(animated: Bool) {
        
    }
    
    open var index:Int {
        if let _index = _index {
            return _index
        } else {
            return -1
        }
    }
    internal var origin: NSPoint = .zero

    
    public var _index:Int? = nil
    
    public init(_ initialSize:NSSize) {
        self.initialSize = initialSize
    }
    
    public init(_ initialSize:NSSize, stableId: AnyHashable) {
        self.initialSize = initialSize
        _stableIdValue = stableId
    }
    
    
    open func prepare(_ selected:Bool) {
        
    }
    
    open var isVisible: Bool {
        if let table = table {
            let visible = table.visibleRows()
            return visible.indexIn(index)
        }
        return false
    }
    
    open var isLegacyMenu: Bool {
        return false
    }
    open var menuPresentation: AppMenu.Presentation {
        return .current(presentation.colors)
    }
    
    public var frame: NSRect {
        if let table = table {
            return table.rectOf(item: self)
        }
        return .zero
    }
    
    open var menuAdditionView: Signal<Window?, NoError> {
        return .single(nil)
    }

    open var menuSideView: Signal<Window?, NoError> {
        return .single(nil)
    }
    
    open func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        return .single([])
    }
    
    public func redraw(animated: Bool = false, options: NSTableView.AnimationOptions = .effectFade, presentAsNew: Bool = false)->Void {
        if index != -1, let table = table {
            assert(!table.isUpdating)
            table.reloadData(row: index, animated: animated, options: options, presentAsNew: presentAsNew)
        }
    }
    public func noteHeightOfRow(animated: Bool = false) {
        if self.index != -1, let table = self.table {
            table.noteHeightOfRow(self.index, animated)
        }
    }
    
    public var isSelected:Bool {
        if let table = table {
            return table.isSelected(self)
        } else {
            return false
        }
    }
    public var isHighlighted: Bool {
        if let table = table {
            return table.isHighlighted(self)
        } else {
            return false
        }
    }
    
    open var isLast: Bool {
        return table?.lastItem == self
    }
    
    open func canMultiselectTextIn(_ location: NSPoint) -> Bool {
        if let view = view {
            return view.canMultiselectTextIn(location)
        }
        return false
    }
    
    open var identifier:String {
        return NSStringFromClass(viewClass())
    }
    
    open var accessibilityLabel: String? {
        return nil
    }

    open var accessibilityValue: String? {
        return nil
    }

    open var accessibilityCustomActions: [NSAccessibilityCustomAction]? {
        return nil
    }

    open var accessibilityRole: NSAccessibility.Role? {
        return nil
    }

    open var accessibilityHelp: String? {
        return nil
    }

    open var accessibilityIsEnabled: Bool {
        return true
    }

    open var accessibilityIncludesChildren: Bool {
        return true
    }

    open var accessibilityToggleState: Bool? {
        return nil
    }

    open var accessibilityIsSelected: Bool {
        return isSelected
    }

    open var accessibilityIsSpacer: Bool {
        return false
    }

    open var accessibilityHasContent: Bool {
        return accessibilityLabel != nil
    }

    open var accessibilityIsAdjustable: Bool {
        return accessibilityRole == .slider || accessibilityRole == .incrementor
    }

    open func accessibilityPerformIncrement() -> Bool {
        return false
    }

    open func accessibilityPerformDecrement() -> Bool {
        return false
    }

    open func accessibilityPerformPress() -> Bool {
        if let table = table, table.select(item: self, notify: true, byClick: true) {
            return true
        }
        return (view as? TableRowView)?.accessibilityPressPrimaryControl() ?? false
    }

    open func viewClass() ->AnyClass {
        return TableRowView.self;
    }
    
    open var layoutSize: NSSize {
        return NSZeroSize
    }
    
    open var view: TableRowView? {
        assertOnMainThread()
        if let table = table {
            return table.viewNecessary(at: index)
        }
        return nil
    }
    
    open var viewNecessary: TableRowView? {
        assertOnMainThread()
        if let table = table {
            return table.viewNecessary(at: index, makeIfNecessary: true)
        }
        return nil
    }
    
    @discardableResult open func makeSize(_ width:CGFloat = CGFloat.greatestFiniteMagnitude, oldWidth:CGFloat = 0) -> Bool {
        self.oldWidth = width
        return true;
    }
    
    public private(set) var _isAutohidden: Bool = false
    public var isAutohidden: Bool {
        return _isAutohidden
    }
    public func hideItem(animated: Bool, reload: Bool = true, options: NSTableView.AnimationOptions = .slideUp, presentAsNew: Bool = true) {
        _isAutohidden = true
        if reload {
            redraw(animated: animated, options: options, presentAsNew: presentAsNew)
        }
    }
    public func unhideItem(animated: Bool, reload: Bool = true, options: NSTableView.AnimationOptions = .slideDown, presentAsNew: Bool = true) {
        _isAutohidden = false
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
        if reload {
            redraw(animated: animated, options: .slideDown, presentAsNew: true)
        }
    }
    
    internal var heightValue: CGFloat {
        var height = self.height
        if height.isInfinite || height.isNaN {
            height = 1
        }
        return ceil(_isAutohidden ? 1.0 : height)
    }
    
    open func inset(for text: String) -> CGFloat {
        return 0
    }

    open func inset(for text: String, range: NSRange?) -> CGFloat {
        return inset(for: text)
    }
}

extension TableRowItem {
    private var accessibilityStateReplacesValue: Bool {
        guard accessibilityToggleState != nil else {
            return false
        }
        switch accessibilityRole {
        case .checkBox?, .radioButton?:
            return true
        default:
            return false
        }
    }

    var accessibilitySpokenLabel: String? {
        guard accessibilityStateReplacesValue, let value = accessibilityValue, !value.isEmpty else {
            return accessibilityLabel.map(TGUIKitAccessibility.trimmingTrailingChevron)
        }
        guard let label = accessibilityLabel, !label.isEmpty else {
            return TGUIKitAccessibility.trimmingTrailingChevron(value)
        }
        return TGUIKitAccessibility.trimmingTrailingChevron("\(label), \(value)")
    }

    var accessibilitySpokenValue: Any? {
        if accessibilityStateReplacesValue, let toggle = accessibilityToggleState {
            return NSNumber(value: toggle ? 1 : 0)
        }
        if let value = accessibilityValue {
            return TGUIKitAccessibility.trimmingTrailingChevron(value)
        }
        if accessibilityRole == .staticText {
            return accessibilityLabel.map(TGUIKitAccessibility.trimmingTrailingChevron)
        }
        if let toggle = accessibilityToggleState {
            return NSNumber(value: toggle ? 1 : 0)
        }
        return nil
    }
}
