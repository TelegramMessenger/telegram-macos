import Cocoa
import LoomCore
import LoomUI

final class ChatListFolderDropSurface {
    struct Policy {
        let isFrozen: () -> Bool
        let canScroll: (NSDraggingInfo) -> Bool
        let revision: (NSDraggingInfo) -> Int
        let validate: (NSDraggingInfo, Int32) -> NSDragOperation
        let perform: (NSDraggingInfo, Int32, @escaping () -> NSView?, @escaping (Bool) -> Void) -> Bool
        let backdropColor: () -> CGColor
        let maskColor: () -> NSColor
    }

    private let policy: Policy
    private weak var scrollView: NSView?
    private let viewportFrame: () -> NSRect
    private let scroll: (NSPoint) -> Bool
    private let wantsScroll: (NSPoint) -> Bool
    private let synchronize: () -> Void
    private let surfaces: ChatListFolderLoomTargets
    private let horizontal: Bool
    private let target: (NSPoint) -> (Int32, NSView)?
    private let visibleTargets: () -> [(Int32, NSView, [NSView])]
    private let appearance: (NSView) -> ChatListFolderDropAppearance?
    private var autoscrollTimer: Foundation.Timer?
    private var highlightTimer: Foundation.Timer?
    private var sender: NSDraggingInfo?
    private struct UpdateKey: Equatable {
        let point: NSPoint
        let layout: UInt64
        let revision: Int
    }
    private var lastUpdate: (key: UpdateKey, result: NSDragOperation)?
    private var layoutGeneration: UInt64 = 0
    private var feedback: [ObjectIdentifier: ChatListFolderDropFeedback] = [:]
    private var impact: ChatListFolderDropFeedback?
    private var impactTimer: Foundation.Timer?
    private var releaseTimer: Foundation.Timer?
    private var landing = false
    private var presentationHost: NSView?
    private var highlight: ChatListFolderDropHighlight?
    private let selectionFrame: () -> (Int32, NSRect)?
    private var generation: UInt64 = 0

    init(policy: Policy, view: LoomView, scrollId: String, horizontal: Bool, targets: @escaping () -> [(Int32, String, [String])], appearance: @escaping (String, () -> [CGImage?]) -> ChatListFolderDropAppearance? = { _, _ in nil }, selectionFrame: @escaping () -> (Int32, NSRect)? = { nil }) {
        self.policy = policy
        self.scrollView = view
        self.horizontal = horizontal
        let viewport = ChatListFolderLoomViewport(view: view, scrollId: scrollId)
        let surfaces = ChatListFolderLoomTargets(view: view)
        self.surfaces = surfaces
        self.viewportFrame = { viewport.frame }
        self.scroll = { viewport.scroll(at: $0, horizontal: horizontal) }
        self.wantsScroll = { viewport.wantsScroll(at: $0, horizontal: horizontal) }
        self.synchronize = { surfaces.update(targets().map { ($0.1, $0.2) }) }
        self.target = { [weak view] point in
            guard let view, !view.isReordering, !view.isRevealActive else { return nil }
            surfaces.update(targets().map { ($0.1, $0.2) })
            let local = view.convert(point, from: nil)
            guard viewport.frame.contains(local) else { return nil }
            for (filter, id, _) in targets() {
                if let row = surfaces.row(id), row.frame.contains(local) { return (filter, row) }
            }
            return nil
        }
        self.visibleTargets = { [weak view] in
            guard let view, !view.isReordering, !view.isRevealActive else { return [] }
            surfaces.update(targets().map { ($0.1, $0.2) })
            return targets().compactMap { filter, id, _ in
                guard let row = surfaces.row(id), let contents = surfaces.contents(id), row.frame.intersects(viewport.frame) else { return nil }
                return (filter, row, contents)
            }
        }
        self.appearance = { row in
            guard let id = surfaces.id(for: row), let contents = surfaces.contents(id) else { return nil }
            return appearance(id, { contents.map { ($0 as? ChatListFolderLoomSurfaceView)?.surface.snapshot() } })
        }
        self.selectionFrame = selectionFrame
        let previousUpdate = view.onUpdate
        view.onUpdate = { [weak self] metrics in
            previousUpdate?(metrics)
            self?.validateSurfaces()
        }
    }

    private func validateSurfaces() {
        layoutGeneration &+= 1
        guard !feedback.isEmpty || impact != nil else { return }
        CATransaction.begin()
        defer { CATransaction.commit() }
        synchronize()
        let following = sender != nil
        for id in Array(feedback.keys) {
            guard let value = feedback[id] else { continue }
            if let view = value.view, let contents = currentContents(view: view, filterId: value.filterId), value.matches(filterId: value.filterId, contents: contents), value.matchesAppearance(appearance(view)), following || value.geometryMatches { continue }
            feedback.removeValue(forKey: id)?.remove()
        }
        if let impact, impact.view.flatMap({ currentContents(view: $0, filterId: impact.filterId) }) == nil { clearImpact() }
    }

    public func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        CATransaction.begin()
        defer { CATransaction.commit() }
        guard let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, policy.canScroll(sender), viewportFrame().contains(scrollView.convert(sender.draggingLocation, from: nil)) else {
            exit()
            return []
        }
        if self.sender == nil {
            generation &+= 1
            releaseTimer?.invalidate()
            releaseTimer = nil
            if landing { clearFeedback() }
            landing = false
            clearImpact()
            lastUpdate = nil
        }
        self.sender = sender
        updateAutoscroll(scrollView.convert(sender.draggingLocation, from: nil))
        return updateTarget(sender.draggingLocation, sender: sender)
    }

    private func updateAutoscroll(_ local: NSPoint) {
        guard wantsScroll(local) else {
            autoscrollTimer?.invalidate()
            autoscrollTimer = nil
            return
        }
        guard autoscrollTimer == nil else { return }
        let timer = Foundation.Timer(timeInterval: 1.0 / 60.0, repeats: true, block: { [weak self] _ in
            self?.tick()
        })
        autoscrollTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updateTarget(_ point: NSPoint, sender: NSDraggingInfo, force: Bool = false) -> NSDragOperation {
        let key = UpdateKey(point: point, layout: layoutGeneration, revision: policy.revision(sender))
        if !force, let lastUpdate, lastUpdate.key == key {
            return lastUpdate.result
        }
        let result = resolveTarget(point, sender: sender)
        lastUpdate = (key, result)
        if let highlight, highlight.isDeferred {
            scheduleHighlightRetry(after: highlight.remaining)
        }
        return result
    }

    private func scheduleHighlightRetry(after delay: TimeInterval) {
        guard highlightTimer == nil else { return }
        let timer = Foundation.Timer(timeInterval: max(1.0 / 60.0, delay), repeats: false, block: { [weak self] _ in
            guard let self else { return }
            self.highlightTimer = nil
            guard let sender = self.sender, let point = self.lastUpdate?.key.point else { return }
            CATransaction.begin()
            _ = self.updateTarget(point, sender: sender, force: true)
            CATransaction.commit()
        })
        highlightTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func resolveTarget(_ point: NSPoint, sender: NSDraggingInfo) -> NSDragOperation {
        guard let scrollView else { return [] }
        let resolved = target(point)
        if !horizontal, let row = resolved?.1, appearance(row) == nil {
            clearFeedback()
            return []
        }
        let selected = resolved.flatMap { filter, view in
            policy.validate(sender, filter).isEmpty ? nil : view
        }
        let hovered = resolved?.1
        let reducedMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if reducedMotion {
            if presentationHost != nil { clearFeedback() }
            var retained = Set<ObjectIdentifier>()
            for (filter, view, contents) in visibleTargets() where view.window != nil && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty {
                let appearance = self.appearance(view)
                guard appearance != nil || view === selected else { continue }
                let id = ObjectIdentifier(view)
                let filterId = filter
                if feedback[id]?.matches(filterId: filterId, contents: contents) != true || feedback[id]?.matchesAppearance(appearance) != true {
                    feedback[id]?.remove()
                    feedback[id] = ChatListFolderDropFeedback(filterId: filterId, view: view, contents: contents, backdropColor: policy.backdropColor(), horizontal: horizontal, appearance: appearance)
                }
                feedback[id]?.update(scale: 1, selected: view === selected, accented: hovered == nil ? appearance?.selected : view === selected, neutralHover: view === hovered && selected == nil)
                retained.insert(id)
            }
            for id in Array(feedback.keys) where !retained.contains(id) {
                feedback.removeValue(forKey: id)?.remove()
            }
            return selected == nil ? [] : .copy
        }
        if presentationHost == nil {
            clearFeedback()
            let host = ChatListFolderDropOverlayView(frame: viewportFrame())
            host.wantsLayer = true
            host.layer?.masksToBounds = true
            host.setAccessibilityElement(false)
            scrollView.addSubview(host, positioned: .above, relativeTo: nil)
            presentationHost = host
        }
        guard let presentationHost else { return [] }
        presentationHost.frame = viewportFrame()
        let point = presentationHost.convert(point, from: nil)
        let targets = visibleTargets().filter { $0.1.window != nil && !$0.1.isHiddenOrHasHiddenAncestor && !$0.1.visibleRect.isEmpty }
        if highlight == nil, targets.contains(where: { appearance($0.1) != nil }) {
            highlight = ChatListFolderDropHighlight(host: presentationHost, maskColor: policy.maskColor())
        }
        highlight?.resize(presentationHost.bounds)
        let frames = targets.map { $0.1.convert($0.1.bounds, to: presentationHost) }
        var scales: [CGFloat] = []
        var growth: [CGFloat] = []
        for (index, entry) in targets.enumerated() {
            let (_, _, contents) = entry
            let rect = frames[index]
            let length = horizontal ? rect.width : rect.height
            let distance = horizontal ? point.x - rect.midX : point.y - rect.midY
            var scale = chatListFolderDropMagnification(distance: distance, length: length, horizontal: horizontal)
            let contentRect = contents.reduce(NSRect.null) { $0.union($1.convert($1.bounds, to: presentationHost)) }
            if let primary = contents.first, !contentRect.isEmpty {
                let primaryRect = primary.convert(primary.bounds, to: presentationHost)
                let viewport = presentationHost.bounds.insetBy(dx: 2, dy: 2)
                if horizontal {
                    scale = chatListFolderDropFittedScale(scale, content: contentRect, bounds: rect.insetBy(dx: 2, dy: 2))
                    scale = max(1, min(scale, (contentRect.maxY - viewport.minY) / max(1, contentRect.height)))
                } else {
                    scale = max(1, min(scale, (primaryRect.maxX - viewport.minX) / max(1, primaryRect.width)))
                }
                growth.append((horizontal ? contentRect.width : primaryRect.height) * (scale - 1))
            } else {
                scale = 1
                growth.append(0)
            }
            scales.append(scale)
        }
        let contentFrames = targets.map { entry in entry.2.reduce(NSRect.null) { $0.union($1.convert($1.bounds, to: presentationHost)) } }
        let viewport = presentationHost.bounds.insetBy(dx: 2, dy: 2)
        func fits(_ strength: CGFloat) -> Bool {
            let growth = growth.map { $0 * strength }
            let offsets = chatListFolderDropOffsets(frames: frames, growth: growth, position: horizontal ? point.x : point.y, horizontal: horizontal, contents: contentFrames)
            for (index, entry) in targets.enumerated() {
                guard entry.1 === hovered, let primary = entry.2.first else { continue }
                let content = contentFrames[index]
                guard viewport.contains(content) else { continue }
                let originalMin = horizontal ? content.minX : content.minY
                let originalMax = horizontal ? content.maxX : content.maxY
                let extra = horizontal ? 0 : max(0, primary.convert(primary.bounds, to: presentationHost).minY - content.minY) * (scales[index] - 1) * strength
                let lower = horizontal ? viewport.minX : viewport.minY
                let upper = horizontal ? viewport.maxX : viewport.maxY
                if originalMin + offsets[index] - growth[index] / 2 - extra < lower || originalMax + offsets[index] + growth[index] / 2 > upper {
                    return false
                }
            }
            return true
        }
        if !fits(1) {
            var lower: CGFloat = 0
            var upper: CGFloat = 1
            for _ in 0..<10 {
                let middle = (lower + upper) / 2
                if fits(middle) { lower = middle } else { upper = middle }
            }
            for index in growth.indices {
                growth[index] *= lower
                scales[index] = 1 + (scales[index] - 1) * lower
            }
        }
        let offsets = chatListFolderDropOffsets(frames: frames, growth: growth, position: horizontal ? point.x : point.y, horizontal: horizontal, contents: contentFrames)
        let displayFrames = targets.enumerated().map { index, entry in
            chatListFolderDropContentFrames(entry.2.map { $0.convert($0.bounds, to: presentationHost) }, scale: scales[index], offset: offsets[index], horizontal: horizontal).filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }
        }
        var retained = Set<ObjectIdentifier>()
        for (index, entry) in targets.enumerated() {
            let (filter, view, contents) = entry
            let id = ObjectIdentifier(view)
            let filterId = filter
            let appearance = self.appearance(view)
            if feedback[id]?.matches(filterId: filterId, contents: contents) != true || feedback[id]?.matchesAppearance(appearance) != true {
                feedback[id]?.remove()
                feedback[id] = ChatListFolderDropFeedback(filterId: filterId, view: view, contents: contents, backdropColor: policy.backdropColor(), host: presentationHost, horizontal: horizontal, appearance: appearance, highlight: highlight)
            }
            feedback[id]?.refreshGeometry()
            let backdrop = chatListFolderDropBackdropFrame(content: displayFrames[index], bounds: viewport, neighbors: displayFrames.enumerated().compactMap { $0.offset == index ? nil : $0.element }, horizontal: horizontal)
            feedback[id]?.update(scale: scales[index], selected: view === selected, offset: offsets[index], backdrop: backdrop, accented: view === selected, neutralHover: view === hovered && selected == nil)
            retained.insert(id)
        }
        for id in Array(feedback.keys) where !retained.contains(id) {
            feedback.removeValue(forKey: id)?.remove()
        }
        if let highlight {
            if let original = feedback.values.first(where: { $0.isSelection }) {
                highlight.seed(original.originalHighlightFrame, filterId: original.filterId)
            } else if let (filterId, frame) = selectionFrame() {
                highlight.seed(presentationHost.convert(frame, from: nil), filterId: filterId)
            }
            if let hovered, let destination = feedback[ObjectIdentifier(hovered)] {
                highlight.move(to: destination.highlightFrame, filterId: destination.filterId, neutral: selected == nil)
            }
        }
        return selected == nil ? [] : .copy
    }

    private func clearFeedback() {
        lastUpdate = nil
        highlightTimer?.invalidate()
        highlightTimer = nil
        for value in feedback.values { value.remove() }
        feedback.removeAll()
        highlight?.remove()
        highlight = nil
        presentationHost?.removeFromSuperview()
        presentationHost = nil
    }

    private func releaseFeedback() {
        releaseTimer?.invalidate()
        landing = false
        for value in feedback.values {
            let selected = value.view.flatMap { appearance($0)?.selected }
            value.update(scale: 1, selected: false, accented: selected)
        }
        if let highlight {
            if let original = feedback.values.first(where: { $0.isSelection }) {
                highlight.move(to: original.highlightFrame, filterId: original.filterId, neutral: false, settling: true)
            } else if let (filterId, frame) = selectionFrame(), let presentationHost {
                highlight.move(to: presentationHost.convert(frame, from: nil), filterId: filterId, neutral: false, settling: true)
            }
        }
        let duration = highlight.map { max(0.16, $0.remaining + 0.02) } ?? (feedback.values.contains(where: { $0.transfersAccent }) ? chatListFolderDropAccentDuration + 0.02 : 0.16)
        let timer = Foundation.Timer(timeInterval: duration, repeats: false, block: { [weak self] _ in
            guard let self else { return }
            CATransaction.begin()
            self.releaseTimer = nil
            self.clearFeedback()
            if self.sender == nil && self.impact == nil { self.surfaces.clear() }
            CATransaction.commit()
        })
        releaseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func tick() {
        CATransaction.begin()
        defer { CATransaction.commit() }
        guard let sender, let scrollView, let window = scrollView.window, !scrollView.isHiddenOrHasHiddenAncestor, policy.canScroll(sender), NSEvent.pressedMouseButtons & 1 != 0 else {
            exit()
            return
        }
        let point = window.mouseLocationOutsideOfEventStream
        let local = scrollView.convert(point, from: nil)
        guard viewportFrame().contains(local) else {
            exit()
            return
        }
        guard scroll(local) else {
            autoscrollTimer?.invalidate()
            autoscrollTimer = nil
            return
        }
        layoutGeneration &+= 1
        synchronize()
        _ = updateTarget(point, sender: sender)
    }

    private func currentContents(view: NSView, filterId: Int32) -> [NSView]? {
        synchronize()
        guard !policy.isFrozen(), let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, view.window === scrollView.window, !view.isHiddenOrHasHiddenAncestor, !view.visibleRect.isEmpty else { return nil }
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        guard viewportFrame().contains(scrollView.convert(point, from: nil)), let (current, currentView) = target(point), currentView === view, current == filterId else { return nil }
        return visibleTargets().first(where: { $0.1 === view && $0.0 == filterId })?.2
    }

    public func perform(_ sender: NSDraggingInfo) -> Bool {
        CATransaction.begin()
        defer { CATransaction.commit() }
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
        highlightTimer?.invalidate()
        highlightTimer = nil
        lastUpdate = nil
        self.sender = nil
        guard let scrollView, !scrollView.isHiddenOrHasHiddenAncestor, viewportFrame().contains(scrollView.convert(sender.draggingLocation, from: nil)), let (filter, view) = target(sender.draggingLocation) else {
            exit()
            return false
        }
        guard horizontal || appearance(view) != nil else {
            exit()
            return false
        }
        generation &+= 1
        let generation = self.generation
        let filterId = filter
        landing = true
        releaseTimer?.invalidate()
        let destination: () -> NSView? = { [weak self, weak view] in
            guard let self, self.generation == generation, let view, let contents = self.currentContents(view: view, filterId: filterId) else { return nil }
            if let feedback = self.feedback[ObjectIdentifier(view)], feedback.matches(filterId: filterId, contents: contents), feedback.geometryMatches {
                return feedback.destination
            }
            return self.horizontal ? view : contents.first
        }
        let accepted = policy.perform(sender, filter, destination, { [weak self, weak view] added in
            guard let self, self.generation == generation, self.sender == nil else { return }
            CATransaction.begin()
            defer { CATransaction.commit() }
            self.releaseFeedback()
            guard added, let view, self.appearance(view) == nil, let contents = self.currentContents(view: view, filterId: filterId) else { return }
            self.clearImpact()
            let impact = ChatListFolderDropFeedback(filterId: filterId, view: view, contents: contents, backdropColor: self.policy.backdropColor())
            self.impact = impact
            impact.impact(horizontal: self.horizontal)
            let timer = Foundation.Timer(timeInterval: 0.34, repeats: false, block: { [weak self] _ in
                CATransaction.begin()
                self?.clearImpact()
                CATransaction.commit()
            })
            self.impactTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        })
        if !accepted {
            landing = false
            exit()
        } else if landing {
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                releaseFeedback()
            } else {
                let timer = Foundation.Timer(timeInterval: 1.5, repeats: false, block: { [weak self] _ in
                    guard let self, self.landing, self.generation == generation else { return }
                    CATransaction.begin()
                    self.releaseFeedback()
                    CATransaction.commit()
                })
                releaseTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        return accepted
    }

    private func clearImpact() {
        impactTimer?.invalidate()
        impactTimer = nil
        impact?.remove()
        impact = nil
    }

    public func exit() {
        CATransaction.begin()
        defer { CATransaction.commit() }
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
        highlightTimer?.invalidate()
        highlightTimer = nil
        lastUpdate = nil
        sender = nil
        if landing, let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, !policy.isFrozen() { return }
        if landing {
            landing = false
            releaseTimer?.invalidate()
            releaseTimer = nil
            clearFeedback()
        }
        if let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, !policy.isFrozen(), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion || feedback.values.contains(where: { $0.transfersAccent }), !feedback.isEmpty {
            if releaseTimer == nil { releaseFeedback() }
        } else {
            releaseTimer?.invalidate()
            releaseTimer = nil
            clearFeedback()
        }
        clearImpact()
        if feedback.isEmpty && !landing { surfaces.clear() }
    }

    deinit {
        autoscrollTimer?.invalidate()
        highlightTimer?.invalidate()
        releaseTimer?.invalidate()
        impactTimer?.invalidate()
        clearFeedback()
        impact?.remove()
    }
}
