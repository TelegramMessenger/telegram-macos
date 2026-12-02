import Foundation
import SwiftSignalKit
import AppKit
import KeyboardKey

private extension Window {
    var weakView: MenuView? {
        return (self as? MenuHostWindow)?.rootView
    }
}

private final class MenuHostWindow: Window {
    weak var rootView: MenuView?
}

private final class MenuSurface: FlippableView {
    weak var host: MenuHostWindow?

    var view: MenuView {
        return self.subviews.first! as! MenuView
    }

    var screenFrame: NSRect {
        guard let host else {
            return self.frame
        }
        return host.convertToScreen(self.convert(self.bounds, to: nil))
    }

    func setScreenFrame(_ rect: NSRect) {
        guard let host else {
            return
        }
        self.frame = host.convertFromScreen(rect)
    }

    func convertFromScreen(_ point: NSPoint) -> NSPoint {
        guard let host else {
            return point
        }
        return self.convert(host.convertPoint(fromScreen: point), from: nil)
    }
}

private struct MenuBubbleSpring {
    let omega: Double
    let damping: Double

    static let open = MenuBubbleSpring(omega: 20.0, damping: 0.84)

    func remaining(at time: Double) -> CGFloat {
        if self.damping < 1 {
            let dampedOmega = self.omega * (1 - self.damping * self.damping).squareRoot()
            return CGFloat(exp(-self.damping * self.omega * time) * (cos(dampedOmega * time) + self.damping * self.omega / dampedOmega * sin(dampedOmega * time)))
        }
        return CGFloat((1 + self.omega * time) * exp(-self.omega * time))
    }

    var settlingTime: Double {
        let step = 1.0 / 120.0
        let maximum = 0.7
        var time = maximum
        while time > 0, abs(self.remaining(at: time)) <= 0.002 {
            time -= step
        }
        return min(maximum, max(0.2, time + step))
    }
}

private func menuSmoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    guard edge1 > edge0 else {
        return x < edge0 ? 0 : 1
    }
    let t = max(0, min(1, (x - edge0) / (edge1 - edge0)))
    return t * t * (3 - 2 * t)
}

final class MenuView: Control, TableViewDelegate {

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }
    
    struct Entry : Identifiable, Comparable, Equatable {
        static func < (lhs: MenuView.Entry, rhs: MenuView.Entry) -> Bool {
            return lhs.index < rhs.index
        }
        static func == (lhs: MenuView.Entry, rhs: MenuView.Entry) -> Bool {
            return lhs.stableId == rhs.stableId && lhs.index == rhs.index
        }
        let item: ContextMenuItem?
        let index: Int
        var stableId: AnyHashable {
            return item?.id ?? Int64(index)
        }
        
        func makeItem(presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) -> TableRowItem {
            if let item = item {
                return item.rowItem(presentation: presentation, interaction: interaction)
            } else {
                return AppMenuBasicItem(.zero, presentation: presentation, menuItem: nil, interaction: interaction)
            }
        }
    }
    
    weak var controller: AppMenuController?
    private(set) weak var contextMenuRef: ContextMenu?
    private var heightLimit: CGFloat = .greatestFiniteMagnitude

    var searchItem: ContextSearchMenuItem? {
        return contextMenuRef?.contextItems.first(where: { $0 is ContextSearchMenuItem }) as? ContextSearchMenuItem
    }
    
    
    let tableView: TableView = TableView(frame: .zero)
    private var contextItems: [Entry] = []
    private let backgroundView: View
    private let visualView: NSVisualEffectView
    private let glassView: NSView?
    static let cornerRadius: CGFloat = 12
    private let shadowLayer = MenuShadowLayer(radius: 8, opacity: 0.2)
    private let rimLayer = CALayer()
    private let hairlineLayer = CALayer()
    required init(frame frameRect: NSRect) {
        self.backgroundView = View(frame: frameRect.size.bounds)
        self.visualView = NSVisualEffectView(frame: frameRect.size.bounds)
        if #available(macOS 26.0, *), System.liquidGlass, System.liquidGlassAvailable {
            self.glassView = AppMenu.makeGlassBackdrop(cornerRadius: MenuView.cornerRadius)
        } else {
            self.glassView = nil
        }
        super.init(frame: frameRect)
        self.backgroundView.layer?.isOpaque = false
        if let glassView {
            addSubview(glassView)
        } else if System.blurEnabled {
            addSubview(visualView)
        }
        
        tableView.verticalScroller = nil
        
        if #available(macOS 26.0, *), let glass = glassView as? NSGlassEffectView {
            let contentHost = View(frame: frameRect.size.bounds)
            contentHost.addSubview(backgroundView)
            contentHost.addSubview(tableView)
            glass.contentView = contentHost
        } else {
            addSubview(backgroundView)
            addSubview(tableView)
        }
        self.visualView.wantsLayer = true
        self.visualView.state = .active
        self.visualView.blendingMode = .behindWindow
        self.visualView.material = .menu
        self.tableView.delegate = self
        self.tableView.accessibilityListRole = .menu
        self.tableView.accessibilityCancel = { [weak self] in
            guard let controller = self?.controller else {
                return false
            }
            controller.closeAll()
            return true
        }
        self.visualView.autoresizingMask = []
        self.autoresizesSubviews = false
        
        self.layer?.insertSublayer(shadowLayer, at: 0)
        rimLayer.borderWidth = 1
        hairlineLayer.borderWidth = 0.5
        for layer in [rimLayer, hairlineLayer] {
            layer.cornerRadius = MenuView.cornerRadius
            if #available(macOS 10.15, *) {
                layer.cornerCurve = .continuous
            }
            self.layer?.addSublayer(layer)
        }
        
        self.layer?.isOpaque = false
        self.layer?.shouldRasterize = glassView == nil && !System.blurEnabled
        if glassView == nil {
            self.layer?.rasterizationScale = System.backingScale
        }
        
        let layers = [self.layer, self.visualView.layer, self.backgroundView.layer, self.tableView.layer]
        for layer in layers {
            layer?.cornerRadius = MenuView.cornerRadius
            if #available(macOS 10.15, *) {
                layer?.cornerCurve = .continuous
            }
        }
        self.layer?.masksToBounds = false
        if #available(macOS 14.0, *) {
            self.clipsToBounds = false
        }
        self.visualView.layer?.masksToBounds = true
        self.backgroundColor = NSColor.black.withAlphaComponent(0.001)
    }
    
    override var canBecomeKeyView: Bool {
        return true
    }
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func layout() {
        super.layout()
        visualView.frame = bounds
        glassView?.frame = bounds
        backgroundView.frame = bounds
        tableView.frame = bounds
        let outline = CGPath(roundedRect: bounds, cornerWidth: MenuView.cornerRadius, cornerHeight: MenuView.cornerRadius, transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shadowLayer.update(shape: outline, in: bounds)
        rimLayer.frame = bounds
        hairlineLayer.frame = bounds.insetBy(dx: -0.5, dy: -0.5)
        hairlineLayer.cornerRadius = MenuView.cornerRadius + 0.5
        rimLayer.zPosition = 1
        hairlineLayer.zPosition = 1
        CATransaction.commit()
    }
    
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
    }

    func animateBubbleAppearance(anchor: NSPoint, fromScale: CGFloat = 0.42) {
        guard let selfLayer = self.layer else {
            return
        }
        let spring = MenuBubbleSpring.open
        let duration = spring.settlingTime
        let count = max(2, Int(ceil(duration * 120)) + 1)

        let restingRadius = selfLayer.cornerRadius
        let pillRadius = max(restingRadius, floor(min(frame.width, frame.height) / 2))
        let morphsCorner = pillRadius > restingRadius && glassView == nil

        var innerLayers: [CALayer] = []
        if #available(macOS 11.0, *) {
            if let layer = visualView.layer {
                innerLayers.append(layer)
            }
        }
        if let layer = backgroundView.layer {
            innerLayers.append(layer)
        }
        if let layer = tableView.layer {
            innerLayers.append(layer)
        }
        innerLayers.append(rimLayer)
        innerLayers.append(hairlineLayer)
        if morphsCorner {
            for layer in innerLayers where !layer.masksToBounds {
                layer.masksToBounds = true
                DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak layer] in
                    layer?.masksToBounds = false
                }
            }
        }

        var keyTimes: [NSNumber] = []
        var transforms: [Any] = []
        var opacities: [Any] = []
        var radii: [Any] = []
        for index in 0 ..< count {
            let fraction = Double(index) / Double(count - 1)
            let openness: CGFloat = index == count - 1 ? 1 : 1 - spring.remaining(at: fraction * duration)
            let scale = fromScale + (1 - fromScale) * openness
            var transform = CATransform3DIdentity
            transform = CATransform3DTranslate(transform, anchor.x, anchor.y, 0)
            transform = CATransform3DScale(transform, scale, scale, 1)
            transform = CATransform3DTranslate(transform, -anchor.x, -anchor.y, 0)
            keyTimes.append(NSNumber(value: fraction))
            transforms.append(NSValue(caTransform3D: transform))
            opacities.append(NSNumber(value: Double(menuSmoothstep(0, 0.35, openness))))
            radii.append(NSNumber(value: Double(pillRadius + (restingRadius - pillRadius) * openness)))
        }

        selfLayer.add(MenuView.bubbleKeyframe("transform", transforms, keyTimes, duration), forKey: "bubbleScale")
        selfLayer.add(MenuView.bubbleKeyframe("opacity", opacities, keyTimes, duration), forKey: "bubbleAlpha")
        if morphsCorner {
            for layer in innerLayers + [selfLayer] {
                layer.cornerRadius = restingRadius
                layer.add(MenuView.bubbleKeyframe("cornerRadius", radii, keyTimes, duration), forKey: "bubbleCorner")
            }
        }
    }

    private static func bubbleKeyframe(_ keyPath: String, _ values: [Any], _ keyTimes: [NSNumber], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.isRemovedOnCompletion = true
        animation.fillMode = .forwards
        return animation
    }


    func makeSize(presentation: AppMenu.Presentation, screen: NSScreen, maxHeight: CGFloat? = nil, appearMode: AppMenu.AppearMode) {
        
        var max: CGFloat = 100
        tableView.enumerateItems(with: { item in
            if let item = item as? AppMenuBasicItem {
                if max < item.effectiveSize.width {
                    max = item.effectiveSize.width
                }
            }
            return true
        })
        
        self.heightLimit = min(maxHeight ?? appearMode.max, screen.visibleFrame.height - 200)
        self.setFrameSize(max, min(tableView.listHeight, heightLimit))
        effectiveSize = max
        let appearance = NSAppearance.themed(isDark: presentation.colors.isDark)
        rimLayer.borderColor = NSColor.white.withAlphaComponent(presentation.colors.isDark ? 0.1 : 0.5).cgColor
        hairlineLayer.borderColor = NSColor.black.withAlphaComponent(presentation.colors.isDark ? 0.85 : 0.2).cgColor
        glassView?.appearance = appearance
        visualView.appearance = appearance
        backgroundView.backgroundColor = presentation.backdropColor(nativeGlass: glassView != nil, blur: System.blurEnabled)
    }
    
    func insertItems(_ items:[ContextMenuItem], presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) {
        let items:[TableRowItem] = items.compactMap { item in
            return item.rowItem(presentation: presentation, interaction: interaction)
        }
        for item in items {
            _ = item.makeSize(effectiveSize ?? 300, oldWidth: 0)
            _ = tableView.addItem(item: item)
        }
    }
    private var observation:NSKeyValueObservation?
    
    private func purify(_ items:[ContextMenuItem]) -> [ContextMenuItem] {
        var copy = items
        for (i, item) in items.enumerated() {
            let isSeparator = item is ContextSeparatorItem
            if isSeparator, i == 0 {
                copy.removeFirst()
            } else if isSeparator, i == items.count - 1 {
                copy.removeLast()
            }
            if i > 0 && i != items.count - 1 {
                let prev = items[i - 1] is ContextSeparatorItem
                if prev && isSeparator {
                    copy.remove(at: i)
                }
            }
        }
        return copy
    }
    
    func merge(menu: ContextMenu, presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) {
        self.contextMenuRef = menu
        self.observation = menu.observe(\._items, options: [.new], changeHandler: { [weak self] menu, value in
            let new = value.newValue?.compactMap { $0 as? ContextMenuItem } ?? []
            self?.apply(current: new, presentation: presentation, interaction: interaction)
            if let self, self.searchItem != nil {
                self.fitHeightKeepingTop()
            }
        })
        self.apply(current: menu.contextItems, presentation: presentation, interaction: interaction)
    }
    
    private var effectiveSize: CGFloat? = nil
    
    private func apply(current: [ContextMenuItem], presentation: AppMenu.Presentation, interaction: AppMenuBasicItem.Interaction) {
        let items = purify(current)
        
        var entries:[Entry] = []
       
        var index: Int = 0
        entries.append(Entry(item: nil, index: -1))
        
        for item in items {
            entries.append(Entry(item: item, index: index))
            index += 1
        }
        entries.append(Entry(item: nil, index: .max))

        let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: self.contextItems, rightList: entries)

        tableView.beginTableUpdates()
        
        for deleteIndex in deleteIndices.reversed() {
            self.tableView.remove(at: deleteIndex)
        }
        for indicesAndItem in indicesAndItems {
            let item = indicesAndItem.1.makeItem(presentation: presentation, interaction: interaction)
            _ = item.makeSize(effectiveSize ?? 300, oldWidth: 0)
            _ = self.tableView.insert(item: item, at: indicesAndItem.0)
        }
        for updateIndex in updateIndices {
            let item = updateIndex.1.makeItem(presentation: presentation, interaction: interaction)
            _ = item.makeSize(effectiveSize ?? 300, oldWidth: 0)
            self.tableView.replace(item: item, at: updateIndex.0, animated: false)
        }
        self.contextItems = entries
        tableView.endTableUpdates()

    }
    
    private func fitHeightKeepingTop() {
        guard let surface = self.surface, !surface.isHidden else {
            return
        }
        let height = min(tableView.listHeight, heightLimit)
        if height == frame.height {
            return
        }
        var rect = surface.screenFrame
        let top = rect.maxY
        self.setFrameSize(frame.width, height)
        rect.size.height = height + 40
        rect.origin.y = top - rect.height
        surface.setScreenFrame(rect)
        self.center()
    }
    
    deinit {
        self.observation?.invalidate()
    }
    
    func item(for id: AnyHashable) -> TableRowItem? {
        return self.tableView.item(stableId: id)
    }
    
    func selectionDidChange(row:Int, item:TableRowItem, byClick:Bool, isNew:Bool) -> Void {
        
    }
    func selectionWillChange(row:Int, item:TableRowItem, byClick:Bool) -> Bool {
        if let item = item as? AppMenuBasicItem {
            return item.menuItem != nil && !(item.menuItem is ContextSearchMenuItem)
        }
        return false
    }
    func isSelectable(row:Int, item:TableRowItem) -> Bool {
        if let item = item as? AppMenuBasicItem {
            return item.menuItem != nil && !(item.menuItem is ContextSearchMenuItem)
        }
        return false
    }
    
    func findGroupStableId(for stableId: AnyHashable) -> AnyHashable? {
        return nil
    }
    
    func longSelect(row:Int, item:TableRowItem) -> Void {
        
    }
    
    func announceForAccessibility() {
        guard TGUIKitAccessibility.isEnabled, NSWorkspace.shared.isVoiceOverEnabled else {
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let first = self.tableView.tableView.accessibilityChildren()?.first else {
                return
            }
            NSAccessibility.post(element: self.tableView.tableView, notification: .layoutChanged, userInfo: [.uiElements: [first]])
        }
    }

    func updateScroll() {
        if let item = tableView.selectedItem() {
            self.tableView.scroll(to: .top(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: false), inset: -2))
        }
    }
    
    var submenuId: Int64?
    fileprivate weak var surface: MenuSurface?
    fileprivate weak var parentView: MenuSurface?
    fileprivate weak var childView: MenuSurface?
    var dismissed: Bool = false
}

final class AppMenuController : NSObject  {
    let menu:ContextMenu
    var parent: Window?
    let presentation: AppMenu.Presentation
    private let betterInside: Bool
    private let appearMode: AppMenu.AppearMode
    
    private var keyDisposable: Disposable?
    private var windowMoveObserver: NSObjectProtocol?
    private let search = MetaDisposable()
    var onClose:()->Void = {}
    var onShow:()->Void = {}
    
    struct Key : Hashable {
        let submenuId: Int64?
        let timestamp: TimeInterval
    }
    
    private var query: String = ""
    
    private weak var weakHolder: AppMenu?
    private var strongHolder: AppMenu?
    
    private let overlay = OverlayControl()

    private var windows:[Key : MenuSurface] = [:]
    private var host: MenuHostWindow?
    private var barContainer: FlippableView?
    private weak var barView: NSView?
    private var passThroughTimer: Foundation.Timer?
    private weak var previousMainWindow: NSWindow?
    
    private var previousCopyHandler: (()->Void)? = nil

    private weak var parentView: NSView?
    private let delayDisposable = MetaDisposable()
    
    private var tick: SwiftSignalKit.Timer?
    
    
    init(_ menu: ContextMenu, presentation: AppMenu.Presentation, holder: AppMenu, betterInside: Bool, appearMode: AppMenu.AppearMode, parentView: NSView?) {
        self.menu = menu
        self.weakHolder = holder
        self.presentation = presentation
        self.betterInside = betterInside// || appearMode == .hover
        self.appearMode = appearMode
        self.parentView = parentView
        self.strongHolder = holder
    }
    
    func initialize() {
        var isInteracted: Bool = false
        switch self.appearMode {
        case .click:
            self.parent?.set(mouseHandler: { event in
                isInteracted = true
                return .rejected
            }, with: self, for: .leftMouseDown, priority: .modal)
            
            self.parent?.set(mouseHandler: { [weak self] event in
                _ = self?.consumeKeepOpen()
                if isInteracted {
                    self?.closeAll()
                }
                let was = isInteracted
                isInteracted = true
                return !was ? .rejected : .invoked
            }, with: self, for: .leftMouseUp, priority: .modal)

            self.parent?.set(mouseHandler: { event in
                isInteracted = true
                return .rejected
            }, with: self, for: .rightMouseDown, priority: .modal)

            self.parent?.set(mouseHandler: { [weak self] event in
                if isInteracted {
                    self?.closeAll()
                }
                let was = isInteracted
                isInteracted = true
                return !was ? .rejected : .invoked
            }, with: self, for: .rightMouseUp, priority: .modal)
            

        case .hover:
            break
        }
       
        self.parent?.set(mouseHandler: { [weak self] event in
            self?.checkEvent(event)
            return .invoked
        }, with: self, for: .mouseMoved, priority: .supreme)
        
        self.parent?.set(mouseHandler: { [weak self] event in
            self?.checkEvent(event)
            return .invoked
        }, with: self, for: .mouseExited, priority: .supreme)

        self.parent?.set(mouseHandler: { [weak self] event in
            self?.checkEvent(event)
            return .invoked
        }, with: self, for: .mouseEntered, priority: .supreme)



        self.parent?.set(handler: { [weak self] event in
            self?.addStackEvent(event)
            return .invoked
        }, with: self, for: .All, priority: .modal)
        

        self.parent?.set(handler: { [weak self] _ in
            self?.closeAll()
            return .invoked
        }, with: self, for: .Escape, priority: .supreme)
        

        self.tick = .init(timeout: 0.05, repeat: true, completion: { [weak self] in
            if self?.parentView?.window == nil {
                self?.close()
            }
        }, queue: .mainQueue())
        
        self.tick?.start()
    }
    
    private func checkEvent(_ event: NSEvent) {
        
        switch appearMode {
        case .hover:
            if let window = event.window {
                if let parentView = parentView, let superview = parentView.superview {
                    let s_v_rect = window.convertToScreen(superview.convert(parentView.frame, to: nil))
                    let s_m_point = window.convertToScreen(CGRect(origin: event.locationInWindow, size: .zero)).origin
                    let mouseInMenu = self.activeMenu?.mouseInside() == true
                    if NSPointInRect(s_m_point, s_v_rect) || mouseInMenu {
                        delayDisposable.set(nil)
                    } else {
                        delayDisposable.set(delaySignal(0.1).start(completed: { [weak self] in
                            self?.closeAll()
                        }))
                    }
                }
            }
            
        case .click:
            break
        }
        
    }
    
    private func invokeKeyEquivalent(_ keyEquivalent: ContextMenuItem.KeyEquiavalent) {
        guard let activeMenu = self.activeMenu else {
            return
        }
        var found: AppMenuBasicItem?
        activeMenu.tableView.enumerateItems(with: { item in
            if let item = item as? AppMenuBasicItem, let contextItem = item.menuItem {
                if contextItem.keyEquivalentValue == keyEquivalent {
                    found = item
                }
            }
            return true
        })
        if let found = found, let item = found.menuItem {
            _ = activeMenu.tableView.select(item: found)
            delay(0.02, closure: {
                found.interaction?.action(item)
            })
        }
    }
    
    private var activeMenu: MenuView? {
        return self.windows.sorted(by: { $0.key.timestamp > $1.key.timestamp }).first?.value.view
    }
    
    private func handleSearchInput(_ event: NSEvent) -> Bool {
        guard let searchItem = self.activeMenu?.searchItem, !event.modifierFlags.contains(.command) else {
            return false
        }
        if event.keyCode == KeyboardKey.Delete.rawValue {
            searchItem.update(query: String(searchItem.query.dropLast()))
            return true
        }
        guard let chars = event.characters, !chars.isEmpty, !chars.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) || (0xF700...0xF8FF).contains($0.value) }) else {
            return false
        }
        if chars.trimmingCharacters(in: .whitespaces).isEmpty && searchItem.query.isEmpty {
            return true
        }
        searchItem.update(query: searchItem.query + chars)
        return true
    }
    
    private func addStackEvent(_ event: NSEvent) {
        if handleSearchInput(event) {
            return
        }
        let chars = event.characters
        if let chars = chars?.trimmingCharacters(in: CharacterSet.alphanumerics.inverted), !chars.isEmpty {
            
            if event.modifierFlags.contains(.command) {
                if event.keyCode == KeyboardKey.S.rawValue {
                    invokeKeyEquivalent(.cmds)
                    return
                }
                if event.keyCode == KeyboardKey.C.rawValue {
                    invokeKeyEquivalent(.cmdc)
                    return
                }
                if event.keyCode == KeyboardKey.R.rawValue {
                    invokeKeyEquivalent(.cmdr)
                    return
                }
                if event.keyCode == KeyboardKey.E.rawValue {
                    invokeKeyEquivalent(.cmde)
                    return
                }
            }
            self.query += chars
            let signal = delaySignal(0.3)
            search.set(signal.start(completed: { [weak self] in
                self?.query = ""
            }))
            
            searchItem(self.query)
        } else {
            if event.keyCode == KeyboardKey.Return.rawValue || event.keyCode == KeyboardKey.KeypadEnter.rawValue {
                if let item = self.activeMenu?.tableView.selectedItem() as? AppMenuRowItem {
                    if let _ = item.item.submenu {
                        item.interaction?.presentSubmenu(item.item)
                        if let view = findSubmenu(item.item.id)?.view {
                            view.tableView.selectNext()
                            view.updateScroll()
                        }
                    } else {
                        item.interaction?.action(item.item)
                    }
                }
            } else if event.keyCode == KeyboardKey.UpArrow.rawValue {
                if let activeMenu = self.activeMenu {
                    activeMenu.tableView.selectPrev()
                    activeMenu.updateScroll()
                }
            } else if event.keyCode == KeyboardKey.DownArrow.rawValue {
                if let activeMenu = self.activeMenu {
                    activeMenu.tableView.selectNext()
                    activeMenu.updateScroll()
                }
            }
        }
    }
    
    private func searchItem(_ query: String) {
        guard let current = self.activeMenu else {
            return
        }
        var found: AppMenuBasicItem?
        current.tableView.enumerateItems(with: { item in
            if let item = item as? AppMenuBasicItem {
                
                let searchText = item.searchable.lowercased().unicodeScalars
                    .filter { value in
                        if #available(macOS 10.12.2, *) {
                            if !value.properties.isEmojiPresentation {
                                return true
                            } else {
                                return false
                            }
                        } else {
                            return true
                        }
                    }
                    .reduce("") { $0 + String($1) }
                    .trimmed
                                
                if searchText.hasPrefix(query.lowercased()) {
                    found = item
                    return false
                }
            }
            return true
        })
        if let found = found {
            _ = current.tableView.select(item: found)
            current.updateScroll()
        }
        self.foundItem = found
    }
    
    private var foundItem: TableRowItem? = nil
    
    private static weak var keepOpenOwner: AppMenuController?

    static func keepVisibleMenuOpenOnNextMouseUp() {
        for window in NSApp.windows {
            if let host = window as? MenuHostWindow, host.isVisible, let controller = host.rootView?.controller, !controller.isClosed {
                keepOpenOwner = controller
                return
            }
        }
        keepOpenOwner = nil
    }

    private func consumeKeepOpen() -> Bool {
        guard AppMenuController.keepOpenOwner === self else {
            return false
        }
        AppMenuController.keepOpenOwner = nil
        return true
    }

    private var isClosed = false
    func close() {
        _ = consumeKeepOpen()
        
        self.tick?.invalidate()
        
        let duration: Double = 0.2
        if !isClosed {
            self.passThroughTimer?.invalidate()
            self.passThroughTimer = nil
            if let host = self.host {
                host.ignoresMouseEvents = true
                let barContainer = self.barContainer
                let barView = self.barView
                let previousMainWindow = self.previousMainWindow
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = duration
                    host.animator().alphaValue = 0
                }, completionHandler: {
                    let wasMain = host.isMainWindow
                    host.orderOut(nil)
                    host.rootView = nil
                    if let barView, barView.superview === barContainer {
                        barView.removeFromSuperview()
                    }
                    host.removeAllHandlers(for: self)
                    if self.host === host {
                        self.host = nil
                        self.barContainer = nil
                    }
                    if wasMain {
                        restoreMainWindow(after: host, preferred: previousMainWindow)
                    }
                })
            }

            self.onClose()

            self.windows.removeAll()
            self.parent?.removeAllHandlers(for: self)
            self.strongHolder = nil
            self.overlay.removeFromSuperview()
            self.parent?.copyhandler = self.previousCopyHandler

            if let window = self.menu.sideWindow, let view = window.contentView {
                view.layer?.animateAlpha(from: 1, to: 0, duration: duration, removeOnCompletion: false, completion: { [weak view, weak window] completed in
                    if completed {
                        view?.removeFromSuperview()
                    }
                    window?.orderOut(nil)
                })
            }
            
        }
        self.menu.isShown = false
        self.isClosed = true
    }
    

    
    private func makeHost(screen: NSScreen) -> MenuHostWindow {
        if let host = self.host {
            return host
        }
        let host = MenuHostWindow(contentRect: screen.frame, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
        host._canBecomeMain = true
        host._canBecomeKey = false
        host.level = .screenSaver
        host.backgroundColor = .clear
        host.isOpaque = false
        host.hasShadow = false
        host.ignoresMouseEvents = true
        host.setFrame(screen.frame, display: false)

        let contentView = FlippableView(frame: screen.frame.size.bounds)
        contentView.backgroundColor = .clear
        contentView.flip = false
        contentView.layer?.isOpaque = false
        host.contentView = contentView

        host.set(mouseHandler: { [weak self] _ in
            if self?.isMouseInsideMenus() == false {
                self?.closeAll()
            }
            return .rejected
        }, with: self, for: .leftMouseDown)

        host.set(mouseHandler: { [weak self] _ in
            if let windows = self?.windows {
                if let _ = self?.foundItem, let menu = self?.activeMenu {
                    if menu.mouseInside() {
                        menu.tableView.cancelSelection()
                        self?.foundItem = nil
                    }
                }
                for (_, surface) in windows {
                    surface.view.tableView.enumerateViews(with: { view in
                        view.updateMouse(animated: true)
                        return true
                    })
                }
            }
            return .rejected
        }, with: self, for: .mouseMoved)

        self.host = host
        return host
    }

    private func interactiveScreenRects() -> [NSRect] {
        guard let host = self.host else {
            return []
        }
        var rects: [NSRect] = []
        for (_, surface) in self.windows where !surface.isHidden && !surface.view.dismissed {
            rects.append(host.convertToScreen(surface.view.convert(surface.view.bounds, to: nil)))
        }
        if let barView = self.barView, barView.window === host {
            rects.append(host.convertToScreen(barView.convert(barView.bounds, to: nil)))
        }
        return rects
    }

    private func isMouseInsideMenus() -> Bool {
        let location = NSEvent.mouseLocation
        return interactiveScreenRects().contains(where: { $0.contains(location) })
    }

    private func updatePassThrough() {
        guard let host = self.host, !self.isClosed else {
            return
        }
        let ignores = !isMouseInsideMenus()
        if host.ignoresMouseEvents != ignores {
            host.ignoresMouseEvents = ignores
        }
    }

    private func showHost() {
        guard let host = self.host, !host.isVisible else {
            return
        }
        host.alphaValue = 1
        self.previousMainWindow = NSApp.mainWindow
        host.orderFront(nil)
        host.makeMain()
        updatePassThrough()
        let timer = Foundation.Timer(timeInterval: 1.0 / 120.0, repeats: true, block: { [weak self] _ in
            self?.updatePassThrough()
        })
        RunLoop.main.add(timer, forMode: .common)
        self.passThroughTimer = timer
    }

    private func getView(for menu: ContextMenu, screen: NSScreen, parentView: MenuSurface?, submenuId: Int64?) -> MenuSurface {
        let host = makeHost(screen: screen)
        let panel = MenuSurface(frame: .zero)
        panel.host = host
        panel.backgroundColor = .clear
        panel.flip = false
        panel.layer?.isOpaque = false
        panel.isHidden = true


        let view = MenuView(frame: .zero)
        view.submenuId = submenuId
        view.parentView = parentView
        view.surface = panel
        
                
        let presentation = self.presentation
        
        let interaction = AppMenuBasicItem.Interaction(action: { [weak self] item in
            if let handler = item.handler {
                handler()
                self?.closeAll()
            }
        }, presentSubmenu: { [weak self, weak panel, weak menu] item in
            if let submenu = item.submenu as? ContextMenu, let parentView = panel, self?.findSubmenu(item.id) == nil {
                self?.presentSubmenu(submenu, parentView: parentView, for: item.id)
            }
            if let menu = menu {
                for value in menu.contextItems {
                    if value.id != item.id {
                        self?.cancelSubmenu(value.id, true)

                    }
                }
            }
        }, cancelSubmenu: { [weak self] item in
            self?.cancelSubmenu(item.id)
        }, hover: { item in
            item.hover?()
        }, close: { [weak self] in
            self?.closeAll()
        })
        
        
        view.merge(menu: menu, presentation: presentation, interaction: interaction)
        
        view.controller = self
        
        view.makeSize(presentation: presentation, screen: screen, maxHeight: self.menu.maxHeight, appearMode: appearMode)
        
        view.tableView.needUpdateVisibleAfterScroll = true
        view.tableView.getBackgroundColor = {
            .clear
        }
        
        view.tableView.verticalScrollElasticity = .none

        
        panel.frame = NSRect(origin: .zero, size: view.frame.insetBy(dx: -20, dy: -20).size)
        panel.addSubview(view)
        host.contentView?.addSubview(panel)

        view.center()
        
        self.windows[.init(submenuId: submenuId, timestamp: Date().timeIntervalSince1970)] = panel
        
        view.tableView.setScrollHandler { [weak menu] position in
            switch position.direction {
            case .bottom:
                menu?.loadMore?()
            default:
                break
            }
        }
        
        return panel
        
    }
    
    private func findSubmenu(_ id: Int64) -> MenuSurface? {
        return self.windows.first(where: {
            $0.value.view.submenuId == id
        })?.value
    }
    
    private func cancelSubmenuNow(_ submenu: MenuSurface) {
        self.windows = self.windows.filter({
            $0.key.submenuId != submenu.view.submenuId
        })
        if let tableView = submenu.view.parentView?.view.tableView, let submenuId = submenu.view.submenuId, tableView.selectedItem()?.stableId == AnyHashable(submenuId) {
            tableView.cancelSelection()
        }
        
        submenu.view.parentView?.view.childView = nil
        submenu.view.parentView = nil
        
        submenu.view.dismissed = true
        
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            submenu.animator().alphaValue = 0
        }, completionHandler: { [weak submenu] in
            submenu?.removeFromSuperview()
        })
        
        if let childView = submenu.view.childView {
            cancelSubmenuNow(childView)
        }
    }
    
    private func cancelSubmenu(_ itemId: Int64, _ force: Bool = false) {
        delay(0.1, closure: { [weak self] in
            guard let `self` = self else {
                return
            }
            let submenu = self.findSubmenu(itemId)
            let tableItem = submenu?.view.parentView?.view.tableView.item(stableId: AnyHashable(itemId))
            let insideItem = tableItem?.view?.mouseInside() ?? false
            
            if let submenu = submenu, (!submenu.view.mouseInside() && !insideItem) {
                if let child = submenu.view.childView {
                    self.cancelSubmenuNow(child)
                } else {
                    self.cancelSubmenuNow(submenu)
                }
            }
        })
        
    }
    
    private func presentSubmenu(_ menu: ContextMenu, parentView: MenuSurface, for id: Int64) {
        guard self.findSubmenu(id) == nil, let screen = self.parent?.screen else {
            return
        }
        
        if let active = self.activeMenu, active.submenuId != nil {
            if active.parentView == parentView, let window = active.surface {
                self.cancelSubmenuNow(window)
                parentView.view.childView = nil
            }
        }
        if parentView.view.childView != nil {
            return
        }
        if parentView.view.dismissed {
            return
        }
        menu.loadAsyncItems()
        if menu.isLoadingAsyncItems {
            menu.asyncItemsLoaded = { [weak self, weak parentView, weak menu] in
                guard let self, let parentView, let menu, !self.isClosed, !menu.contextItems.isEmpty else {
                    return
                }
                guard let parentItem = parentView.view.item(for: id) else {
                    return
                }
                let isHovered = parentItem.view?.mouseInside() == true
                guard isHovered || parentItem.isSelected else {
                    return
                }
                self.presentSubmenu(menu, parentView: parentView, for: id)
                if !isHovered, let view = self.findSubmenu(id)?.view {
                    view.tableView.selectNext()
                    view.updateScroll()
                }
            }
            return
        }
        
        guard let parentItem = parentView.view.item(for: id), let parentItemView = parentItem.view, let host = self.host else {
            return
        }
        let view = self.getView(for: menu, screen: screen, parentView: parentView, submenuId: id)
        _ = parentView.view.tableView.select(item: parentItem)
        
        parentView.view.childView = view

        
        var point = parentItemView.convert(NSMakePoint(parentItemView.frame.width - 5, -parentItemView.frame.height), to: nil)
        point = host.convertToScreen(CGRect(origin: point, size: .zero)).origin
        
        point.y -= view.frame.height
        point.x -= 20
        
        let rect = self.adjust(CGRect(origin: point, size: view.frame.size), parent: parentView)
        
        view.setScreenFrame(rect)
        view.isHidden = false
        view.view.announceForAccessibility()

        let itemRect = host.convertToScreen(parentItemView.convert(parentItemView.bounds, to: nil))
        let itemCenter = view.convertFromScreen(NSMakePoint(itemRect.midX, itemRect.midY))
        let menuFrame = view.view.frame
        let anchorX: CGFloat = rect.midX >= itemRect.midX ? 0 : menuFrame.width
        let anchorY = min(max(itemCenter.y - menuFrame.minY, 0), menuFrame.height)
        view.view.animateBubbleAppearance(anchor: NSMakePoint(anchorX, anchorY), fromScale: 0.55)
    }
    
    
    func activate(event: NSEvent, view: NSView, animated: Bool) {
        guard let window = event.window as? Window, let screen = window.screen else {
            return
        }
        
        let view = getView(for: self.menu, screen: screen, parentView: nil, submenuId: nil)
        
        var rect: NSRect
        switch self.appearMode {
        case .hover:
            if let parentView = parentView, let superview = parentView.superview {
                let v_rect = window.convertToScreen(superview.convert(parentView.frame, to: nil))
                rect = CGRect(origin: NSMakePoint(v_rect.minX, v_rect.minY - 5), size: view.frame.size)
            } else {
                rect = window.convertToScreen(CGRect(origin: event.locationInWindow, size: view.frame.size))
            }
        case .click:
            rect = window.convertToScreen(CGRect(origin: event.locationInWindow, size: view.frame.size))
        }
        
        rect.origin = rect.origin.offsetBy(dx: -18, dy: -rect.height + 20)
        
        if menu.bottomAnchor {
            rect.origin.y += (rect.height - 40)
        }
        
        rect = adjust(rect)
        
        view.setScreenFrame(rect)
        view.isHidden = false
        self.host?.rootView = view.view
        showHost()
        view.view.announceForAccessibility()
                
        var anchor = view.view.convert(view.convertFromScreen(NSEvent.mouseLocation), to: view)
        anchor.y = rect.height - anchor.y
        
        anchor.x -= 20
        anchor.y -= 20
        
        
        switch appearMode {
        case .click:
            view.view.animateBubbleAppearance(anchor: anchor)
            overlay.frame = window.bounds
            window.contentView?.addSubview(overlay)
        default:
            view.view.layer?.animateAlpha(from: 0.1, to: 1, duration: 0.2)
        }

        window.copyhandler = { [weak self] in
            self?.invokeKeyEquivalent(.cmdc)
        }
        self.menu.isShown = true
        
        let rootSurface = view
        if let window = menu.topWindow, let host = self.host, let view = window.contentView?.subviews.first {
            
            let width = window.frame.width
            let accessory = view as? AppMenuCursorAppearance
            let cursorAppearance = accessory.flatMap { $0.canAppearFromCursor ? $0 : nil }
            let extra: CGFloat = cursorAppearance != nil ? AppMenuCursorAppearanceExtraHeight : 0
            let viewSize = view.frame.size
            let rect = NSMakeRect(rect.maxX - width + 40, rect.maxY - 25 - extra, width, window.frame.height + extra)
            
            let container = FlippableView(frame: host.convertFromScreen(rect))
            container.backgroundColor = .clear
            container.flip = false
            container.layer?.isOpaque = false
            view.removeFromSuperview()
            container.addSubview(view)
            host.contentView?.addSubview(container, positioned: .below, relativeTo: rootSurface)
            self.barContainer = container
            self.barView = view
            
            view.frame = NSMakeRect(rect.focus(viewSize).minX, extra, viewSize.width, viewSize.height)
            
            accessory?.setMenuBackdropHeight(rootSurface.view.bounds.height)
            if let cursorAppearance {
                let cursor = view.convert(host.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
                cursorAppearance.appearFromCursor(cursor)
            } else {
                container.layer?.animateAlpha(from: 0.1, to: 1, duration: 0.2)
                container.layer?.animateScaleSpringFrom(anchor: NSMakePoint(anchor.x, rect.height / 2), from: 0.2, to: 1, duration: 0.28, bounce: true)
            }
            
            host.set(mouseHandler: { [weak self, weak container] event in
                let keepsOpen = self?.consumeKeepOpen() == true
                guard let container, NSPointInRect(event.locationInWindow, container.frame) else {
                    return .rejected
                }
                if keepsOpen {
                    return .rejected
                }
                if self?.menu.closeOutside == true {
                    self?.closeAll()
                }
                return .rejected
            }, with: self, for: .leftMouseUp, priority: .supreme)
            
            updatePassThrough()
        }

        if let side = menu.sideWindow, let screen = window.screen {
            let size = side.frame.size
            let visible = screen.visibleFrame
            var origin = NSMakePoint(rect.maxX - AppMenuController.sideOverlap, rect.maxY - AppMenuController.sideTopInset - size.height)
            if origin.x + size.width > visible.maxX {
                origin.x = rect.minX + AppMenuController.sideOverlap - size.width
            }
            origin.y = max(visible.minY, min(origin.y, visible.maxY - size.height))
            side.setFrame(NSRect(origin: origin, size: size), display: true)
            side.makeKeyAndOrderFront(nil)
            let leading = origin.x < rect.minX
            side.contentView?.layer?.animateAlpha(from: 0.1, to: 1, duration: 0.2)
            side.contentView?.layer?.animateScaleSpringFrom(anchor: NSMakePoint(leading ? size.width : 0, size.height), from: 0.3, to: 1, duration: 0.28, bounce: true)
        }
    }

    private static let sideOverlap: CGFloat = 14
    private static let sideTopInset: CGFloat = 12

    private func adjust(_ rect: NSRect, parent: MenuSurface? = nil) -> NSRect {
        guard let owner = self.parent, let screen = owner.screen else {
            return rect
        }
        var rect = rect
        
        let visible = (parent != nil || !self.betterInside) && !owner.isFullScreen  ? screen.visibleFrame : owner.frame
        
        if rect.minY < visible.minY {
            rect.origin.y = visible.minY
        } else if rect.maxY > visible.maxY, !owner.isFullScreen {
            rect.origin.y = visible.maxY - rect.height
        }
        
        if rect.minX < visible.minX {
            if let parent = parent {
                rect.origin.x = parent.screenFrame.maxX - 40
            } else {
                rect.origin.x = visible.minX + 40
            }
        } else if rect.maxX > visible.maxX {
            if let parent = parent {
                rect.origin.x = parent.screenFrame.minX - rect.width + 40 + 5
            } else {
                rect.origin.x = rect.minX - rect.width + 40
            }
        }
        return rect
    }
    
    func present(event: NSEvent, view: NSView) {
        
        self.parent = event.window as? Window
        self.weakHolder = nil
        self.initialize()
        self.activate(event: event, view: view, animated: true)
        self.onShow()
        self.previousCopyHandler = self.parent?.masterCopyhandler
        var skippedFirst: Bool = false
        
        self.keyDisposable = self.parent?.keyWindowUpdater.start(next: { [weak self] value in
            if !value && skippedFirst {
                let isKey = NSApp.mainWindow != nil
                if !isKey {
                    self?.closeAll()
                }
            }
            skippedFirst = true
        })

        if let parent = self.parent {
            self.windowMoveObserver = NotificationCenter.default.addObserver(forName: NSWindow.willMoveNotification, object: parent, queue: .main) { [weak self] _ in
                self?.closeAll()
            }
        }
    }
    
    fileprivate func closeAll() {
        for window in NSApp.windows {
            if let window = window as? Window, let view = window.weakView {
                view.controller?.close()
            }
        }
    }
    static func closeAll() {
        for window in NSApp.windows {
            if let window = window as? Window, let view = window.weakView {
                view.controller?.close()
            }
        }
    }
    
    deinit {
        self.delayDisposable.dispose()
        self.keyDisposable?.dispose()
        if let observer = self.windowMoveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}


public func contextMenuOnScreen(filterNames: [String] = [])->Bool {
    for window in NSApp.windows {
        if let window = window as? Window, let weakView = window.weakView {
            if let name = weakView.controller?.menu.name, filterNames.contains(name) {
                return false
            }
            return true
        }
    }
    return false
}


public func contextOnScreen()->Window? {
    for window in NSApp.windows {
        if let window = window as? Window, let _ = window.weakView {
            return window
        }
    }
    return nil
}

public extension NSAppearance {
    static func themed(isDark: Bool) -> NSAppearance? {
        if #available(macOS 10.14, *) {
            return NSAppearance(named: isDark ? .darkAqua : .aqua)
        }
        return NSAppearance(named: isDark ? .vibrantDark : .aqua)
    }
}

public let AppMenuCursorAppearanceExtraHeight: CGFloat = 40

public protocol AppMenuCursorAppearance: AnyObject {
    var canAppearFromCursor: Bool { get }
    func appearFromCursor(_ point: NSPoint)
    func setMenuBackdropHeight(_ height: CGFloat)
}

public extension NSColor {
    static func menuFallbackVeil(isDark: Bool) -> NSColor {
        return isDark ? .clear : NSColor.white.withAlphaComponent(0.45)
    }
}

public final class MenuPanelWindow: Window {
}

public func restoreMainWindow(after window: NSWindow, preferred: NSWindow?) {
    guard NSApp.isActive else {
        return
    }
    if let main = NSApp.mainWindow, main !== window, main.isVisible {
        return
    }
    if let preferred, preferred !== window, preferred.isVisible, preferred.canBecomeMain {
        preferred.makeMain()
    } else if let key = NSApp.keyWindow, key !== window, key.isVisible, key.canBecomeMain {
        key.makeMain()
    }
}
