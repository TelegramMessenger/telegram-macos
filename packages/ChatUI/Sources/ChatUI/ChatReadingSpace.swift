import Cocoa
import TGUIKit

final class ChatReadingSpace {
    struct Glide {
        static let mass: CGFloat = 1
        static let stiffness: CGFloat = 272
        static let damping: CGFloat = 33
        static let restOffset: CGFloat = 0.1
        static let restVelocity: CGFloat = 2

        let offset: CGFloat
        let velocity: CGFloat
        let begin: CFTimeInterval

        func state(at time: CFTimeInterval) -> (offset: CGFloat, velocity: CGFloat) {
            let t = CGFloat(max(0, time - begin))
            let x0 = offset, v0 = velocity
            let omega = sqrt(Glide.stiffness / Glide.mass)
            let zeta = Glide.damping / (2 * sqrt(Glide.stiffness * Glide.mass))
            if abs(zeta - 1) < 0.0001 {
                let b = v0 + omega * x0
                let decay = exp(-omega * t)
                return ((x0 + b * t) * decay, (b - omega * (x0 + b * t)) * decay)
            } else if zeta < 1 {
                let damped = omega * sqrt(1 - zeta * zeta)
                let decay = exp(-zeta * omega * t)
                let b = (v0 + zeta * omega * x0) / damped
                let position = decay * (x0 * cos(damped * t) + b * sin(damped * t))
                let speed = decay * ((b * damped - zeta * omega * x0) * cos(damped * t) - (x0 * damped + zeta * omega * b) * sin(damped * t))
                return (position, speed)
            } else {
                let root = sqrt(zeta * zeta - 1)
                let r1 = -omega * (zeta - root)
                let r2 = -omega * (zeta + root)
                let c1 = (v0 - r2 * x0) / (r1 - r2)
                let c2 = x0 - c1
                return (c1 * exp(r1 * t) + c2 * exp(r2 * t), c1 * r1 * exp(r1 * t) + c2 * r2 * exp(r2 * t))
            }
        }

        func isSettled(at time: CFTimeInterval) -> Bool {
            let current = state(at: time)
            return abs(current.offset) < Glide.restOffset && abs(current.velocity) < Glide.restVelocity
        }

        var duration: CFTimeInterval {
            var t: CFTimeInterval = 0
            while t < 4 {
                t += 1.0 / 240.0
                if isSettled(at: begin + t) {
                    return t
                }
            }
            return t
        }

        func animation(keyPath: String, sign: CGFloat, layer: CALayer) -> CASpringAnimation {
            let animation = CASpringAnimation(keyPath: keyPath)
            animation.mass = Glide.mass
            animation.stiffness = Glide.stiffness
            animation.damping = Glide.damping
            animation.fromValue = sign * offset
            animation.toValue = 0
            animation.initialVelocity = abs(offset) > 0.0001 ? -velocity / offset : 0
            animation.isAdditive = true
            animation.duration = duration
            animation.beginTime = layer.convertTime(begin, from: nil)
            animation.fillMode = .backwards
            animation.isRemovedOnCompletion = true
            return animation
        }
    }

    struct ContentGlide: Equatable {
        static let curve = CAMediaTimingFunction(name: .easeOut)
        static var duration: CFTimeInterval {
            return TableView.rowContentDuration
        }

        let offset: CGFloat
        let begin: CFTimeInterval

        func offset(at time: CFTimeInterval) -> CGFloat {
            let t = time - begin
            if t <= 0 {
                return offset
            }
            if t >= ContentGlide.duration {
                return 0
            }
            return offset * (1 - ContentGlide.progress(CGFloat(t / ContentGlide.duration)))
        }

        func isFinished(at time: CFTimeInterval) -> Bool {
            return time - begin >= ContentGlide.duration
        }

        func animation(keyPath: String, sign: CGFloat, layer: CALayer, explicitBegin: Bool) -> CABasicAnimation {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = sign * offset
            animation.toValue = 0
            animation.isAdditive = true
            animation.duration = ContentGlide.duration
            animation.timingFunction = ContentGlide.curve
            if explicitBegin {
                animation.beginTime = layer.convertTime(begin, from: nil)
                animation.fillMode = .backwards
            }
            animation.isRemovedOnCompletion = true
            return animation
        }

        static func progress(_ x: CGFloat) -> CGFloat {
            var first: [Float] = [0, 0]
            var second: [Float] = [0, 0]
            curve.getControlPoint(at: 1, values: &first)
            curve.getControlPoint(at: 2, values: &second)
            let x1 = CGFloat(first[0]), y1 = CGFloat(first[1]), x2 = CGFloat(second[0]), y2 = CGFloat(second[1])
            func bezier(_ u: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
                let v = 1 - u
                return 3 * v * v * u * a + 3 * v * u * u * b + u * u * u
            }
            var low: CGFloat = 0, high: CGFloat = 1
            var u = x
            for _ in 0 ..< 40 {
                let value = bezier(u, x1, x2)
                if abs(value - x) < 0.00001 {
                    break
                }
                if value < x {
                    low = u
                } else {
                    high = u
                }
                u = (low + high) / 2
            }
            return bezier(u, y1, y2)
        }
    }

    private struct Captured {
        let id: AnyHashable
        let top: CGFloat
        let height: CGFloat
        let visible: Bool
    }

    private struct Reference {
        let rows: [Captured]
        let atBottom: Bool
    }

    private struct RowGlide {
        let glide: Glide
        weak var layer: CALayer?
    }

    private struct Resize {
        let glide: ContentGlide
        let key: String
        weak var layer: CALayer?
        let upward: Bool
    }

    private struct AppliedContent {
        weak var layer: CALayer?
        var glides: [String: ContentGlide]
    }

    static let gap: CGFloat = 10
    static let glideKey = "readingSpaceGlide"
    static let rowGlideKey = "readingSpaceRowGlide"
    static let rowContentKey = "readingSpaceRowContent"
    static let gradientKey = "readingSpaceGradient"

    private weak var table: TableView?
    private let spacerId: AnyHashable
    private let base: () -> CGFloat
    private let apply: (CGFloat) -> Void
    private(set) var anchor: AnyHashable?
    private(set) var space: CGFloat = 0
    private var slack: CGFloat = 0
    private(set) var glide: Glide?
    private var rowGlides: [AnyHashable: RowGlide] = [:]
    private var resizes: [AnyHashable: Resize] = [:]
    private var applied: [AnyHashable: AppliedContent] = [:]
    private var tracked: [AnyHashable: Int] = [:]
    private var performing = 0
    private var glideDelay: CFTimeInterval = 0
    private var nextResizeKey = 0
    private var implicitBegins: [String: AnyHashable] = [:]
    private var performKeys = Set<String>()
    private var repairScheduled = false
    private(set) var lastJumps: [AnyHashable: CGFloat] = [:]
    private(set) var unresolvedBegins = 0
    private var clockLayer: CALayer?
    private var clockBegin: CFTimeInterval = 0
    var onSettle: (() -> Void)?
    #if DEBUG
    static let debugDownwardOnly = ProcessInfo.processInfo.arguments.contains("-AIMotionDownward")

    func debugPresentationTime() -> CFTimeInterval? {
        return presentationTime()
    }

    var debugObserver: ((_ before: [AnyHashable: CGFloat], _ after: [AnyHashable: CGFloat], _ jumps: [AnyHashable: CGFloat]) -> Void)?

    private func debugVisualTops(at time: CFTimeInterval) -> [AnyHashable: CGFloat] {
        guard let table else {
            return [:]
        }
        var result: [AnyHashable: CGFloat] = [:]
        let viewport = table.frame.height
        let range = table.visibleRows(reach(at: time) + 1)
        guard range.location != NSNotFound else {
            return result
        }
        for index in range.location ..< range.location + range.length where index < table.count {
            let item = table.item(at: index)
            guard item.stableId != spacerId, tracked[item.stableId] == nil, let top = modelTop(item.stableId) else {
                continue
            }
            let visual = top + offset(for: item.stableId, at: time)
            let height = table.rectOf(index: index).height
            if visual + height > 0, visual < viewport {
                result[item.stableId] = visual
            }
        }
        return result
    }
    #endif

    init(table: TableView, spacerId: AnyHashable, base: @escaping () -> CGFloat, apply: @escaping (CGFloat) -> Void) {
        self.table = table
        self.spacerId = spacerId
        self.base = base
        self.apply = apply
    }

    var isActive: Bool {
        return anchor != nil
    }

    var isPerforming: Bool {
        return performing > 0
    }

    func offset(for id: AnyHashable?, at time: CFTimeInterval = CACurrentMediaTime()) -> CGFloat {
        var result = glide?.state(at: time).offset ?? 0
        guard let id else {
            return result
        }
        if let row = rowGlides[id] {
            result += row.glide.state(at: time).offset
        }
        for (_, content) in applied[id]?.glides ?? [:] {
            result += content.offset(at: time)
        }
        return result
    }

    func components(for id: AnyHashable, at time: CFTimeInterval = CACurrentMediaTime()) -> (document: (offset: CGFloat, velocity: CGFloat), spring: (offset: CGFloat, velocity: CGFloat), content: CGFloat) {
        let document = glide?.state(at: time) ?? (offset: 0, velocity: 0)
        let spring = rowGlides[id]?.glide.state(at: time) ?? (offset: 0, velocity: 0)
        var content: CGFloat = 0
        for (_, glide) in applied[id]?.glides ?? [:] {
            content += glide.offset(at: time)
        }
        return (document, spring, content)
    }

    func follow(_ layer: CALayer, id: AnyHashable?, flipped: Bool, key: String) {
        if performing == 0 {
            resolveImplicitBegins()
        }
        let sign: CGFloat = flipped ? 1 : -1
        let now = CACurrentMediaTime()
        func apply(_ glide: Glide?, key: String) {
            guard let glide, !glide.isSettled(at: now) else {
                layer.removeAnimation(forKey: key)
                return
            }
            let animation = glide.animation(keyPath: "position.y", sign: sign, layer: layer)
            if let current = layer.animation(forKey: key) as? CASpringAnimation, abs(current.beginTime - animation.beginTime) < 0.0001, (current.fromValue as? CGFloat) == (animation.fromValue as? CGFloat), current.initialVelocity == animation.initialVelocity {
                return
            }
            layer.removeAnimation(forKey: key)
            layer.add(animation, forKey: key)
        }
        apply(glide, key: key)
        apply(id.flatMap { rowGlides[$0]?.glide }, key: key + "Row")
        let prefix = key + "Content"
        var desired: [String: (glide: ContentGlide, explicit: Bool)] = [:]
        if let id {
            for (name, content) in applied[id]?.glides ?? [:] where !content.isFinished(at: now) {
                desired[prefix + name] = (content, !startsAtCommit(name))
            }
        }
        for existing in layer.animationKeys() ?? [] where existing.hasPrefix(prefix) && desired[existing] == nil {
            layer.removeAnimation(forKey: existing)
        }
        for (name, content) in desired {
            let animation = content.glide.animation(keyPath: "position.y", sign: sign, layer: layer, explicitBegin: content.explicit)
            if let current = layer.animation(forKey: name) as? CABasicAnimation, (current.fromValue as? CGFloat) == (animation.fromValue as? CGFloat), abs(current.beginTime - animation.beginTime) < 0.0001 || (!content.explicit && current.beginTime == 0) {
                continue
            }
            layer.removeAnimation(forKey: name)
            layer.add(animation, forKey: name)
        }
    }

    func mirror(_ layer: CALayer, id: AnyHashable, flipped: Bool, key: String) {
        guard let table else {
            return
        }
        var sources: [(layer: CALayer, keys: [String], sign: CGFloat)] = []
        if let documentLayer = table.documentView?.layer {
            sources.append((documentLayer, [ChatReadingSpace.glideKey], documentSign))
        }
        if let rowLayer = table.item(stableId: id)?.view?.layer {
            let rowKeys = (rowLayer.animationKeys() ?? []).filter { $0 == ChatReadingSpace.rowGlideKey || $0.hasPrefix(ChatReadingSpace.rowContentKey) }
            sources.append((rowLayer, rowKeys, rowSign))
        }
        ChatReadingSpace.mirror(layer, sources: sources, sign: flipped ? 1 : -1, key: key)
    }

    static func mirror(_ layer: CALayer, sources: [(layer: CALayer, keys: [String], sign: CGFloat)], sign: CGFloat, key: String) {
        func scaled(_ value: Any?, _ factor: CGFloat) -> Any? {
            guard let number = value as? NSNumber else {
                return value
            }
            return NSNumber(value: number.doubleValue * Double(factor))
        }
        var desired: [String: CABasicAnimation] = [:]
        for source in sources {
            for sourceKey in source.keys {
                guard let animation = source.layer.animation(forKey: sourceKey) as? CABasicAnimation, let copy = animation.copy() as? CABasicAnimation else {
                    continue
                }
                let factor = sign / source.sign
                copy.fromValue = scaled(animation.fromValue, factor)
                copy.toValue = scaled(animation.toValue, factor)
                copy.delegate = nil
                if animation.beginTime != 0 {
                    copy.beginTime = layer.convertTime(source.layer.convertTime(animation.beginTime, to: nil), from: nil)
                }
                desired[key + sourceKey] = copy
            }
        }
        for existing in layer.animationKeys() ?? [] where existing.hasPrefix(key) && desired[existing] == nil {
            layer.removeAnimation(forKey: existing)
        }
        for (name, animation) in desired {
            if let current = layer.animation(forKey: name) as? CABasicAnimation, abs(current.beginTime - animation.beginTime) < 0.0001, (current.fromValue as? NSNumber) == (animation.fromValue as? NSNumber), (current.toValue as? NSNumber) == (animation.toValue as? NSNumber), current.duration == animation.duration, (current as? CASpringAnimation)?.initialVelocity == (animation as? CASpringAnimation)?.initialVelocity {
                continue
            }
            layer.removeAnimation(forKey: name)
            layer.add(animation, forKey: name)
        }
    }

    private func startsAtCommit(_ key: String) -> Bool {
        if performing > 0 && performKeys.contains(key) {
            return true
        }
        guard implicitBegins[key] != nil else {
            return false
        }
        for (_, content) in applied where content.glides[key] != nil {
            if let animation = content.layer?.animation(forKey: ChatReadingSpace.rowContentKey + key) {
                return animation.beginTime == 0
            }
        }
        return false
    }

    func attach(_ view: TableRowView) {
        guard let id = view.item?.stableId, let layer = view.layer else {
            return
        }
        let now = CACurrentMediaTime()
        attachSpring(id, layer: layer, at: now)
        if let content = applied[id], content.layer !== layer {
            applyContents(id, layer: layer, desired: content.glides, at: now)
        }
    }

    func track(_ id: AnyHashable) {
        tracked[id, default: 0] += 1
    }

    func untrack(_ id: AnyHashable) {
        guard let count = tracked[id] else {
            return
        }
        if count > 1 {
            tracked[id] = count - 1
        } else {
            tracked.removeValue(forKey: id)
        }
    }

    func delayNextGlide(_ delay: CFTimeInterval) {
        glideDelay = max(glideDelay, delay)
    }

    func hold(_ layer: CALayer, id: AnyHashable, origin: CGFloat, start: CFTimeInterval, delay: CFTimeInterval, flipped: Bool, key: String) {
        let sign: CGFloat = flipped ? 1 : -1
        let now = CACurrentMediaTime()
        let release = start + delay
        if now >= release {
            return
        }
        let held = offset(for: id, at: release) - origin
        let tail = Glide(offset: held, velocity: 0, begin: release)
        let end = release + tail.duration
        guard now < end else {
            layer.removeAnimation(forKey: key)
            return
        }
        let from = max(now, start)
        let step: CFTimeInterval = 1.0 / 120.0
        var times: [NSNumber] = []
        var values: [NSNumber] = []
        var t = from
        while t <= end + step {
            let value: CGFloat
            if t < release {
                value = -(offset(for: id, at: t) - origin)
            } else {
                value = -tail.state(at: t).offset
            }
            times.append(NSNumber(value: (t - from) / (end - from)))
            values.append(NSNumber(value: Double(sign * value)))
            t += step
        }
        times[times.count - 1] = 1
        values[values.count - 1] = 0
        let animation = CAKeyframeAnimation(keyPath: "position.y")
        animation.values = values
        animation.keyTimes = times
        animation.calculationMode = .linear
        animation.isAdditive = true
        animation.duration = end - from
        animation.beginTime = layer.convertTime(from, from: nil)
        animation.fillMode = .backwards
        animation.isRemovedOnCompletion = true
        layer.removeAnimation(forKey: key)
        layer.add(animation, forKey: key)
    }

    func begin(anchor: AnyHashable) {
        self.anchor = anchor
        slack = 0
        update()
    }

    func transfer(to id: AnyHashable) {
        guard anchor != nil, anchor != id else {
            return
        }
        anchor = id
        slack = 0
        if let target = required() {
            slack = max(0, target - space)
        }
    }

    func end() {
        anchor = nil
        slack = 0
        set(0)
    }

    func reset() {
        anchor = nil
        slack = 0
        cancelGlides()
        set(0)
    }

    func cancelGlides() {
        glide = nil
        table?.documentView?.layer?.removeAnimation(forKey: ChatReadingSpace.glideKey)
        for (_, row) in rowGlides {
            row.layer?.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
        }
        rowGlides.removeAll()
        for (_, content) in applied {
            for name in content.glides.keys {
                content.layer?.removeAnimation(forKey: ChatReadingSpace.rowContentKey + name)
            }
        }
        applied.removeAll()
        resizes.removeAll()
        implicitBegins.removeAll()
        _ = table?.takeRowContentChanges()
        glideDelay = 0
        onSettle?()
    }

    func update() {
        guard anchor != nil else {
            return
        }
        guard let target = required() else {
            end()
            return
        }
        set(target)
    }

    func adopt(_ target: CGFloat) {
        space = target
        apply(target)
    }

    func required() -> CGFloat? {
        guard let table, let anchor, let anchorItem = table.item(stableId: anchor), let spacer = table.item(stableId: spacerId), let anchorIndex = table.index(of: anchorItem), let spacerIndex = table.index(of: spacer), anchorIndex > spacerIndex else {
            return nil
        }
        let viewport = table.frame.height - table.contentInsets.top
        let below = table.rectOf(index: anchorIndex).maxY - table.rectOf(index: spacerIndex + 1).minY
        return max(0, floor(viewport - ChatReadingSpace.gap - base() - below - slack))
    }

    func perform(at time: CFTimeInterval? = nil, _ change: () -> Void) {
        if performing > 0 {
            change()
            return
        }
        performing += 1
        defer {
            performing -= 1
            glideDelay = 0
            performKeys.removeAll()
        }
        guard let table, table.window != nil, table.documentView?.layer != nil else {
            change()
            update()
            cancelGlides()
            return
        }
        _ = table.takeRowContentChanges()
        resolveImplicitBegins()
        let now = time ?? CACurrentMediaTime()
        #if DEBUG
        let debugBefore = debugObserver != nil ? debugVisualTops(at: now) : [:]
        #endif
        let reference = capture(at: now)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        update()
        settle(from: reference, at: now)
        CATransaction.commit()
        #if DEBUG
        if let debugObserver {
            debugObserver(debugBefore, debugVisualTops(at: now), lastJumps)
        }
        #endif
        onSettle?()
        scheduleImplicitBegins(attempt: 0)
        scheduleRepair()
    }

    func scheduleRepair() {
        guard !repairScheduled else {
            return
        }
        repairScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.repairScheduled = false
            if self.repair() {
                self.onSettle?()
            }
        }
    }

    @discardableResult func repair() -> Bool {
        guard let table, performing == 0 else {
            return false
        }
        resolveImplicitBegins()
        let now = CACurrentMediaTime()
        var active = false
        if let glide, !glide.isSettled(at: now), let layer = table.documentView?.layer {
            active = true
            if layer.animation(forKey: ChatReadingSpace.glideKey) == nil {
                layer.add(glide.animation(keyPath: "position.y", sign: documentSign, layer: layer), forKey: ChatReadingSpace.glideKey)
            }
        }
        for (_, row) in rowGlides where !row.glide.isSettled(at: now) {
            active = true
            if let layer = row.layer, layer.animation(forKey: ChatReadingSpace.rowGlideKey) == nil {
                layer.add(row.glide.animation(keyPath: "position.y", sign: rowSign, layer: layer), forKey: ChatReadingSpace.rowGlideKey)
            }
        }
        for (_, content) in applied {
            guard let layer = content.layer else {
                continue
            }
            for (name, glide) in content.glides where !glide.isFinished(at: now) {
                active = true
                if layer.animation(forKey: ChatReadingSpace.rowContentKey + name) == nil {
                    layer.add(glide.animation(keyPath: "position.y", sign: rowSign, layer: layer, explicitBegin: true), forKey: ChatReadingSpace.rowContentKey + name)
                }
            }
        }
        return active
    }

    func synchronize() {
        if resolveImplicitBegins() {
            onSettle?()
        }
    }

    private func scheduleImplicitBegins(attempt: Int) {
        guard !implicitBegins.isEmpty, attempt < 5 else {
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.004 * Double(attempt)) { [weak self] in
            guard let self else {
                return
            }
            if self.resolveImplicitBegins() {
                self.onSettle?()
            }
            self.scheduleImplicitBegins(attempt: attempt + 1)
        }
    }

    @discardableResult private func resolveImplicitBegins() -> Bool {
        guard !implicitBegins.isEmpty else {
            return false
        }
        let now = CACurrentMediaTime()
        var changed = false
        for (key, id) in implicitBegins {
            guard let resize = resizes[id], resize.key == key, !resize.glide.isFinished(at: now) else {
                if let resize = resizes[id], resize.key == key {
                    unresolvedBegins += 1
                }
                implicitBegins.removeValue(forKey: key)
                continue
            }
            var begin: CFTimeInterval?
            for (_, content) in applied where content.glides[key] == resize.glide {
                if let layer = content.layer, let animation = layer.animation(forKey: ChatReadingSpace.rowContentKey + key), animation.beginTime > 0 {
                    begin = layer.convertTime(animation.beginTime, to: nil)
                    break
                }
            }
            guard let begin else {
                if !applied.contains(where: { $0.value.glides[key] == resize.glide && $0.value.layer != nil }) {
                    implicitBegins.removeValue(forKey: key)
                }
                continue
            }
            implicitBegins.removeValue(forKey: key)
            guard abs(begin - resize.glide.begin) > 0.0001 else {
                continue
            }
            let glide = ContentGlide(offset: resize.glide.offset, begin: begin)
            resizes[id] = Resize(glide: glide, key: key, layer: resize.layer, upward: resize.upward)
            for (rowId, content) in applied where content.glides[key] == resize.glide {
                var glides = content.glides
                glides[key] = glide
                applied[rowId] = AppliedContent(layer: content.layer, glides: glides)
            }
            changed = true
        }
        return changed
    }

    private var documentSign: CGFloat {
        return table?.clipView.isFlipped == true ? 1 : -1
    }

    private var rowSign: CGFloat {
        return table?.documentView?.isFlipped == true ? 1 : -1
    }

    private var isAtBottom: Bool {
        guard let table else {
            return true
        }
        let clip = table.clipView
        let y = clip.destination?.y ?? clip.bounds.minY
        if clip.isFlipped {
            return y + clip.bounds.height >= table.documentSize.height - 1
        }
        return y <= 1
    }

    private func modelHeight(_ id: AnyHashable) -> CGFloat? {
        guard let table, let item = table.item(stableId: id), let index = table.index(of: item) else {
            return nil
        }
        return table.rectOf(index: index).height
    }

    private func modelTop(_ id: AnyHashable) -> CGFloat? {
        guard let table, let documentView = table.documentView, let item = table.item(stableId: id), let index = table.index(of: item) else {
            return nil
        }
        return table.convert(table.rectOf(index: index), from: documentView).minY
    }

    private func presentationTime() -> CFTimeInterval? {
        guard let host = table?.layer else {
            return nil
        }
        if let clockLayer, clockLayer.superlayer === host, clockLayer.animation(forKey: "readingSpaceClock") != nil {
            guard let value = clockLayer.presentation()?.position.x, value > 0 else {
                return nil
            }
            let time = clockBegin + CFTimeInterval(value)
            if CACurrentMediaTime() - time < 0.1 {
                return time
            }
        }
        clockLayer?.removeFromSuperlayer()
        let layer = CALayer()
        layer.isHidden = true
        layer.frame = .zero
        host.addSublayer(layer)
        clockBegin = CACurrentMediaTime()
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.fromValue = 0
        animation.toValue = 1_000_000
        animation.duration = 1_000_000
        animation.beginTime = layer.convertTime(clockBegin, from: nil)
        animation.fillMode = .backwards
        animation.isRemovedOnCompletion = false
        layer.add(animation, forKey: "readingSpaceClock")
        clockLayer = layer
        return nil
    }

    private func reach(at now: CFTimeInterval) -> CGFloat {
        var reach = abs(glide?.state(at: now).offset ?? 0)
        for id in Set(rowGlides.keys).union(applied.keys) {
            reach = max(reach, abs(offset(for: id, at: now)))
        }
        return reach
    }

    private func capture(at now: CFTimeInterval) -> Reference {
        guard let table else {
            return Reference(rows: [], atBottom: true)
        }
        let viewport = table.frame.height
        let range = table.visibleRows(reach(at: now) + viewport)
        var rows: [Captured] = []
        var seen = Set<AnyHashable>()
        func add(_ index: Int) {
            let item = table.item(at: index)
            guard item.stableId != spacerId, !seen.contains(item.stableId), let top = modelTop(item.stableId) else {
                return
            }
            seen.insert(item.stableId)
            let visual = top + offset(for: item.stableId, at: now)
            let height = table.rectOf(index: index).height
            rows.append(Captured(id: item.stableId, top: visual, height: height, visible: visual + height > 0 && visual < viewport))
        }
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length where index < table.count {
                add(index)
            }
        }
        for id in tracked.keys {
            if let item = table.item(stableId: id), let index = table.index(of: item) {
                add(index)
            }
        }
        rows.sort { $0.top < $1.top }
        return Reference(rows: rows, atBottom: isAtBottom)
    }

    private func settle(from reference: Reference, at now: CFTimeInterval) {
        guard let table, let documentLayer = table.documentView?.layer else {
            return
        }
        let scrolling = table.clipView.isAnimateScrolling
        let visibleRows = reference.rows.filter { $0.visible && modelTop($0.id) != nil }
        let anchorRow: Captured?
        var anchorIsBottom = false
        if let anchor, let row = visibleRows.first(where: { $0.id == anchor }) {
            anchorRow = row
        } else if reference.atBottom, let row = visibleRows.last {
            anchorRow = row
            anchorIsBottom = true
        } else {
            anchorRow = visibleRows.first ?? reference.rows.first(where: { modelTop($0.id) != nil })
        }
        if !scrolling {
            if reference.atBottom {
                scrollToBottom()
            } else if let anchorRow, let top = modelTop(anchorRow.id) {
                let wanted = anchorRow.top - offset(for: anchorRow.id, at: now)
                if abs(wanted - top) >= 0.25 {
                    pin(by: wanted - top)
                }
            }
        }

        let changes = table.takeRowContentChanges()
        let presented = min(presentationTime() ?? now, now)
        let anchorTop = anchorRow.flatMap { modelTop($0.id) }
        func growsUpward(_ id: AnyHashable) -> Bool {
            #if DEBUG
            if ChatReadingSpace.debugDownwardOnly {
                return false
            }
            #endif
            guard let anchorRow, let anchorTop, let top = modelTop(id) else {
                return false
            }
            if id == anchorRow.id {
                return anchorIsBottom
            }
            return top < anchorTop - 0.5
        }
        var snaps: [(id: AnyHashable, amount: CGFloat, upward: Bool)] = []
        for row in reference.rows {
            guard row.id != spacerId, let animated = changes[row.id], let height = modelHeight(row.id), abs(height - row.height) >= 0.5 else {
                continue
            }
            let delta = height - row.height
            let running = resizes[row.id].flatMap { $0.glide.isFinished(at: now) ? nil : $0 }
            let upward = running?.upward ?? growsUpward(row.id)
            let lag = running?.glide.offset(at: now) ?? 0
            if animated {
                let shown = resizes[row.id].map { $0.glide.offset(at: presented) } ?? 0
                if abs(lag - shown) >= 0.01 {
                    snaps.append((row.id, lag - shown, upward))
                }
                let key: String
                if let existing = resizes[row.id]?.key {
                    key = existing
                } else {
                    nextResizeKey += 1
                    key = "\(nextResizeKey)"
                }
                resizes[row.id] = Resize(glide: ContentGlide(offset: upward ? shown + delta : shown - delta, begin: now), key: key, layer: table.item(stableId: row.id)?.view?.layer, upward: upward)
                implicitBegins[key] = row.id
                performKeys.insert(key)
            } else {
                resizes.removeValue(forKey: row.id)
                snaps.append((row.id, upward ? lag + delta : lag - delta, upward))
            }
        }
        for (id, resize) in resizes {
            let layer = table.item(stableId: id)?.view?.layer
            if resize.glide.isFinished(at: now) || layer == nil || resize.layer !== layer {
                resizes.removeValue(forKey: id)
            }
        }
        var resizeTops: [(top: CGFloat, key: String, glide: ContentGlide, upward: Bool)] = []
        for (id, resize) in resizes {
            if let top = modelTop(id) {
                resizeTops.append((top, resize.key, resize.glide, resize.upward))
            }
        }
        var snapTops: [(top: CGFloat, amount: CGFloat, upward: Bool)] = []
        for snap in snaps {
            if let top = modelTop(snap.id) {
                snapTops.append((top, snap.amount, snap.upward))
            }
        }
        func follows(_ top: CGFloat, _ source: CGFloat, upward: Bool) -> Bool {
            return upward ? top <= source + 0.5 : source < top - 0.5
        }
        func contents(at top: CGFloat) -> [String: ContentGlide] {
            var result: [String: ContentGlide] = [:]
            for resize in resizeTops where follows(top, resize.top, upward: resize.upward) {
                result[resize.key] = resize.glide
            }
            return result
        }
        func snapped(at top: CGFloat) -> CGFloat {
            var result: CGFloat = 0
            for snap in snapTops where follows(top, snap.top, upward: snap.upward) {
                result += snap.amount
            }
            return result
        }
        func sum(_ glides: [String: ContentGlide]) -> CGFloat {
            var result: CGFloat = 0
            for (_, content) in glides {
                result += content.offset(at: now)
            }
            return result
        }

        let current = glide?.state(at: now) ?? (offset: 0, velocity: 0)
        var target = current.offset
        if let anchorRow, let top = modelTop(anchorRow.id) {
            let spring = rowGlides[anchorRow.id]?.glide.state(at: now).offset ?? 0
            target = anchorRow.top - top - spring - sum(contents(at: top)) - snapped(at: top)
        }
        if abs(target - current.offset) >= 0.25 {
            var begin = now
            if let glide, glide.begin > now {
                begin = glide.begin
            } else if glideDelay > 0, abs(current.velocity) < 30, abs(current.offset) < 2 {
                begin = now + glideDelay
            }
            let next = Glide(offset: target, velocity: begin > now ? 0 : current.velocity, begin: begin)
            documentLayer.removeAnimation(forKey: ChatReadingSpace.glideKey)
            if begin <= now, next.isSettled(at: now) {
                glide = nil
            } else {
                glide = next
                documentLayer.add(next.animation(keyPath: "position.y", sign: documentSign, layer: documentLayer), forKey: ChatReadingSpace.glideKey)
            }
        } else if let glide, glide.isSettled(at: now) {
            self.glide = nil
        }

        let document = glide?.state(at: now).offset ?? 0
        lastJumps = [:]
        var placed: [(top: CGFloat, id: AnyHashable)] = []
        var seen = Set<AnyHashable>()
        for row in reference.rows {
            guard let top = modelTop(row.id), let item = table.item(stableId: row.id) else {
                continue
            }
            seen.insert(row.id)
            placed.append((top, row.id))
            let layer = item.view?.layer
            let desired = contents(at: top)
            let jump = snapped(at: top)
            if abs(jump) >= 0.01 {
                lastJumps[row.id] = -jump
            }
            applyContents(row.id, layer: layer, desired: desired, at: now)
            applySpring(row.id, layer: layer, target: row.top - top - document - sum(desired) - jump, at: now)
        }
        placed.sort { $0.top < $1.top }
        let range = table.visibleRows(reach(at: now) + table.frame.height)
        if range.location != NSNotFound {
            for index in range.location ..< range.location + range.length where index < table.count {
                let item = table.item(at: index)
                guard item.stableId != spacerId, !seen.contains(item.stableId), let top = modelTop(item.stableId) else {
                    continue
                }
                let layer = item.view?.layer
                applyContents(item.stableId, layer: layer, desired: contents(at: top), at: now)
                if let upper = placed.last(where: { $0.top < top - 0.5 }), let spring = rowGlides[upper.id]?.glide, !spring.isSettled(at: now) {
                    copySpring(item.stableId, layer: layer, glide: spring, at: now)
                } else {
                    attachSpring(item.stableId, layer: layer, at: now)
                }
            }
        }
        for (id, row) in rowGlides where !seen.contains(id) {
            if row.glide.isSettled(at: now) || table.item(stableId: id) == nil {
                row.layer?.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
                rowGlides.removeValue(forKey: id)
            }
        }
        for (id, content) in applied {
            let finished = content.glides.values.allSatisfy { $0.isFinished(at: now) }
            if finished || table.item(stableId: id) == nil {
                for name in content.glides.keys {
                    content.layer?.removeAnimation(forKey: ChatReadingSpace.rowContentKey + name)
                }
                applied.removeValue(forKey: id)
            }
        }
        prepareRevealedRows(at: now)
    }

    private func applySpring(_ id: AnyHashable, layer: CALayer?, target: CGFloat, at now: CFTimeInterval) {
        let existing = rowGlides[id]
        let state = existing?.glide.state(at: now) ?? (offset: 0, velocity: 0)
        if abs(target - state.offset) < 0.25 {
            if let existing, existing.layer !== layer {
                existing.layer?.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
                if let layer, !existing.glide.isSettled(at: now) {
                    layer.add(existing.glide.animation(keyPath: "position.y", sign: rowSign, layer: layer), forKey: ChatReadingSpace.rowGlideKey)
                }
                rowGlides[id] = RowGlide(glide: existing.glide, layer: layer)
            }
            return
        }
        existing?.layer?.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
        let next = Glide(offset: target, velocity: state.velocity, begin: now)
        guard !next.isSettled(at: now) else {
            rowGlides.removeValue(forKey: id)
            return
        }
        if let layer {
            layer.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
            layer.add(next.animation(keyPath: "position.y", sign: rowSign, layer: layer), forKey: ChatReadingSpace.rowGlideKey)
        }
        rowGlides[id] = RowGlide(glide: next, layer: layer)
    }

    private func copySpring(_ id: AnyHashable, layer: CALayer?, glide: Glide, at now: CFTimeInterval) {
        rowGlides[id]?.layer?.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
        if let layer {
            layer.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
            layer.add(glide.animation(keyPath: "position.y", sign: rowSign, layer: layer), forKey: ChatReadingSpace.rowGlideKey)
        }
        rowGlides[id] = RowGlide(glide: glide, layer: layer)
    }

    private func attachSpring(_ id: AnyHashable, layer: CALayer?, at now: CFTimeInterval) {
        guard let existing = rowGlides[id], existing.layer !== layer else {
            return
        }
        existing.layer?.removeAnimation(forKey: ChatReadingSpace.rowGlideKey)
        if let layer, !existing.glide.isSettled(at: now) {
            layer.add(existing.glide.animation(keyPath: "position.y", sign: rowSign, layer: layer), forKey: ChatReadingSpace.rowGlideKey)
        }
        rowGlides[id] = RowGlide(glide: existing.glide, layer: layer)
    }

    private func applyContents(_ id: AnyHashable, layer: CALayer?, desired: [String: ContentGlide], at now: CFTimeInterval) {
        let wanted = desired.filter { !$0.value.isFinished(at: now) }
        var current = applied[id] ?? AppliedContent(layer: layer, glides: [:])
        if current.layer !== layer {
            for name in current.glides.keys {
                current.layer?.removeAnimation(forKey: ChatReadingSpace.rowContentKey + name)
            }
            current = AppliedContent(layer: layer, glides: [:])
        }
        for (name, _) in current.glides where wanted[name] == nil {
            layer?.removeAnimation(forKey: ChatReadingSpace.rowContentKey + name)
        }
        if let layer {
            for (name, content) in wanted where current.glides[name] != content {
                layer.removeAnimation(forKey: ChatReadingSpace.rowContentKey + name)
                layer.add(content.animation(keyPath: "position.y", sign: rowSign, layer: layer, explicitBegin: !startsAtCommit(name)), forKey: ChatReadingSpace.rowContentKey + name)
            }
        }
        if wanted.isEmpty {
            applied.removeValue(forKey: id)
        } else {
            applied[id] = AppliedContent(layer: layer, glides: wanted)
        }
    }

    private func prepareRevealedRows(at now: CFTimeInterval) {
        guard let table else {
            return
        }
        let reach = self.reach(at: now)
        var remaining: CFTimeInterval = glide.map { $0.begin + $0.duration - now } ?? 0
        for (_, row) in rowGlides {
            remaining = max(remaining, row.glide.begin + row.glide.duration - now)
        }
        for (_, content) in applied {
            for (_, glide) in content.glides {
                remaining = max(remaining, glide.begin + ContentGlide.duration - now)
            }
        }
        guard reach >= 1, remaining > 0 else {
            return
        }
        let range = table.visibleRows(ceil(reach))
        if range.location != NSNotFound, range.length > 0 {
            table.preserveRowsDuringPresentationTransition(rows: range, duration: remaining + 0.05)
        }
        for id in rowGlides.keys {
            attachSpring(id, layer: table.item(stableId: id)?.view?.layer, at: now)
        }
        for (id, content) in applied {
            let layer = table.item(stableId: id)?.view?.layer
            if content.layer !== layer {
                applyContents(id, layer: layer, desired: content.glides, at: now)
            }
        }
    }

    private func scrollToBottom() {
        guard let table else {
            return
        }
        let clip = table.clipView
        let y: CGFloat = clip.isFlipped ? max(0, table.documentSize.height - clip.bounds.height) : 0
        if clip.isOutOfBounds {
            return
        }
        if abs(clip.bounds.minY - y) >= 0.5 {
            clip.updateBounds(to: NSMakePoint(0, y), cancel: true)
        }
    }

    private func pin(by delta: CGFloat) {
        guard let table else {
            return
        }
        let clip = table.clipView
        let current = clip.bounds.minY
        let maximum = max(0, table.documentSize.height - clip.bounds.height)
        if clip.isOutOfBounds {
            return
        }
        let y = min(max(current + (clip.isFlipped ? -delta : delta), 0), maximum)
        if abs(y - current) >= 0.25 {
            clip.updateBounds(to: NSMakePoint(0, y), cancel: true)
        }
    }

    private func set(_ target: CGFloat) {
        guard abs(target - space) >= 0.5, let table else {
            return
        }
        space = target
        apply(target)
        guard let spacer = table.item(stableId: spacerId), let index = table.index(of: spacer) else {
            return
        }
        performing += 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        table.noteHeightOfRow(index, false)
        CATransaction.commit()
        performing -= 1
    }
}
