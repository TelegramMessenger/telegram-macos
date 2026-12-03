import Cocoa
import HostedRows
import TGUIKit
import LoomCore
import LoomUI

struct ChatLoomHistoryMotion {
    var slides = false
    var resizes = false
    var fadeIn: Set<AnyHashable> = []
    var fadeOut: Set<AnyHashable> = []
    var enterOffset: [AnyHashable: CGFloat] = [:]
    var follows = false
    var anchor: AnyHashable?
    var clips: Set<AnyHashable> = []

    mutating func merge(_ other: ChatLoomHistoryMotion) {
        slides = slides || other.slides
        follows = follows || other.follows
        anchor = anchor ?? other.anchor
        resizes = resizes || other.resizes
        fadeIn.formUnion(other.fadeIn)
        fadeOut.formUnion(other.fadeOut)
        enterOffset.merge(other.enterOffset) { _, new in new }
        clips.formUnion(other.clips)
    }

    var isEmpty: Bool {
        !slides && !resizes && fadeIn.isEmpty && fadeOut.isEmpty && enterOffset.isEmpty
    }
}

final class ChatLoomHistoryRowMotion {
    static let duration: Double = 0.2
    static let positionKey = "tableRowResize.position"
    static let boundsKey = "tableRowResize.bounds"
    static let enterKey = "historyRowEnter.position"

    var isActive: Bool { depth > 0 }

    private struct Captured {
        let frame: CGRect
        let drawnFrames: [ObjectIdentifier: CGRect]
        let nativeFrames: [ObjectIdentifier: CGRect]
        let inner: [ObjectIdentifier: CGFloat]
    }

    struct Target {
        let layers: [CALayer]
        var frame: CGRect
        let isLayerless: Bool
        let natives: [CALayer]
        var hostedView: HostedRowView? = nil
    }

    private var depth = 0
    private var captured: [AnyHashable: Captured] = [:]
    private var ghosts: [AnyHashable: (image: CGImage, frame: CGRect)] = [:]
    private var pending = ChatLoomHistoryMotion()
    private var originalKeepMargin: CGFloat?
    private var keepMarginGeneration = 0
    var scheduleRestore: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func begin(list: ChatLoomHistoryList, items: [HostedRowItem], range: NSRange, removing: Set<AnyHashable>, reshaping: Set<AnyHashable> = []) {
        begin(view: list.loomView, removing: removing, reshaping: reshaping, targets: { view, root in
            Self.targets(list: list, items: items, range: range, presented: true, view: view, root: root)
        })
    }

    func begin(view: LoomView?, removing: Set<AnyHashable> = [], reshaping: Set<AnyHashable> = [], targets: (LoomView, CALayer) -> [AnyHashable: Target]) {
        depth += 1
        guard depth == 1 else { return }
        captured.removeAll(keepingCapacity: true)
        ghosts.removeAll(keepingCapacity: true)
        pending = ChatLoomHistoryMotion()
        guard let view, let root = view.layer else { return }
        let targets = targets(view, root)
        if !targets.isEmpty {
            let margins = view.renderMargins
            if margins.keep < view.bounds.height {
                originalKeepMargin = originalKeepMargin ?? margins.keep
                view.renderMargins = (margins.create, view.bounds.height)
            }
        }
        for (id, target) in targets {
            var drawnFrames: [ObjectIdentifier: CGRect] = [:]
            if target.hostedView == nil {
                for layer in target.layers where target.isLayerless || layer !== target.layers.first {
                    if let frame = Self.frame(of: layer, presented: true, in: root) {
                        drawnFrames[ObjectIdentifier(layer)] = frame
                    }
                }
            }
            var nativeFrames: [ObjectIdentifier: CGRect] = [:]
            for layer in target.natives {
                if let frame = Self.frame(of: layer, presented: true, in: root) {
                    nativeFrames[ObjectIdentifier(layer)] = frame
                }
            }
            var inner: [ObjectIdentifier: CGFloat] = [:]
            if target.hostedView == nil, reshaping.contains(id) {
                for layer in target.layers {
                    Self.captureInner(layer, root: root, into: &inner)
                }
            }
            captured[id] = Captured(frame: target.frame, drawnFrames: drawnFrames, nativeFrames: nativeFrames, inner: inner)
            if removing.contains(id), let image = Self.snapshot(target, root: root) {
                ghosts[id] = (image, target.frame)
            }
        }
    }

    func end(_ motion: ChatLoomHistoryMotion, list: ChatLoomHistoryList, items: [HostedRowItem], range: NSRange) {
        end(motion, view: list.loomView, targets: { view, root in
            Self.targets(list: list, items: items, range: range, presented: false, view: view, root: root)
        })
    }

    func end(_ motion: ChatLoomHistoryMotion, view: LoomView?, targets: (LoomView, CALayer) -> [AnyHashable: Target]) {
        pending.merge(motion)
        depth -= 1
        guard depth == 0 else { return }
        defer {
            if let view { restoreKeepMargin(in: view) }
            captured.removeAll(keepingCapacity: true)
            ghosts.removeAll(keepingCapacity: true)
            pending = ChatLoomHistoryMotion()
        }
        let motion = pending
        guard !motion.isEmpty, let view, let root = view.layer else { return }
        let down: CGFloat = view.isFlipped ? 1 : -1
        var targets = targets(view, root)
        let held = motion.anchor.flatMap { anchor in targets[anchor].flatMap { self.heldShift(captured[anchor], $0, root: root) } } ?? 0
        if held != 0 {
            targets = targets.mapValues { target in
                var shown = target
                shown.frame = target.frame.offsetBy(dx: 0, dy: held)
                return shown
            }
        }
        func settled(_ layer: CALayer) -> CGRect? {
            Self.frame(of: layer, presented: false, in: root)?.offsetBy(dx: 0, dy: held)
        }
        CATransaction.begin()
        for (id, target) in targets {
            let previous = captured[id]
            let entering = motion.enterOffset[id] != nil && previous == nil
            let old: CGRect?
            if motion.slides || motion.resizes || motion.enterOffset[id] != nil, let previous {
                old = previous.frame
            } else if let offset = motion.enterOffset[id] {
                old = target.frame.offsetBy(dx: 0, dy: offset * down)
            } else {
                old = nil
            }
            let fades = motion.fadeIn.contains(id) || entering
            let reshaped = previous.map { abs($0.frame.height - target.frame.height) > 0.5 || abs($0.frame.width - target.frame.width) > 0.5 } ?? false
            for layer in target.layers {
                if let old {
                    if let from = previous?.drawnFrames[ObjectIdentifier(layer)],
                       let to = settled(layer) {
                        Self.moveDrawnLayer(layer, from: from, to: to, in: root, resizes: motion.resizes)
                    } else {
                        Self.animate(layer, from: old, to: target.frame, root: root, entering: entering, resizes: motion.resizes)
                    }
                    if reshaped, !entering, let previous, !previous.inner.isEmpty, let to = settled(layer) {
                        let start = previous.drawnFrames[ObjectIdentifier(layer)]?.minY ?? (old.minY + to.minY - target.frame.minY)
                        Self.holdInner(layer, start: start, end: to.minY, captured: previous.inner, root: root, shift: held)
                    }
                }
                if fades {
                    layer.animateAlpha(from: 0, to: CGFloat(layer.opacity), duration: Self.duration)
                }
            }
            if motion.resizes, motion.clips.contains(id), reshaped, !entering, let previous, target.hostedView == nil {
                let row = target.frame.offsetBy(dx: 0, dy: -held)
                for layer in target.layers {
                    Self.clip(layer, row: row, from: previous.frame.height, down: down, root: root)
                }
            }
            for layer in target.natives {
                if let old {
                    if !entering, let from = previous?.nativeFrames[ObjectIdentifier(layer)], let to = settled(layer) {
                        Self.move(layer, from: from, to: to, root: root)
                    } else {
                        Self.animate(layer, from: old, to: target.frame, root: root, entering: entering, resizes: false)
                    }
                }
                if fades {
                    layer.animateAlpha(from: 0, to: CGFloat(layer.opacity), duration: Self.duration)
                }
            }
        }
        for id in motion.fadeOut where targets[id] == nil {
            guard let ghost = ghosts[id] else { continue }
            let layer = CALayer()
            layer.contents = ghost.image
            layer.contentsGravity = .resize
            layer.frame = ghost.frame
            layer.zPosition = 1
            root.addSublayer(layer)
            layer.opacity = 0
            layer.animateAlpha(from: 1, to: 0, duration: ChatLoomHistoryRowMotion.duration, removeOnCompletion: true, completion: { [weak layer] _ in
                layer?.removeFromSuperlayer()
            })
        }
        CATransaction.commit()
    }

    static let clipKey = "historyRowClip"

    private final class ClipRelease: NSObject, CAAnimationDelegate {
        weak var layer: CALayer?
        weak var mask: CALayer?

        init(layer: CALayer, mask: CALayer) {
            self.layer = layer
            self.mask = mask
        }

        func animationDidStop(_ anim: CAAnimation, finished flag: Bool) {
            guard flag, let layer, let mask, layer.mask === mask else { return }
            layer.mask = nil
        }
    }

    private static func clip(_ layer: CALayer, row: CGRect, from old: CGFloat, down: CGFloat, root: CALayer) {
        let reused = layer.mask?.name == clipKey ? layer.mask : nil
        guard layer.mask == nil || reused != nil, abs(old - row.height) > 0.5 else { return }
        let wide = row.insetBy(dx: -row.width, dy: 0)
        func region(_ height: CGFloat) -> CGRect {
            let top = down > 0 ? row.minY : row.maxY - height
            return layer.convert(CGRect(x: wide.minX, y: top, width: wide.width, height: height), from: root)
        }
        let start = region(old)
        let end = region(row.height)
        let mask = reused ?? CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.name = clipKey
        mask.backgroundColor = NSColor.black.cgColor
        mask.frame = end
        layer.mask = mask
        CATransaction.commit()
        let bounds = CABasicAnimation(keyPath: "bounds")
        bounds.fromValue = NSValue(rect: CGRect(origin: .zero, size: start.size))
        bounds.toValue = NSValue(rect: CGRect(origin: .zero, size: end.size))
        let position = CABasicAnimation(keyPath: "position")
        position.fromValue = NSValue(point: CGPoint(x: start.midX, y: start.midY))
        position.toValue = NSValue(point: CGPoint(x: end.midX, y: end.midY))
        let group = CAAnimationGroup()
        group.animations = [bounds, position]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = true
        group.delegate = ClipRelease(layer: layer, mask: mask)
        mask.removeAnimation(forKey: clipKey)
        mask.add(group, forKey: clipKey)
    }

    private func heldShift(_ previous: Captured?, _ target: Target, root: CALayer) -> CGFloat? {
        guard let previous else { return nil }
        if target.hostedView != nil || !target.isLayerless {
            return previous.frame.minY - target.frame.minY
        }
        for layer in target.layers {
            if let from = previous.drawnFrames[ObjectIdentifier(layer)], let to = Self.frame(of: layer, presented: false, in: root) {
                return from.minY - to.minY
            }
        }
        return nil
    }

    private func restoreKeepMargin(in view: LoomView) {
        guard let keepMargin = originalKeepMargin else { return }
        keepMarginGeneration &+= 1
        let generation = keepMarginGeneration
        scheduleRestore(Self.duration) { [weak self, weak view] in
            guard let self, self.keepMarginGeneration == generation else { return }
            if let view {
                view.renderMargins = (view.renderMargins.create, keepMargin)
            }
            self.originalKeepMargin = nil
        }
    }

    private static func animate(_ layer: CALayer, from old: CGRect, to new: CGRect, root: CALayer, entering: Bool, resizes: Bool) {
        guard let superlayer = layer.superlayer else { return }
        let sign = axisSign(from: root, to: superlayer)
        let delta = (old.minY - new.minY) * sign
        let key = entering ? enterKey : positionKey
        layer.removeAnimation(forKey: positionKey)
        layer.removeAnimation(forKey: enterKey)
        if abs(delta) > 0.25 {
            let animation = CABasicAnimation(keyPath: "position")
            animation.fromValue = NSValue(point: NSMakePoint(0, delta))
            animation.toValue = NSValue(point: .zero)
            animation.isAdditive = true
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animation.isRemovedOnCompletion = true
            layer.add(animation, forKey: key)
        }
        if resizes, !entering, layer.delegate is NSView, abs(old.height - new.height) > 0.25 {
            layer.removeAnimation(forKey: boundsKey)
            let bounds = CABasicAnimation(keyPath: "bounds")
            bounds.fromValue = NSValue(rect: NSMakeRect(layer.bounds.minX, layer.bounds.minY, layer.bounds.width, old.height))
            bounds.toValue = NSValue(rect: layer.bounds)
            bounds.duration = duration
            bounds.timingFunction = CAMediaTimingFunction(name: .easeOut)
            bounds.isRemovedOnCompletion = true
            layer.add(bounds, forKey: boundsKey)
        }
    }

    static func move(_ layer: CALayer, from old: CGRect, to new: CGRect, root: CALayer) {
        guard let superlayer = layer.superlayer else { return }
        let a = superlayer.convert(old, from: root).origin
        let b = superlayer.convert(new, from: root).origin
        move(layer, delta: CGPoint(x: a.x - b.x, y: a.y - b.y))
    }

    private static func moveDrawnLayer(_ layer: CALayer, from old: CGRect, to new: CGRect, in root: CALayer, resizes: Bool) {
        guard let superlayer = layer.superlayer else { return }
        let animatesBounds = resizes && layer.animation(forKey: "bounds") != nil
        let from = superlayer.convert(CGPoint(x: old.midX, y: animatesBounds ? old.midY : old.minY), from: root)
        let to = superlayer.convert(CGPoint(x: new.midX, y: animatesBounds ? new.midY : new.minY), from: root)
        if resizes {
            layer.removeAnimation(forKey: "position")
        }
        move(layer, delta: CGPoint(x: resizes ? from.x - to.x : 0, y: from.y - to.y))
    }

    private static func move(_ layer: CALayer, delta: CGPoint) {
        layer.removeAnimation(forKey: positionKey)
        layer.removeAnimation(forKey: enterKey)
        guard abs(delta.x) > 0.25 || abs(delta.y) > 0.25 else { return }
        let animation = CABasicAnimation(keyPath: "position")
        animation.fromValue = NSValue(point: delta)
        animation.toValue = NSValue(point: .zero)
        animation.isAdditive = true
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.isRemovedOnCompletion = true
        layer.add(animation, forKey: positionKey)
    }

    static let innerKey = "tableRowResize.inner"

    private static func captureInner(_ layer: CALayer, root: CALayer, into result: inout [ObjectIdentifier: CGFloat], depth: Int = 0) {
        guard depth < 12 else { return }
        for child in layer.sublayers ?? [] {
            guard result.count < 160 else { return }
            if let frame = frame(of: child, presented: true, in: root) {
                result[ObjectIdentifier(child)] = frame.minY
            }
            captureInner(child, root: root, into: &result, depth: depth + 1)
        }
    }

    private static func movesItself(_ layer: CALayer) -> Bool {
        for key in layer.animationKeys() ?? [] where key != innerKey && key != positionKey && key != enterKey {
            guard let animation = layer.animation(forKey: key) as? CAPropertyAnimation, let path = animation.keyPath else { continue }
            if path.hasPrefix("position") || path.hasPrefix("transform") || path == "bounds" || path.hasPrefix("bounds.") {
                return true
            }
        }
        return false
    }

    private static func holdInner(_ layer: CALayer, start: CGFloat, end: CGFloat, captured: [ObjectIdentifier: CGFloat], root: CALayer, shift: CGFloat = 0, depth: Int = 0) {
        guard depth < 12 else { return }
        for child in layer.sublayers ?? [] {
            guard let target = frame(of: child, presented: false, in: root)?.offsetBy(dx: 0, dy: shift) else { continue }
            let relative = target.minY - end
            let carried = start + relative
            var childStart = carried
            if let old = captured[ObjectIdentifier(child)] {
                if movesItself(child) {
                    childStart = old
                } else {
                    child.removeAnimation(forKey: innerKey)
                    let own = old - carried
                    if abs(own) > 0.5 {
                        let animation = CABasicAnimation(keyPath: "position")
                        animation.fromValue = NSValue(point: NSMakePoint(0, own * axisSign(from: root, to: layer)))
                        animation.toValue = NSValue(point: .zero)
                        animation.isAdditive = true
                        animation.duration = duration
                        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        animation.isRemovedOnCompletion = true
                        child.add(animation, forKey: innerKey)
                    }
                    childStart = old
                }
            }
            holdInner(child, start: childStart, end: target.minY, captured: captured, root: root, shift: shift, depth: depth + 1)
        }
    }

    private static func axisSign(from root: CALayer, to target: CALayer) -> CGFloat {
        let a = target.convert(CGPoint(x: 0, y: 0), from: root)
        let b = target.convert(CGPoint(x: 0, y: 1), from: root)
        return b.y - a.y >= 0 ? 1 : -1
    }

    private static func frame(of layer: CALayer, presented: Bool, in root: CALayer) -> CGRect? {
        guard let superlayer = layer.superlayer else { return nil }
        if presented, let presentation = layer.presentation(), let ancestor = root.presentation() {
            if let content = gliding(above: layer, below: root), let moving = content.presentation() {
                return root.convert(presentation.convert(presentation.bounds, to: moving), from: content)
            }
            return presentation.convert(presentation.bounds, to: ancestor)
        }
        return root.convert(layer.frame, from: superlayer)
    }

    private static func gliding(above layer: CALayer, below root: CALayer) -> CALayer? {
        let key = LoomView.glideAnimationKey
        var node = layer.superlayer
        while let current = node, current !== root {
            if current.animation(forKey: key) != nil { return current }
            node = current.superlayer
        }
        return nil
    }

    private static func targets(list: ChatLoomHistoryList, items: [HostedRowItem], range: NSRange, presented: Bool, view: LoomView, root: CALayer) -> [AnyHashable: Target] {
        let window = range.location ..< min(items.count, range.location + range.length)
        var result: [AnyHashable: Target] = [:]
        for index in window {
            let item = items[index]
            guard let key = list.drawnKey(for: item), let element = list.realizedRowElement(key: key) else { continue }
            if let view = list.rowView(for: item), view.item === item, view.superview != nil, let layer = view.layer,
               let frame = frame(of: layer, presented: presented, in: root) {
                result[item.stableId] = Target(layers: [layer], frame: frame, isLayerless: false, natives: [], hostedView: view)
            } else {
                result[item.stableId] = drawnTarget(of: element, view: view, root: root, presented: presented)
            }
        }
        return result
    }

    static func drawnTarget(of element: Element, view: LoomView, root: CALayer, presented: Bool) -> Target? {
        let layers = renderLayers(in: element)
        let rowLayer = element.renderObject as? CALayer
        var frame = rowLayer.flatMap { Self.frame(of: $0, presented: presented, in: root) } ?? view.rect(of: element)
        if rowLayer == nil, presented,
           let moving = layers.first(where: { $0.animation(forKey: positionKey) != nil || $0.animation(forKey: enterKey) != nil }),
           let from = Self.frame(of: moving, presented: true, in: root), let to = Self.frame(of: moving, presented: false, in: root) {
            frame.origin.y += from.minY - to.minY
        }
        let natives = nativeLayers(in: element, view: view, rowLayers: layers)
        guard !layers.isEmpty || !natives.isEmpty else { return nil }
        return Target(layers: layers, frame: frame, isLayerless: rowLayer == nil, natives: natives)
    }

    static func renderLayers(in element: Element) -> [CALayer] {
        var layers: [CALayer] = []
        func collect(_ element: Element, under coveringLayer: CALayer?) {
            var coveringLayer = coveringLayer
            if let layer = element.renderObject as? CALayer, element.rendered, layer.superlayer != nil,
               coveringLayer.map({ !isDescendant(layer, of: $0) }) ?? true {
                layers.append(layer)
                coveringLayer = layer
            }
            for child in element.children {
                collect(child, under: coveringLayer)
            }
        }
        collect(element, under: nil)
        return layers
    }

    static func nativeLayers(in element: Element, view: LoomView, rowLayers: [CALayer]) -> [CALayer] {
        var layers: [CALayer] = []
        element.forEachDescendant { child in
            guard child.kind == .media, let layer = view.nativeView(for: child)?.layer,
                  layer.superlayer != nil, !layers.contains(where: { $0 === layer }) else { return }
            if rowLayers.contains(where: { isDescendant(layer, of: $0) }) { return }
            layers.append(layer)
        }
        return layers
    }

    private static func isDescendant(_ layer: CALayer, of ancestor: CALayer) -> Bool {
        var parent: CALayer? = layer
        while let current = parent {
            if current === ancestor { return true }
            parent = current.superlayer
        }
        return false
    }

    private static func snapshot(_ target: Target, root: CALayer) -> CGImage? {
        let layers = target.layers + target.natives
        guard layers.contains(where: { !$0.isHidden }) else { return nil }
        if let view = target.hostedView, !view.isHidden, view.bounds.width >= 1, view.bounds.height >= 1, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            view.cacheDisplay(in: view.bounds, to: rep)
            return rep.cgImage
        }
        return ChatLoomLayerSnapshot.image(of: layers, in: target.frame, relativeTo: root, scale: root.contentsScale)
    }
}
