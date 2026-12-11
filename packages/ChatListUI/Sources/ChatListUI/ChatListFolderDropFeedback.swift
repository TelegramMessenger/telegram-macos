import Cocoa

func chatListFolderDropMagnification(distance: CGFloat, length: CGFloat, horizontal: Bool) -> CGFloat {
    guard length > 0 else { return 1 }
    let proximity = max(0, 1 - abs(distance) / (length * 2.4))
    return 1 + (horizontal ? 0.10 : 0.70) * proximity * proximity * (3 - 2 * proximity)
}

func chatListFolderDropFittedScale(_ scale: CGFloat, content: NSRect, bounds: NSRect) -> CGFloat {
    guard !content.isEmpty, bounds.contains(content) else { return 1 }
    return max(1, min(scale, bounds.width / content.width, bounds.height / content.height))
}

func chatListFolderDropOffsets(frames: [NSRect], growth: [CGFloat], position: CGFloat, horizontal: Bool, contents: [NSRect] = []) -> [CGFloat] {
    guard frames.count == growth.count else { return Array(repeating: 0, count: frames.count) }
    var offsets = frames.indices.map { index in
        let rect = frames[index]
        let start = horizontal ? rect.minX : rect.minY
        let length = horizontal ? rect.width : rect.height
        let fraction = min(1.5, max(-0.5, (position - start) / max(1, length)))
        return growth[index] * (0.5 - fraction)
    }
    guard contents.count == frames.count, !frames.isEmpty else { return offsets }
    let indices = frames.indices.sorted { horizontal ? frames[$0].midX < frames[$1].midX : frames[$0].midY < frames[$1].midY }
    let pivot = indices.min(by: { abs((horizontal ? frames[$0].midX : frames[$0].midY) - position) < abs((horizontal ? frames[$1].midX : frames[$1].midY) - position) })!
    let pivotIndex = indices.firstIndex(of: pivot)!
    func lower(_ index: Int) -> CGFloat { horizontal ? contents[index].minX : contents[index].minY }
    func upper(_ index: Int) -> CGFloat { horizontal ? contents[index].maxX : contents[index].maxY }
    if pivotIndex + 1 < indices.count {
        for step in (pivotIndex + 1)..<indices.count {
            let index = indices[step], previous = indices[step - 1]
            guard !contents[index].isEmpty, !contents[previous].isEmpty else { continue }
            let gap = min(4, max(0, lower(index) - upper(previous)))
            offsets[index] = max(offsets[index], offsets[previous] + upper(previous) - lower(index) + (growth[previous] + growth[index]) / 2 + gap)
        }
    }
    if pivotIndex > 0 {
        for step in stride(from: pivotIndex - 1, through: 0, by: -1) {
            let index = indices[step], next = indices[step + 1]
            guard !contents[index].isEmpty, !contents[next].isEmpty else { continue }
            let gap = min(4, max(0, lower(next) - upper(index)))
            offsets[index] = min(offsets[index], offsets[next] + lower(next) - upper(index) - (growth[next] + growth[index]) / 2 - gap)
        }
    }
    return offsets
}

func chatListFolderDropContentFrames(_ frames: [NSRect], scale: CGFloat, offset: CGFloat, horizontal: Bool) -> [NSRect] {
    guard let primary = frames.first else { return [] }
    let content = frames.reduce(NSRect.null) { $0.union($1) }
    let growth = (horizontal ? content.width : primary.height) * (scale - 1)
    return frames.enumerated().map { index, rect in
        if horizontal {
            return NSRect(x: content.midX + (rect.minX - content.midX) * scale + offset, y: content.maxY + (rect.minY - content.maxY) * scale, width: rect.width * scale, height: rect.height * scale)
        } else if index < 2 {
            return NSRect(x: primary.maxX + (rect.minX - primary.maxX) * scale, y: primary.minY + (rect.minY - primary.minY) * scale + offset - growth / 2, width: rect.width * scale, height: rect.height * scale)
        } else {
            return rect.offsetBy(dx: 0, dy: offset + growth / 2)
        }
    }
}

func chatListFolderDropBackdropFrame(content: NSRect, bounds: NSRect, neighbors: [NSRect], horizontal: Bool) -> NSRect {
    guard !content.isEmpty, !bounds.isEmpty else { return .zero }
    var lower = horizontal ? bounds.minX : bounds.minY
    var upper = horizontal ? bounds.maxX : bounds.maxY
    let start = horizontal ? content.minX : content.minY
    let end = horizontal ? content.maxX : content.maxY
    for neighbor in neighbors where !neighbor.isEmpty {
        let first = horizontal ? neighbor.minX : neighbor.minY
        let last = horizontal ? neighbor.maxX : neighbor.maxY
        if last <= start { lower = max(lower, (last + start) / 2) }
        if first >= end { upper = min(upper, (first + end) / 2) }
    }
    let available = horizontal ? NSRect(x: lower, y: bounds.minY, width: max(0, upper - lower), height: bounds.height) : NSRect(x: bounds.minX, y: lower, width: bounds.width, height: max(0, upper - lower))
    let result = content.insetBy(dx: -6, dy: -4).intersection(available)
    return result.isNull ? .zero : result
}

class ChatListFolderDropPlateView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        return nil
    }
}

final class ChatListFolderDropOverlayView: ChatListFolderDropPlateView {
    override var isFlipped: Bool { return true }
}

public typealias ChatListFolderDropAppearance = (identity: AnyObject, selected: Bool, images: () -> [(CGImage?, CGImage?, CGImage?)])

let chatListFolderDropAccentDuration: TimeInterval = 0.7

private func chatListFolderDropAnimateOpacity(_ layer: CALayer, to opacity: Float) {
    let current = (layer.presentation() ?? layer).opacity
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    layer.opacity = opacity
    let animation = CABasicAnimation(keyPath: "opacity")
    animation.fromValue = current
    animation.toValue = opacity
    animation.duration = chatListFolderDropAccentDuration
    animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    layer.add(animation, forKey: "chatFolderDropAccent")
    CATransaction.commit()
}

func chatListFolderDropHighlightDuration(distance: CGFloat) -> TimeInterval {
    let ratio: CGFloat = min(1, max(0, distance) / 560)
    return 0.18 + 0.52 * Double(ratio)
}

final class ChatListFolderDropHighlight {
    let content = CALayer()
    let accent = CALayer()
    let neutral = CALayer()
    let band = CAGradientLayer()
    private var targetId: Int32?
    private var deadline: TimeInterval = 0
    private var initialized = false
    private var neutralTarget = false
    private var startFrame = NSRect.zero
    private var endFrame = NSRect.zero
    private var startTime: TimeInterval = 0
    private var duration: TimeInterval = 0
    private(set) var isDeferred = false

    init(host: NSView, maskColor: NSColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.frame = host.bounds
        content.zPosition = 1
        accent.frame = host.bounds
        neutral.frame = host.bounds
        neutral.opacity = 0
        content.addSublayer(accent)
        content.addSublayer(neutral)
        band.startPoint = NSPoint(x: 0.5, y: 0)
        band.endPoint = NSPoint(x: 0.5, y: 1)
        band.colors = [maskColor.withAlphaComponent(0).cgColor, maskColor.cgColor, maskColor.cgColor, maskColor.withAlphaComponent(0).cgColor]
        band.locations = [0, 0.04, 0.96, 1]
        content.mask = band
        host.layer?.addSublayer(content)
        CATransaction.commit()
    }

    var visibleFrame: NSRect {
        guard duration > 0 else { return endFrame }
        if let current = band.presentation(), !current.frame.isEmpty {
            return current.frame
        }
        let progress = min(1, max(0, (CACurrentMediaTime() - startTime) / duration))
        let value = CGFloat(progress * progress * (3 - 2 * progress))
        return NSRect(x: startFrame.minX + (endFrame.minX - startFrame.minX) * value, y: startFrame.minY + (endFrame.minY - startFrame.minY) * value, width: startFrame.width + (endFrame.width - startFrame.width) * value, height: startFrame.height + (endFrame.height - startFrame.height) * value)
    }

    var remaining: TimeInterval {
        return max(0, deadline - CACurrentMediaTime())
    }

    func resize(_ bounds: NSRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.frame = bounds
        accent.frame = bounds
        neutral.frame = bounds
        CATransaction.commit()
    }

    func seed(_ frame: NSRect, filterId: Int32) {
        guard !initialized, !frame.isEmpty else { return }
        let frame = NSRect(x: 0, y: frame.minY, width: content.bounds.width, height: frame.height)
        initialized = true
        targetId = filterId
        startFrame = frame
        endFrame = frame
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.frame = frame
        CATransaction.commit()
    }

    func move(to frame: NSRect, filterId: Int32, neutral: Bool, settling: Bool = false) {
        guard initialized, !frame.isEmpty else { return }
        let frame = NSRect(x: 0, y: frame.minY, width: content.bounds.width, height: frame.height)
        if neutralTarget != neutral {
            neutralTarget = neutral
            for (layer, opacity) in [(accent, neutral ? Float(0) : 1), (self.neutral, neutral ? Float(1) : 0)] {
                let current = (layer.presentation() ?? layer).opacity
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.opacity = opacity
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = current
                fade.toValue = opacity
                fade.duration = 0.12
                layer.add(fade, forKey: "chatFolderDropTone")
                CATransaction.commit()
            }
        }
        guard targetId != filterId || endFrame != frame else {
            isDeferred = false
            return
        }
        let now = CACurrentMediaTime()
        let changedTarget = targetId != filterId
        guard changedTarget || settling || now >= deadline else {
            isDeferred = true
            return
        }
        isDeferred = false
        let current = visibleFrame
        duration = changedTarget ? chatListFolderDropHighlightDuration(distance: abs(frame.midY - current.midY)) : 0.14
        targetId = filterId
        startFrame = current
        endFrame = frame
        startTime = now
        deadline = now + duration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.frame = frame
        let positions = CAKeyframeAnimation(keyPath: "position")
        let bounds = CAKeyframeAnimation(keyPath: "bounds")
        positions.values = (0...30).map { index -> NSValue in
            let progress = CGFloat(index) / 30
            let value = progress * progress * (3 - 2 * progress)
            return NSValue(point: NSPoint(x: current.midX + (frame.midX - current.midX) * value, y: current.midY + (frame.midY - current.midY) * value))
        }
        bounds.values = (0...30).map { index -> NSValue in
            let progress = CGFloat(index) / 30
            let value = progress * progress * (3 - 2 * progress)
            return NSValue(rect: NSRect(x: 0, y: 0, width: current.width + (frame.width - current.width) * value, height: current.height + (frame.height - current.height) * value))
        }
        let group = CAAnimationGroup()
        group.animations = [positions, bounds]
        group.duration = duration
        band.add(group, forKey: "chatFolderDropTravel")
        CATransaction.commit()
    }

    func remove() {
        band.removeAllAnimations()
        accent.removeAllAnimations()
        neutral.removeAllAnimations()
        content.removeFromSuperlayer()
    }
}

final class ChatListFolderDropFeedback {
    let filterId: Int32
    weak var view: NSView?
    let contents: [NSView]
    private let plate = CALayer()
    private let overlay = ChatListFolderDropPlateView(frame: .zero)
    private weak var host: NSView?
    private let horizontal: Bool
    private let backdropColor: CGColor
    private var replicas: [NSView] = []
    private var idleLayers: [Int: CALayer] = [:]
    private var accentLayers: [Int: CALayer] = [:]
    private var hoverLayers: [Int: CALayer] = [:]
    private let appearance: ChatListFolderDropAppearance?
    private weak var highlight: ChatListFolderDropHighlight?
    private var accented: Bool
    private var neutralHover = false
    private var selected = false
    private var frames: [NSRect] = []
    private var originalFrames: [NSRect] = []
    private let animationKey = "chatFolderDrop"
    private var hiddenSurfaces: [ChatListFolderLoomSurface] = []
    private var removed = false

    init(filterId: Int32, view: NSView, contents: [NSView], backdropColor: CGColor, host: NSView? = nil, horizontal: Bool = false, appearance: ChatListFolderDropAppearance? = nil, highlight: ChatListFolderDropHighlight? = nil) {
        self.filterId = filterId
        self.view = view
        self.contents = contents
        self.host = host
        self.horizontal = horizontal
        self.backdropColor = backdropColor
        self.appearance = appearance
        self.highlight = highlight
        self.accented = appearance?.selected ?? false
        overlay.wantsLayer = true
        overlay.setAccessibilityElement(false)
        plate.opacity = 0
        if appearance == nil {
            if let host {
                plate.zPosition = -1
                host.layer?.addSublayer(plate)
            } else {
                overlay.layer = plate
                view.addSubview(overlay, positioned: .above, relativeTo: nil)
            }
        }
        if host != nil || appearance != nil {
            let host = host ?? view
            let images = appearance?.images() ?? []
            originalFrames = contents.map { $0.convert($0.bounds, to: host) }
            for (index, content) in contents.enumerated() {
                let replica = ChatListFolderDropPlateView(frame: content.convert(content.bounds, to: host))
                replica.wantsLayer = true
                replica.setAccessibilityElement(false)
                if index < images.count, images[index].0 !== images[index].1 {
                    let idle = CALayer()
                    idle.contents = images[index].0
                    idle.contentsGravity = .resize
                    idle.frame = replica.bounds
                    idle.opacity = highlight == nil && accented ? 0 : 1
                    replica.layer?.addSublayer(idle)
                    idleLayers[index] = idle
                    let accent = CALayer()
                    accent.contents = images[index].1
                    accent.contentsGravity = .resize
                    accent.frame = highlight == nil ? replica.bounds : replica.frame
                    accent.opacity = highlight != nil || accented ? 1 : 0
                    if let highlight {
                        highlight.accent.addSublayer(accent)
                    } else {
                        replica.layer?.addSublayer(accent)
                    }
                    accentLayers[index] = accent
                    if highlight != nil || images[index].2 !== images[index].0 {
                        let hover = CALayer()
                        hover.contents = images[index].2
                        hover.contentsGravity = .resize
                        hover.frame = highlight == nil ? replica.bounds : replica.frame
                        hover.opacity = highlight == nil ? 0 : 1
                        if let highlight {
                            highlight.neutral.addSublayer(hover)
                        } else {
                            replica.layer?.addSublayer(hover)
                        }
                        hoverLayers[index] = hover
                    }
                } else if index < images.count {
                    replica.layer?.contents = images[index].0
                } else if let content = content as? ChatListFolderLoomSurfaceView {
                    replica.layer?.contents = content.surface.snapshot()
                }
                replica.layer?.contentsGravity = .resize
                replica.layer?.opacity = Float(content.alphaValue)
                host.addSubview(replica, positioned: .above, relativeTo: nil)
                replicas.append(replica)
                if let content = content as? ChatListFolderLoomSurfaceView {
                    content.surface.hide()
                    hiddenSurfaces.append(content.surface)
                }
            }
        }
    }

    func matches(filterId: Int32, contents: [NSView]) -> Bool {
        return self.filterId == filterId && self.contents.count == contents.count && zip(self.contents, contents).allSatisfy { $0 === $1 }
    }

    var transfersAccent: Bool {
        return appearance != nil
    }

    func matchesAppearance(_ appearance: ChatListFolderDropAppearance?) -> Bool {
        return self.appearance?.identity === appearance?.identity
    }

    private func updateAccent(_ accented: Bool, neutralHover: Bool) {
        guard self.accented != accented || self.neutralHover != neutralHover else { return }
        self.accented = accented
        self.neutralHover = neutralHover
        var layers: [(CALayer, Float)] = []
        for (index, idle) in idleLayers {
            layers.append((idle, accented || (neutralHover && hoverLayers[index] != nil) ? 0 : 1))
        }
        layers += accentLayers.values.map { ($0, accented ? Float(1) : 0) }
        layers += hoverLayers.values.map { ($0, neutralHover && !accented ? Float(1) : 0) }
        for (layer, target) in layers {
            chatListFolderDropAnimateOpacity(layer, to: target)
        }
    }

    var destination: NSView? {
        return horizontal ? view : replicas.first ?? contents.first
    }

    var isSelection: Bool {
        return appearance?.selected ?? false
    }

    var highlightFrame: NSRect {
        return replicas.filter { !$0.bounds.isEmpty }.reduce(NSRect.null) { $0.union($1.frame) }.insetBy(dx: -4, dy: -3)
    }

    var originalHighlightFrame: NSRect {
        return originalFrames.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }.insetBy(dx: -4, dy: -3)
    }

    var geometryMatches: Bool {
        guard let host else { return true }
        return originalFrames == contents.map { $0.convert($0.bounds, to: host) }
    }

    func refreshGeometry() {
        guard let host else { return }
        originalFrames = contents.map { $0.convert($0.bounds, to: host) }
    }

    func update(scale: CGFloat, selected: Bool, offset: CGFloat = 0, backdrop: NSRect? = nil, accented: Bool? = nil, neutralHover: Bool = false) {
        guard let view else { return }
        let coordinateView = host ?? view
        let contentFrames = contents.map { $0.convert($0.bounds, to: coordinateView) }
        let next = chatListFolderDropContentFrames(contentFrames, scale: scale, offset: offset, horizontal: horizontal)
        if let appearance {
            if highlight == nil {
                updateAccent(accented ?? appearance.selected, neutralHover: neutralHover)
            }
        } else {
            updateBackdrop(contentFrames: contentFrames, next: next, coordinateView: coordinateView, selected: selected, backdrop: backdrop)
        }
        guard replicas.count == contents.count, next != frames else { return }
        frames = next
        for (index, frame) in next.enumerated() {
            let replica = replicas[index]
            guard let layer = replica.layer else { continue }
            let current = layer.presentation() ?? layer
            let position = current.position
            let bounds = current.bounds
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            replica.frame = frame
            layer.removeAnimation(forKey: animationKey)
            if let idle = idleLayers[index], let accent = accentLayers[index] {
                for child in [idle, accent, hoverLayers[index]].compactMap({ $0 }) {
                    let current = child.presentation() ?? child
                    let position = current.position
                    let bounds = current.bounds
                    child.frame = highlight != nil && child !== idle ? frame : replica.bounds
                    child.removeAnimation(forKey: animationKey)
                    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                        let movement = CABasicAnimation(keyPath: "position")
                        movement.fromValue = NSValue(point: position)
                        movement.toValue = NSValue(point: child.position)
                        let resize = CABasicAnimation(keyPath: "bounds")
                        resize.fromValue = NSValue(rect: bounds)
                        resize.toValue = NSValue(rect: child.bounds)
                        let group = CAAnimationGroup()
                        group.animations = [movement, resize]
                        group.duration = 0.14
                        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        child.add(group, forKey: animationKey)
                    }
                }
            }
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let movement = CABasicAnimation(keyPath: "position")
                movement.fromValue = NSValue(point: position)
                movement.toValue = NSValue(point: layer.position)
                let resize = CABasicAnimation(keyPath: "bounds")
                resize.fromValue = NSValue(rect: bounds)
                resize.toValue = NSValue(rect: layer.bounds)
                let group = CAAnimationGroup()
                group.animations = [movement, resize]
                group.duration = 0.14
                group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.add(group, forKey: animationKey)
            }
            CATransaction.commit()
        }
    }

    private func updateBackdrop(contentFrames: [NSRect], next: [NSRect], coordinateView: NSView, selected: Bool, backdrop: NSRect?) {
        let content = next.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }
        let plateFrame = backdrop ?? chatListFolderDropBackdropFrame(content: content, bounds: coordinateView.bounds.insetBy(dx: 2, dy: 2), neighbors: [], horizontal: horizontal)
        if plate.frame.isEmpty, host != nil {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            plate.frame = chatListFolderDropBackdropFrame(content: contentFrames.filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }, bounds: coordinateView.bounds.insetBy(dx: 2, dy: 2), neighbors: [], horizontal: horizontal)
            CATransaction.commit()
        }
        let current = plate.presentation() ?? plate
        let position = current.position
        let bounds = current.bounds
        let opacity = current.opacity
        let geometryChanged = plate.frame != plateFrame
        let hadGeometry = !plate.frame.isEmpty
        let selectionChanged = self.selected != selected
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if host == nil {
            overlay.frame = plateFrame
        } else {
            plate.frame = plateFrame
        }
        plate.cornerRadius = min(12, plate.bounds.height / 2)
        plate.backgroundColor = backdropColor
        plate.borderWidth = 0
        plate.opacity = selected ? 1 : 0
        if geometryChanged && hadGeometry && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let movement = CABasicAnimation(keyPath: "position")
            movement.fromValue = NSValue(point: position)
            movement.toValue = NSValue(point: plate.position)
            let resize = CABasicAnimation(keyPath: "bounds")
            resize.fromValue = NSValue(rect: bounds)
            resize.toValue = NSValue(rect: plate.bounds)
            let group = CAAnimationGroup()
            group.animations = [movement, resize]
            group.duration = 0.14
            group.timingFunction = CAMediaTimingFunction(name: .easeOut)
            plate.add(group, forKey: "chatFolderDropBackdrop")
        }
        if selectionChanged {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = opacity
            animation.toValue = plate.opacity
            animation.duration = 0.14
            plate.add(animation, forKey: "chatFolderDropPlate")
        }
        CATransaction.commit()
        self.selected = selected
    }

    func impact(horizontal: Bool) {
        update(scale: 1, selected: true)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        plate.opacity = 0
        CATransaction.commit()
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = [0.35, 0.65, 0]
        animation.keyTimes = [0, 0.25, 1]
        animation.duration = 0.34
        plate.add(animation, forKey: "chatFolderDropPlate")
    }

    func remove() {
        guard !removed else { return }
        removed = true
        plate.removeAllAnimations()
        plate.removeFromSuperlayer()
        overlay.removeFromSuperview()
        for surface in hiddenSurfaces { surface.restore() }
        hiddenSurfaces.removeAll()
        for layer in Array(idleLayers.values) + Array(accentLayers.values) + Array(hoverLayers.values) {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        idleLayers.removeAll()
        accentLayers.removeAll()
        hoverLayers.removeAll()
        for replica in replicas {
            replica.layer?.removeAllAnimations()
            replica.removeFromSuperview()
        }
        replicas.removeAll()
    }

    deinit {
        remove()
    }
}
