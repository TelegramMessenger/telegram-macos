import Cocoa
import TGUIKit
import SwiftSignalKit
import InAppSettings
import TelegramMediaUtils
import TelegramTheme

private let xAdd:CGFloat = 41
private let yAdd:CGFloat = 34


private final class LineLayer : SimpleLayer {
    
    struct Key: Hashable {
        let value: Int
        let index: Int
    }
    
    private let content = SimpleLayer()
    private var selectionLayer: SimpleLayer?
    private var badgeLayer: SimpleLayer?
    private var order: Int?

    func setSelection(order: Int?, color: NSColor, accent: NSColor, animated: Bool) {
        guard self.order != order || (order != nil && self.selectionLayer?.backgroundColor != color.withAlphaComponent(0.2).cgColor) else {
            return
        }
        let previousScale = self.content.presentation()?.transform.m11 ?? self.content.transform.m11
        let scale: CGFloat = order == nil ? 1.0 : 0.8
        self.order = order
        if let order {
            let side = emojiSelectionOrderCircleSide
            let selection: SimpleLayer
            if let current = self.selectionLayer {
                selection = current
            } else {
                selection = SimpleLayer()
                self.insertSublayer(selection, below: self.content)
                self.selectionLayer = selection
            }
            selection.frame = NSMakeRect(floorToScreenPixels((xAdd - side) / 2 + 0.5), floorToScreenPixels((yAdd - side) / 2 - 1.5), side, side)
            selection.cornerRadius = side / 2
            selection.backgroundColor = color.withAlphaComponent(0.2).cgColor
            let badge: SimpleLayer
            if let current = self.badgeLayer {
                badge = current
            } else {
                badge = SimpleLayer()
                badge.zPosition = 10
                self.addSublayer(badge)
                self.badgeLayer = badge
            }
            badge.contents = emojiSelectionOrderBadge(order, color: accent)
            badge.frame = emojiSelectionOrderBadgeFrame(selection: selection.frame)
        } else {
            self.selectionLayer?.removeFromSuperlayer()
            self.selectionLayer = nil
            self.badgeLayer?.removeFromSuperlayer()
            self.badgeLayer = nil
        }
        self.content.transform = CATransform3DMakeScale(scale, scale, 1)
        if animated, previousScale != scale {
            self.content.animateScale(from: previousScale, to: scale, duration: 0.18, timingFunction: .easeOut)
        }
    }

    init(emoji: NSAttributedString) {
        self.emoji = emoji
        super.init()
        addSublayer(content)
        let signal = generateEmoji(emoji) |> deliverOnMainQueue
        
        let value = cachedEmoji(emoji: emoji.string, scale: System.backingScale)
        
        content.frame = NSMakeSize(xAdd, yAdd).bounds.focus(NSMakeSize(30, 33))
        content.contents = value
        if value == nil {
            self.disposable = signal.start(next: { [weak self] image in
                self?.content.contents = image
            })
        }
    }
    
    deinit {
        disposable?.dispose()
    }
    
    private var disposable: Disposable?
    
    let emoji: NSAttributedString
    
    
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

public class EBlockRowView: TableRowView {
    
    public var selectedEmoji:String = ""
    
    private let content = EntertainmentGridControl()
    
    
    private var lines:[LineLayer.Key : LineLayer] = [:]
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(content)

        content.accessibilityCells = { [weak self] in
            return self?.accessibilityCells() ?? []
        }
        
        content.set(handler: { [weak self] _ in
            self?.updateDown()
        }, for: .Down)
        
        content.set(handler: { [weak self] _ in
            self?.updateDragging()
        }, for: .MouseDragging)
        
        content.set(handler: { [weak self] _ in
            self?.updateUp()
        }, for: .Up)
    }
    
    private var currentDownItem: (LineLayer, NSAttributedString, Bool)?
    private let dragTracker = EntertainmentDragTracker()
    private func updateDown() {
        if let item = itemUnderMouse {
            self.currentDownItem = (item.0, item.1, true)
            self.dragTracker.down(in: window)
        }
        if let itemUnderMouse = self.currentDownItem {
            itemUnderMouse.0.animateScale(from: 1, to: 0.85, duration: 0.2, removeOnCompletion: false)
        }
    }
    private func updateDragging() {
        if let current = self.currentDownItem, let item = item as? EBlockItem, let drag = item.dragHandler, dragTracker.dragged(in: window, begin: { point in
            guard drag(current.1.string, .moved(point)) else {
                return false
            }
            if current.2 {
                current.0.animateScale(from: 0.85, to: 1, duration: 0.2, removeOnCompletion: true)
                self.currentDownItem?.2 = false
            }
            return true
        }, move: { point in
            _ = drag(current.1.string, .moved(point))
        }) {
            return
        }
        if let current = self.currentDownItem {
            if self.itemUnderMouse?.1 != current.1, current.2  {
                current.0.animateScale(from: 0.85, to: 1, duration: 0.2, removeOnCompletion: true)
                self.currentDownItem?.2 = false
            } else if !current.2, self.itemUnderMouse?.1 == current.1 {
                current.0.animateScale(from: 1, to: 0.85, duration: 0.2, removeOnCompletion: false)
                self.currentDownItem?.2 = true
            }
        }
    }
    private func updateUp() {
        if let current = self.currentDownItem, let item = item as? EBlockItem, dragTracker.up(in: window, end: { point in
            _ = item.dragHandler?(current.1.string, .ended(point))
        }) {
            self.currentDownItem = nil
            return
        }
        if let itemUnderMouse = self.currentDownItem {
            itemUnderMouse.0.animateScale(from: 0.85, to: 1, duration: 0.2, removeOnCompletion: true)
            if itemUnderMouse.1 == self.itemUnderMouse?.1 {
                self.click()
            }
        }
        self.currentDownItem = nil
    }
    
    func emoji(at point: NSPoint) -> NSAttributedString? {
        let point = content.convert(point, from: self)
        guard content.bounds.contains(point), let item = item as? EBlockItem, let index = EBlockRowView.geometry(item).index(at: point) else {
            return nil
        }
        return item.symbols[index]
    }

    static func geometry(_ item: EBlockItem) -> EmojiBlockGeometry {
        return EmojiBlockGeometry(perLine: item.lineAttr.first?.count ?? 1, count: item.symbols.count)
    }
    
    private var itemUnderMouse: (LineLayer, NSAttributedString)? {
        guard let window = self.window else {
            return nil
        }
        let point = self.content.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        

        let firstLayer = self.lines.first(where: { layer in
            return NSPointInRect(point, layer.1.frame)
        })?.value
        
        if let firstLayer = firstLayer {
            return (firstLayer, firstLayer.emoji)
        }
        
        return nil
    }
    
    private func accessibilityCells() -> [EntertainmentAccessibilityCell] {
        guard let item = item as? EBlockItem else {
            return []
        }
        var cells: [EntertainmentAccessibilityCell] = []
        var point: NSPoint = NSMakePoint(10, 0)
        var index: Int = 0
        for line in item.lineAttr {
            for symbol in line {
                let emoji = symbol.string
                let rect = CGRect(origin: point, size: NSMakeSize(xAdd, yAdd))
                cells.append(EntertainmentAccessibilityCell(id: AnyHashable(index), label: emoji, frame: rect, press: { [weak self, weak item] in
                    guard let self = self, let item = item else {
                        return
                    }
                    item.selectHandler(emoji, self.content.convert(rect, to: nil))
                }))
                point.x += xAdd
                index += 1
            }
            point.y += yAdd
            point.x = 10
        }
        return cells
    }
    
    private func click() {
        if let currentDownItem = currentDownItem, let item = item as? EBlockItem {
            let wrect = self.content.convert(currentDownItem.0.frame, to: nil)
            item.selectHandler(currentDownItem.1.string, wrect)
        }
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func layout() {
        super.layout()
        content.frame = bounds
    }
    
    public override var backdorColor: NSColor {
        return .clear
    }
    
    public override func set(item:TableRowItem, animated:Bool = false) {
        super.set(item: item, animated: animated)
        
        guard let item = item as? EBlockItem else {
            return
        }
        
        updateLines(item: item, animated: animated)
    }
    
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        for (_, line) in lines {
            line.contentsScale = backingScaleFactor
        }
    }
    
    public func updateLines(item: EBlockItem, animated: Bool) {
        self.virtualLayers = EntertainmentVirtualRowLayers.isEnabled
        self.updateClipFrameObserver()
        let count = item.symbols.count
        let computed = self.layerPlan(for: item)
        let plan = computed ?? (self.virtualLayers ? .empty : .full(count: count))
        let geometry = EBlockRowView.geometry(item)

        var validIds = Set<LineLayer.Key>()
        for (index, symbol) in item.symbols.enumerated() {
            let id = LineLayer.Key(value: symbol.string.hashValue, index: index)
            let materialize = plan.create.contains(index) || (plan.keep.contains(index) && self.lines[id] != nil)
            guard materialize else {
                continue
            }
            self.applyCell(id: id, symbol: symbol, frame: geometry.frame(index), item: item, animated: animated)
            validIds.insert(id)
        }

        var removeKeys: [LineLayer.Key] = []
        for (key, itemLayer) in self.lines {
            if !validIds.contains(key) {
                removeKeys.append(key)
                itemLayer.removeFromSuperlayer()
            }
        }
        for key in removeKeys {
            self.lines.removeValue(forKey: key)
        }
        if self.virtualLayers, computed != nil {
            self.layerWindow.didApply(plan)
        } else {
            self.layerWindow.reset()
        }
    }

    private func applyCell(id: LineLayer.Key, symbol: NSAttributedString, frame: CGRect, item: EBlockItem, animated: Bool) {
        let view: LineLayer
        if let current = self.lines[id] {
            view = current
        } else {
            view = LineLayer(emoji: symbol)
            self.lines[id] = view
            self.content.layer?.addSublayer(view)
        }
        view.frame = frame
        view.setSelection(order: item.selectedOrders[emojiSelectionKey(symbol.string)], color: item.selectionColor ?? theme.colors.text, accent: theme.colors.accent, animated: animated)
    }

    private var virtualLayers: Bool = false
    private var layerWindow = PanelLayerWindowState()
    private let clipFrameObserver = PanelClipFrameObserver()

    private func layerPlan(for item: EBlockItem) -> PanelLayerWindowPlan? {
        guard self.virtualLayers else {
            return .full(count: item.symbols.count)
        }
        guard self.window != nil else {
            return nil
        }
        guard let scrollView = self.enclosingScrollView else {
            return .full(count: item.symbols.count)
        }
        let clipView = scrollView.contentView
        let bounds = clipView.bounds
        let clipRect = self.content.convert(bounds, from: clipView)
        let presented = scrollView.documentView.map { self.content.convert($0.visibleRect, from: $0) }
        let direction = self.layerWindow.observe(offset: bounds.minY, threshold: bounds.height * 0.1)
        return EntertainmentVirtualRowLayers.policy.plan(grid: EBlockRowView.geometry(item).grid, viewport: PanelLayerViewport(clip: clipRect, presented: presented), direction: direction)
    }

    private func updateClipFrameObserver() {
        if self.virtualLayers, self.window != nil {
            self.clipFrameObserver.update(self.enclosingScrollView?.contentView, handler: { [weak self] in
                self?.updateAnimatableContent()
            })
        } else {
            self.clipFrameObserver.remove()
        }
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        self.updateClipFrameObserver()
    }

    public override func updateAnimatableContent() {
        guard self.virtualLayers, let item = self.item as? EBlockItem, let plan = self.layerPlan(for: item) else {
            return
        }
        switch self.layerWindow.decide(plan) {
        case .none:
            break
        case .applyNow:
            self.applyLayerWindow(plan, item: item)
        case .schedule:
            DispatchQueue.main.async { [weak self] in
                self?.flushLayerWindow()
            }
        }
    }

    private func flushLayerWindow() {
        self.layerWindow.didFlush()
        guard self.virtualLayers, let item = self.item as? EBlockItem, let plan = self.layerPlan(for: item), self.layerWindow.needsApply(plan) else {
            return
        }
        self.applyLayerWindow(plan, item: item)
    }

    private func applyLayerWindow(_ plan: PanelLayerWindowPlan, item: EBlockItem) {
        var removeKeys: [LineLayer.Key] = []
        for (key, itemLayer) in self.lines where !plan.keep.contains(key.index) {
            removeKeys.append(key)
            itemLayer.removeFromSuperlayer()
        }
        for key in removeKeys {
            self.lines.removeValue(forKey: key)
        }
        let symbols = item.symbols
        let geometry = EBlockRowView.geometry(item)
        for index in plan.create where index < symbols.count {
            let symbol = symbols[index]
            let id = LineLayer.Key(value: symbol.string.hashValue, index: index)
            if self.lines[id] == nil {
                self.applyCell(id: id, symbol: symbol, frame: geometry.frame(index), item: item, animated: false)
            }
        }
        self.layerWindow.didApply(plan)
    }
}

extension EBlockRowView: EmojiesPurgeableRowView {
    func purgeContent() {
        for (_, line) in self.lines {
            line.removeFromSuperlayer()
        }
        self.lines.removeAll()
        self.layerWindow.reset()
    }
}

#if DEBUG
extension EBlockRowView: PanelLayerWindowLabRow {
    var labLiveLayers: Int {
        return self.lines.count
    }
    var labCellCount: Int {
        return (self.item as? EBlockItem)?.symbols.count ?? 0
    }
    func labVisibleCoverage() -> (cells: Int, missing: Int) {
        guard let item = self.item as? EBlockItem, self.window != nil, let clipView = self.enclosingScrollView?.contentView else {
            return (0, 0)
        }
        let visibleRect = self.content.bounds.intersection(self.content.convert(clipView.bounds, from: clipView))
        guard !visibleRect.isEmpty else {
            return (0, 0)
        }
        let geometry = EBlockRowView.geometry(item)
        var cells = 0
        var missing = 0
        for (index, symbol) in item.symbols.enumerated() where geometry.frame(index).intersects(visibleRect) {
            cells += 1
            if self.lines[LineLayer.Key(value: symbol.string.hashValue, index: index)]?.superlayer == nil {
                missing += 1
            }
        }
        return (cells, missing)
    }
}
#endif
