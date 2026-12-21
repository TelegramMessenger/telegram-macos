import Cocoa
import LoomUI
import PlatformServices

final class ChatListFolderDropSurface {
    struct Policy {
        let isFrozen: () -> Bool
        let canScroll: (NSDraggingInfo) -> Bool
        let revision: (NSDraggingInfo) -> Int
        let validate: (NSDraggingInfo, Int32) -> NSDragOperation
        let perform: (NSDraggingInfo, Int32, @escaping () -> CGRect?, @escaping (Bool) -> Void) -> Bool
    }

    private typealias Target = (filter: Int32, id: String, contents: [String])
    private typealias Snapshot = (targets: [Target], frame: NSRect)

    private let policy: Policy
    private weak var scrollView: NSView?
    private let viewport: ChatListFolderLoomViewport
    private let surfaces: ChatListFolderLoomTargets
    private let readTargets: () -> [Target]
    private let horizontal: Bool
    private let appearance: (ChatListFolderLoomSurface) -> ChatListFolderDropAppearance?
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
    private var presentationOverlay: ChatListFolderDropOverlay?
    private var presentationHost: LoomView? { presentationOverlay?.view }
    private var highlight: ChatListFolderDropHighlight?
    private let selectionFrame: () -> (Int32, NSRect)?
    private var generation: UInt64 = 0

    init(policy: Policy, view: LoomView, scrollId: String, horizontal: Bool, targets: @escaping () -> [(Int32, String, [String])], appearance: @escaping (String, () -> [CGImage?]) -> ChatListFolderDropAppearance? = { _, _ in nil }, selectionFrame: @escaping () -> (Int32, NSRect)? = { nil }) {
        self.policy = policy
        self.scrollView = view
        self.horizontal = horizontal
        self.viewport = ChatListFolderLoomViewport(view: view, scrollId: scrollId)
        let surfaces = ChatListFolderLoomTargets(view: view)
        self.surfaces = surfaces
        self.readTargets = targets
        self.appearance = { row in
            surfaces.id(for: row).flatMap { surfaces.appearance($0, make: appearance) }
        }
        self.selectionFrame = selectionFrame
        let previousUpdate = view.onUpdate
        view.onUpdate = { [weak self] metrics in
            previousUpdate?(metrics)
            self?.validateSurfaces()
        }
    }

    private func synchronize() -> Snapshot {
        let targets = readTargets()
        surfaces.update(targets.map { ($0.id, $0.contents) })
        return (targets, viewport.frame)
    }

    private func target(at point: NSPoint, in snapshot: Snapshot) -> Target? {
        guard let scrollView else { return nil }
        let local = scrollView.convert(point, from: nil)
        guard snapshot.frame.contains(local) else { return nil }
        return snapshot.targets.first { surfaces.row($0.id)?.targetFrame.contains(local) == true }
    }

    private func validateSurfaces() {
        layoutGeneration &+= 1
        guard !feedback.isEmpty || impact != nil else { return }
        CATransaction.begin()
        defer { CATransaction.commit() }
        let snapshot = synchronize()
        let following = sender != nil
        for id in Array(feedback.keys) {
            guard let value = feedback[id] else { continue }
            if let row = value.row, let contents = currentContents(row: row, filterId: value.filterId, in: snapshot), value.matches(filterId: value.filterId, contents: contents), value.matchesAppearance(appearance(row)), following || value.geometryMatches {
                value.followRow()
                continue
            }
            feedback.removeValue(forKey: id)?.remove()
        }
        if let impact {
            if let row = impact.row, currentContents(row: row, filterId: impact.filterId, in: snapshot) != nil {
                impact.followRow()
            } else {
                clearImpact()
            }
        }
    }

    func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        CATransaction.begin()
        defer { CATransaction.commit() }
        guard let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, policy.canScroll(sender), viewport.frame.contains(scrollView.convert(sender.draggingLocation, from: nil)) else {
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
        guard viewport.wantsScroll(at: local, horizontal: horizontal) else {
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
        let snapshot = synchronize()
        let resolved = target(at: point, in: snapshot)
        let hovered = resolved.flatMap { surfaces.row($0.id) }
        if !horizontal, let hovered, appearance(hovered) == nil {
            clearFeedback()
            return []
        }
        let selected = resolved.flatMap { policy.validate(sender, $0.filter).isEmpty ? nil : hovered }
        let frame = snapshot.frame
        let targets = snapshot.targets.compactMap { target in
            surfaces.row(target.id).flatMap { row in
                surfaces.contents(target.id).map { (target.filter, row, $0) }
            }
        }.filter { $0.1.targetFrame.intersects(frame) }
        let reducedMotion = Platform.current.accessibility.reduceMotion
        func updateFeedback(sourceFrames: [[NSRect]]? = nil, geometry: (Int) -> (scale: CGFloat, offset: CGFloat, backdrop: NSRect?)) {
            var retained = Set<ObjectIdentifier>()
            for (index, entry) in targets.enumerated() {
                let (filterId, row, contents) = entry
                let appearance = self.appearance(row)
                if reducedMotion, appearance == nil, row !== selected { continue }
                let id = ObjectIdentifier(row)
                if feedback[id]?.matches(filterId: filterId, contents: contents) != true || feedback[id]?.matchesAppearance(appearance) != true {
                    feedback[id]?.remove()
                    feedback[id] = ChatListFolderDropFeedback(filterId: filterId, row: row, contents: contents, overlay: presentationOverlay, horizontal: horizontal, appearance: appearance, highlight: highlight)
                }
                let layout = geometry(index)
                let accented = reducedMotion && hovered == nil ? appearance?.selected : row === selected
                feedback[id]?.update(scale: layout.scale, selected: row === selected, offset: layout.offset, sourceFrames: sourceFrames?[index], backdrop: layout.backdrop, accented: accented, neutralHover: row === hovered && selected == nil)
                retained.insert(id)
            }
            for id in Array(feedback.keys) where !retained.contains(id) {
                feedback.removeValue(forKey: id)?.remove()
            }
        }
        if reducedMotion {
            if presentationHost != nil { clearFeedback() }
            updateFeedback { _ in (1, 0, nil) }
            return selected == nil ? [] : .copy
        }
        if presentationOverlay == nil {
            clearFeedback()
            let overlay = ChatListFolderDropOverlay(frame: frame, theme: (scrollView as? LoomView)?.theme ?? .light)
            overlay.view.wantsLayer = true
            overlay.view.layer?.masksToBounds = true
            scrollView.addSubview(overlay.view, positioned: .above, relativeTo: nil)
            presentationOverlay = overlay
        }
        guard let presentationOverlay, let presentationHost else { return [] }
        presentationHost.frame.origin = frame.origin
        presentationOverlay.resize(frame)
        let point = presentationHost.convert(point, from: nil)
        if highlight == nil, targets.contains(where: { appearance($0.1) != nil }) {
            highlight = ChatListFolderDropHighlight(overlay: presentationOverlay)
        }
        let frames = targets.map { presentationHost.convert($0.1.targetFrame, from: scrollView) }
        let parts = targets.map { entry in entry.2.map { presentationHost.convert($0.targetFrame, from: scrollView) } }
        let contentFrames = parts.map { $0.reduce(NSRect.null) { $0.union($1) } }
        let viewport = presentationHost.bounds.insetBy(dx: 2, dy: 2)
        var scales: [CGFloat] = []
        var growth: [CGFloat] = []
        for index in frames.indices {
            let rect = frames[index]
            let length = horizontal ? rect.width : rect.height
            let distance = horizontal ? point.x - rect.midX : point.y - rect.midY
            var scale = chatListFolderDropMagnification(distance: distance, length: length, horizontal: horizontal)
            let contentRect = contentFrames[index]
            if let primaryRect = parts[index].first, !contentRect.isEmpty {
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
        let hoveredIndex = targets.firstIndex { $0.1 === hovered }
        func fits(_ strength: CGFloat) -> Bool {
            guard let index = hoveredIndex, let primary = parts[index].first, viewport.contains(contentFrames[index]) else { return true }
            let growth = growth.map { $0 * strength }
            let offsets = chatListFolderDropOffsets(frames: frames, growth: growth, position: horizontal ? point.x : point.y, horizontal: horizontal, contents: contentFrames)
            let content = contentFrames[index]
            let originalMin = horizontal ? content.minX : content.minY
            let originalMax = horizontal ? content.maxX : content.maxY
            let extra = horizontal ? 0 : max(0, primary.minY - content.minY) * (scales[index] - 1) * strength
            let lower = horizontal ? viewport.minX : viewport.minY
            let upper = horizontal ? viewport.maxX : viewport.maxY
            return originalMin + offsets[index] - growth[index] / 2 - extra >= lower && originalMax + offsets[index] + growth[index] / 2 <= upper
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
        let displayFrames = parts.enumerated().map { index, frames in
            chatListFolderDropContentFrames(frames, scale: scales[index], offset: offsets[index], horizontal: horizontal).filter { !$0.isEmpty }.reduce(NSRect.null) { $0.union($1) }
        }
        updateFeedback(sourceFrames: parts) { index in
            let backdrop = chatListFolderDropBackdropFrame(content: displayFrames[index], bounds: viewport, neighbors: displayFrames.enumerated().compactMap { $0.offset == index ? nil : $0.element }, horizontal: horizontal)
            return (scales[index], offsets[index], backdrop)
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
        presentationOverlay?.detach()
        presentationOverlay = nil
    }

    private func releaseFeedback() {
        releaseTimer?.invalidate()
        landing = false
        for value in feedback.values {
            let selected = value.row.flatMap { appearance($0)?.selected }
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
        guard let sender, let scrollView, let window = scrollView.window, !scrollView.isHiddenOrHasHiddenAncestor, policy.canScroll(sender), Platform.current.input.pressedMouseButtons & 1 != 0 else {
            exit()
            return
        }
        let point = window.mouseLocationOutsideOfEventStream
        let local = scrollView.convert(point, from: nil)
        guard viewport.frame.contains(local) else {
            exit()
            return
        }
        guard viewport.scroll(at: local, horizontal: horizontal) else {
            autoscrollTimer?.invalidate()
            autoscrollTimer = nil
            return
        }
        layoutGeneration &+= 1
        _ = updateTarget(point, sender: sender)
    }

    private func currentContents(row: ChatListFolderLoomSurface, filterId: Int32, in snapshot: Snapshot) -> [ChatListFolderLoomSurface]? {
        guard !policy.isFrozen(), let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, row.view === scrollView else { return nil }
        let point = scrollView.convert(NSPoint(x: row.targetFrame.midX, y: row.targetFrame.midY), to: nil)
        guard let current = target(at: point, in: snapshot), current.filter == filterId, surfaces.row(current.id) === row else { return nil }
        return surfaces.contents(current.id)
    }

    private func stopTracking() {
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
        highlightTimer?.invalidate()
        highlightTimer = nil
        lastUpdate = nil
        sender = nil
    }

    func perform(_ sender: NSDraggingInfo) -> Bool {
        CATransaction.begin()
        defer { CATransaction.commit() }
        stopTracking()
        guard let scrollView, !scrollView.isHiddenOrHasHiddenAncestor,
              viewport.frame.contains(scrollView.convert(sender.draggingLocation, from: nil)),
              let target = target(at: sender.draggingLocation, in: synchronize()),
              let row = surfaces.row(target.id), horizontal || appearance(row) != nil else {
            exit()
            return false
        }
        generation &+= 1
        let generation = self.generation
        let filterId = target.filter
        landing = true
        releaseTimer?.invalidate()
        let destination: () -> CGRect? = { [weak self, weak row] in
            guard let self, self.generation == generation, let row, let contents = self.currentContents(row: row, filterId: filterId, in: self.synchronize()) else { return nil }
            if let feedback = self.feedback[ObjectIdentifier(row)], feedback.matches(filterId: filterId, contents: contents), feedback.geometryMatches {
                return feedback.destination
            }
            return (self.horizontal ? row : contents.first)?.screenFrame
        }
        let accepted = policy.perform(sender, filterId, destination, { [weak self, weak row] added in
            guard let self, self.generation == generation, self.sender == nil else { return }
            CATransaction.begin()
            defer { CATransaction.commit() }
            self.releaseFeedback()
            guard added, let row, self.appearance(row) == nil, let contents = self.currentContents(row: row, filterId: filterId, in: self.synchronize()) else { return }
            self.clearImpact()
            let impact = ChatListFolderDropFeedback(filterId: filterId, row: row, contents: contents)
            self.impact = impact
            impact.impact()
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
            if Platform.current.accessibility.reduceMotion {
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

    func exit() {
        CATransaction.begin()
        defer { CATransaction.commit() }
        stopTracking()
        let active = scrollView.map { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor && !policy.isFrozen() } ?? false
        if landing && active { return }
        landing = false
        if active, !feedback.isEmpty, !Platform.current.accessibility.reduceMotion || feedback.values.contains(where: { $0.transfersAccent }) {
            if releaseTimer == nil { releaseFeedback() }
        } else {
            releaseTimer?.invalidate()
            releaseTimer = nil
            clearFeedback()
        }
        clearImpact()
        if feedback.isEmpty { surfaces.clear() }
    }

    deinit {
        autoscrollTimer?.invalidate()
        releaseTimer?.invalidate()
        clearFeedback()
        clearImpact()
    }
}
