import Cocoa
import HostedRows
import TGUIKit
import LoomCore
import LoomUI

protocol ChatReadingSurface: AnyObject {
    var history: ChatHistoryViewport? { get }
    var isLive: Bool { get }
    var clockHost: CALayer? { get }
    var documentLayer: CALayer? { get }
    func documentSign(_ layer: CALayer) -> CGFloat
    func documentAnimation(forKey key: String) -> CAAnimation?
    func setDocumentAnimation(forKey key: String, _ make: ((CALayer, CGFloat) -> CAAnimation)?)
    func rowLayer(_ id: AnyHashable) -> CALayer?
    func rowCompanions(_ id: AnyHashable, of layer: CALayer) -> [CALayer]
    func rowSign(_ layer: CALayer) -> CGFloat
    func modelTop(_ id: AnyHashable) -> CGFloat?
    func modelHeight(_ id: AnyHashable) -> CGFloat?
    var isAtBottom: Bool { get }
    var isAnimateScrolling: Bool { get }
    func scrollToBottom()
    func pin(by delta: CGFloat)
    func takeRowContentChanges() -> [AnyHashable: Bool]
    func preserveRows(_ range: NSRange, reach: CGFloat, duration: Double)
}

final class ChatLoomReadingSurface: ChatReadingSurface {
    private weak var model: ChatLoomHistoryModel?
    private weak var host: ChatLoomHistoryListHost?
    private struct Lease: Equatable {
        let create: CGFloat
        let keep: CGFloat
        let lazy: CGFloat
    }

    private var leaseToken = 0
    private var leaseBase: Lease?
    private var leaseApplied: Lease?
    private var leaseReach: CGFloat = 0

    init(host: ChatLoomHistoryListHost) {
        self.host = host
        self.model = host.model
    }

    var history: ChatHistoryViewport? {
        model
    }

    private var contentLayers: [CALayer] {
        guard let loomView = host?.list.loomView, let scroll = host?.list.scrollElement else { return [] }
        return loomView.scrollContentLayers(of: scroll)
    }

    var isLive: Bool {
        guard let model else { return false }
        return model.container.window != nil && documentLayer != nil
    }

    var clockHost: CALayer? {
        model?.container.layer
    }

    var documentLayer: CALayer? {
        contentLayers.first
    }

    func documentSign(_ layer: CALayer) -> CGFloat {
        host?.list.readingDownSign(of: layer) ?? -1
    }

    func documentAnimation(forKey key: String) -> CAAnimation? {
        let layers = contentLayers
        guard let first = layers.first, let animation = first.animation(forKey: key) else { return nil }
        for layer in layers.dropFirst() where layer.animation(forKey: key) == nil {
            return nil
        }
        return animation
    }

    func setDocumentAnimation(forKey key: String, _ make: ((CALayer, CGFloat) -> CAAnimation)?) {
        for layer in contentLayers {
            layer.removeAnimation(forKey: key)
            if let make {
                layer.add(make(layer, documentSign(layer)), forKey: key)
            }
        }
    }

    func rowLayer(_ id: AnyHashable) -> CALayer? {
        guard let host, let item = model?.item(stableId: id) else { return nil }
        return host.list.readingRowLayers(for: item).first
    }

    func rowCompanions(_ id: AnyHashable, of layer: CALayer) -> [CALayer] {
        guard let host, let item = model?.item(stableId: id) else { return [] }
        let layers = host.list.readingRowLayers(for: item)
        guard layers.first === layer else { return [] }
        return Array(layers.dropFirst())
    }

    func rowSign(_ layer: CALayer) -> CGFloat {
        host?.list.readingDownSign(of: layer) ?? -1
    }

    func modelTop(_ id: AnyHashable) -> CGFloat? {
        guard let model, let item = model.item(stableId: id), let index = model.index(of: item) else {
            return nil
        }
        let rect = model.rectOf(index: index)
        return model.frame.height - (rect.maxY - model.clipBounds.minY)
    }

    func modelHeight(_ id: AnyHashable) -> CGFloat? {
        guard let model, let item = model.item(stableId: id), let index = model.index(of: item) else {
            return nil
        }
        return model.rectOf(index: index).height
    }

    var isAtBottom: Bool {
        guard let model else {
            return true
        }
        return (model.scrollDestination?.y ?? model.clipBounds.minY) <= 1
    }

    var isAnimateScrolling: Bool {
        model?.isAnimateScrolling ?? false
    }

    func scrollToBottom() {
        guard let model, !model.isOutOfBounds else {
            return
        }
        if abs(model.clipBounds.minY) >= 0.5 {
            model.setClipOrigin(NSMakePoint(0, 0), cancel: true)
        }
    }

    func pin(by delta: CGFloat) {
        guard let model, !model.isOutOfBounds else {
            return
        }
        let current = model.clipBounds.minY
        let y = model.constrain(current + delta)
        if abs(y - current) >= 0.25 {
            model.setClipOrigin(NSMakePoint(0, y), cancel: true)
        }
    }

    func takeRowContentChanges() -> [AnyHashable: Bool] {
        model?.takeRowContentChanges() ?? [:]
    }

    func preserveRows(_ range: NSRange, reach: CGFloat, duration: Double) {
        guard let loomView = host?.list.loomView, let model, range.location != NSNotFound, range.length > 0 else { return }
        leaseToken &+= 1
        let token = leaseToken
        let current = Lease(create: loomView.renderMargins.create, keep: loomView.renderMargins.keep, lazy: loomView.lazyMargin)
        if leaseApplied != current {
            leaseBase = current
            leaseReach = 0
        }
        leaseReach = max(leaseReach, ceil(reach))
        let base = leaseBase ?? current
        let height = max(1, model.frame.height)
        let applied = Lease(create: max(base.create, leaseReach), keep: max(base.keep, leaseReach), lazy: max(base.lazy, leaseReach / height))
        leaseApplied = applied
        if applied != current {
            loomView.renderMargins = (applied.create, applied.keep)
            loomView.lazyMargin = applied.lazy
            loomView.updateNow()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            self?.releaseLease(token)
        }
    }

    private func releaseLease(_ token: Int) {
        guard token == leaseToken, let loomView = host?.list.loomView, let base = leaseBase, let applied = leaseApplied else { return }
        leaseBase = nil
        leaseApplied = nil
        leaseReach = 0
        let current = Lease(create: loomView.renderMargins.create, keep: loomView.renderMargins.keep, lazy: loomView.lazyMargin)
        guard current == applied else { return }
        loomView.renderMargins = (base.create, base.keep)
        loomView.lazyMargin = base.lazy
    }
}

extension ChatLoomHistoryList {
    @discardableResult
    func promoteNow(_ item: HostedRowItem, reason: ChatLoomDrawnRowPromotions.Reason) -> HostedRowView? {
        if let view = rowView(for: item), view.item === item {
            return view
        }
        promote(item, reason: reason)
        if rowView(for: item) == nil, !publishingDrawnRows {
            loomView?.updateNow()
        }
        guard let view = rowView(for: item), view.item === item else {
            return nil
        }
        return view
    }

    func readingRowLayers(for item: HostedRowItem) -> [CALayer] {
        var layers: [CALayer] = []
        if let view = rowView(for: item), view.item === item, view.superview != nil, let layer = view.layer {
            layers.append(layer)
        }
        guard let loomView, let rows = loomView.runtime.lazyForEaches.first, let lazy = rows.lazyRows, let span = rows.realizedSpan,
              let key = drawnKey(for: item) else {
            return layers
        }
        let order = self.order
        for index in span where index >= 0 && index < lazy.count && index < order.count && order[index] == key {
            if let row = lazy[index], let element = ChatLoomHistoryList.readingTagged(row, key: key), element.rendered, let layer = element.renderObject as? CALayer, !layers.contains(where: { $0 === layer }) {
                layers.append(layer)
            }
            break
        }
        return layers
    }

    func readingViewportImages(for item: HostedRowItem) -> [(layer: CALayer, height: CGFloat)] {
        guard let loomView, let rows = loomView.runtime.lazyForEaches.first, let lazy = rows.lazyRows, let span = rows.realizedSpan,
              let key = drawnKey(for: item) else {
            return []
        }
        let order = self.order
        var result: [(layer: CALayer, height: CGFloat)] = []
        for index in span where index >= 0 && index < lazy.count && index < order.count && order[index] == key {
            guard let row = lazy[index], let element = ChatLoomHistoryList.readingTagged(row, key: key) else { break }
            element.forEachDescendant { part in
                guard part.rendered, let layer = part.renderObject as? CALayer, let height = ChatLoomHistoryList.viewportHeight(part.style.contentMode) else { return }
                result.append((layer, height))
            }
            break
        }
        return result
    }

    fileprivate static func viewportHeight(_ mode: String) -> CGFloat? {
        guard mode.hasPrefix("viewport") else { return nil }
        let fields = mode.dropFirst("viewport".count).split(whereSeparator: { $0.isWhitespace || $0 == "," }).compactMap { Double($0) }
        guard fields.count == 4, fields.allSatisfy({ $0.isFinite }), fields[2] > 0, fields[3] > 0 else { return nil }
        return CGFloat(fields[3])
    }

    func readingDownSign(of layer: CALayer) -> CGFloat {
        guard let loomView, let root = loomView.layer, let superlayer = layer.superlayer else { return -1 }
        let down: CGFloat = loomView.isFlipped ? 1 : -1
        let a = superlayer.convert(CGPoint(x: 0, y: 0), from: root)
        let b = superlayer.convert(CGPoint(x: 0, y: 1), from: root)
        return b.y - a.y >= 0 ? down : -down
    }

    fileprivate static func readingTagged(_ row: Element, key: Int) -> Element? {
        let id = "m\(key)"
        var element = row
        for _ in 0 ..< 5 {
            if element.style.id == id { return element }
            guard let child = element.children.first else { return nil }
            element = child
        }
        return element.style.id == id ? element : nil
    }
}
