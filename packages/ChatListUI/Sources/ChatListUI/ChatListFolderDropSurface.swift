import ChatListRules
import LoomUI; import Foundation; import LoomApp; import InputDataUI
import PlatformServices

final class ChatListFolderDropSurface {
    struct Policy {
        let isFrozen: () -> Bool
        let follows: (ChatListFolderDragSource) -> Bool
        let validate: (ChatListFolderDragSource, Int32) -> Bool
        let perform: (ChatListFolderDragSource, Int32, @escaping () -> CGRect?, @escaping (Bool) -> Void) -> Bool
    }

    private typealias Target = (filter: Int32, id: String, contents: [String])
    private typealias Snapshot = (targets: [Target], frame: NSRect)

    private let policy: Policy
    private weak var scrollView: (any LoomPageView)?
    private let viewport: ChatListFolderLoomViewport
    private let surfaces: ChatListFolderLoomTargets
    private let readTargets: () -> [Target]
    private let horizontal: Bool
    private let appearance: (ChatListFolderLoomSurface) -> ChatListFolderDropAppearance?
    private var highlightTimer: Foundation.Timer?
    private weak var source: ChatListFolderDragSource?
    private var offered: [Value] = []
    private struct UpdateKey: Equatable {
        let point: NSPoint
        let layout: UInt64
        let revision: Int
    }
    private var lastUpdate: UpdateKey?
    private var layoutGeneration: UInt64 = 0
    private var feedback: [ObjectIdentifier: ChatListFolderDropFeedback] = [:]
    private var impact: ChatListFolderDropFeedback?
    private var impactTimer: Foundation.Timer?
    private var releaseTimer: Foundation.Timer?
    private var landing = false
    private var presentationOverlay: ChatListFolderDropOverlay?
    private var presentationHost: (any LoomPageView)? { presentationOverlay?.view }
    private var highlight: ChatListFolderDropHighlight?
    private let selectionFrame: () -> (Int32, NSRect)?
    private var generation: UInt64 = 0

    init(policy: Policy, view: any LoomPageView, scrollId: String, horizontal: Bool, targets: @escaping () -> [(Int32, String, [String])], appearance: @escaping (String, () -> [LoomPixelImage?]) -> ChatListFolderDropAppearance? = { _, _ in nil }, selectionFrame: @escaping () -> (Int32, NSRect)? = { nil }) {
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
        if let source { update(source) }
        guard !feedback.isEmpty || impact != nil else { return }
        let snapshot = synchronize()
        let following = source != nil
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

    func update(_ source: ChatListFolderDragSource) {
        guard let point = scrollView?.window?.convertPoint(fromScreen: source.point), let scrollView, !scrollView.isHiddenOrHasHiddenAncestor, policy.follows(source), viewport.frame.contains(scrollView.convert(point, from: nil)) else { return exit() }
        if self.source == nil {
            generation &+= 1
            releaseTimer?.invalidate()
            releaseTimer = nil
            if landing { clearFeedback() }
            landing = false
            clearImpact()
            lastUpdate = nil
        }
        self.source = source
        updateTarget(point, source: source)
    }

    private func offer(_ folders: [Value]) {
        guard offered != folders else { return }
        offered = folders
        scrollView?.publish("dropFolders", .list(folders))
    }

    private static func timer(_ delay: TimeInterval, _ action: @escaping () -> Void) -> Foundation.Timer {
        let timer = PlatformTimer.runLoop(after: delay, repeats: false) { _ in action() }
        RunLoop.main.add(timer, forMode: .common)
        return timer
    }

    private func updateTarget(_ point: NSPoint, source: ChatListFolderDragSource, force: Bool = false) {
        let key = UpdateKey(point: point, layout: layoutGeneration, revision: source.revision)
        guard force || lastUpdate != key else { return }
        lastUpdate = key
        resolveTarget(point, source: source)
        if let deadline = highlight?.overlay.page.value(of: "retryAt")?.asDouble {
            scheduleHighlightRetry(after: deadline - PlatformClock.now)
        }
    }

    private func scheduleHighlightRetry(after delay: TimeInterval) {
        guard highlightTimer == nil else { return }
        highlightTimer = Self.timer(max(1.0 / 60.0, delay)) { [weak self] in
            guard let self else { return }
            self.highlightTimer = nil
            guard let source = self.source, let point = self.lastUpdate?.point else { return }
            self.updateTarget(point, source: source, force: true)
        }
    }

    private func resolveTarget(_ point: NSPoint, source: ChatListFolderDragSource) {
        guard let scrollView else { return }
        let snapshot = synchronize()
        offer(snapshot.targets.map(\.filter).filter { policy.validate(source, $0) }.map { .string(String($0)) })
        let resolved = target(at: point, in: snapshot)
        let hovered = resolved.flatMap { surfaces.row($0.id) }
        if !horizontal, let hovered, appearance(hovered) == nil {
            return clearFeedback()
        }
        let selected = resolved.flatMap { offered.contains(.string(String($0.filter))) ? hovered : nil }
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
            return updateFeedback { _ in (1, 0, nil) }
        }
        if presentationOverlay == nil {
            clearFeedback()
            let overlay = ChatListFolderDropOverlay(frame: frame, theme: scrollView.theme)
            Hosts.current.clip(overlay.view)
            scrollView.addSubview(overlay.view, positioned: .above, relativeTo: nil)
            presentationOverlay = overlay
        }
        guard let presentationOverlay, let presentationHost else { return }
        presentationHost.frame.origin = frame.origin
        presentationOverlay.resize(frame)
        let point = presentationHost.convert(point, from: nil)
        if highlight == nil, targets.contains(where: { appearance($0.1) != nil }) {
            highlight = ChatListFolderDropHighlight(overlay: presentationOverlay)
        }
        let frames = targets.map { presentationHost.convert($0.1.targetFrame, from: scrollView) }
        let parts = targets.map { entry in entry.2.map { presentationHost.convert($0.targetFrame, from: scrollView) } }
        let hoveredIndex = targets.firstIndex { $0.1 === hovered }
        if let landing = chatListFolderDropLanding(frames: frames, parts: parts, bounds: presentationHost.bounds, point: point, horizontal: horizontal, hovered: hoveredIndex) {
            updateFeedback(sourceFrames: parts) { index in
                (landing.scales[index], landing.offsets[index], landing.backdrops[index])
            }
        } else {
            updateFeedback(sourceFrames: parts) { _ in (1, 0, .zero) }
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
        releaseTimer = Self.timer(duration) { [weak self] in
            guard let self else { return }
            self.releaseTimer = nil
            self.clearFeedback()
            if self.source == nil && self.impact == nil { self.surfaces.clear() }
        }
    }

    private func currentContents(row: ChatListFolderLoomSurface, filterId: Int32, in snapshot: Snapshot) -> [ChatListFolderLoomSurface]? {
        guard !policy.isFrozen(), let scrollView, scrollView.window != nil, !scrollView.isHiddenOrHasHiddenAncestor, row.view === scrollView else { return nil }
        let point = scrollView.convert(NSPoint(x: row.targetFrame.midX, y: row.targetFrame.midY), to: nil)
        guard let current = target(at: point, in: snapshot), current.filter == filterId, surfaces.row(current.id) === row else { return nil }
        return surfaces.contents(current.id)
    }

    private func stopTracking() {
        highlightTimer?.invalidate()
        highlightTimer = nil
        lastUpdate = nil
        source = nil
        offer([])
    }

    func perform(_ source: ChatListFolderDragSource, on folder: Int32) {
        stopTracking()
        guard let scrollView, !scrollView.isHiddenOrHasHiddenAncestor,
              let target = synchronize().targets.first(where: { $0.filter == folder }),
              let row = surfaces.row(target.id), horizontal || appearance(row) != nil else { return exit() }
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
        let accepted = policy.perform(source, filterId, destination, { [weak self, weak row] added in
            guard let self, self.generation == generation, self.source == nil else { return }
            self.releaseFeedback()
            guard added, let row, self.appearance(row) == nil, let contents = self.currentContents(row: row, filterId: filterId, in: self.synchronize()) else { return }
            self.clearImpact()
            let impact = ChatListFolderDropFeedback(filterId: filterId, row: row, contents: contents)
            self.impact = impact
            impact.impact()
            self.impactTimer = Self.timer(0.34) { [weak self] in self?.clearImpact() }
        })
        if !accepted {
            landing = false
            exit()
        } else if landing {
            if Platform.current.accessibility.reduceMotion {
                releaseFeedback()
            } else {
                releaseTimer = Self.timer(1.5) { [weak self] in
                    guard let self, self.landing, self.generation == generation else { return }
                    self.releaseFeedback()
                }
            }
        }
    }

    private func clearImpact() {
        impactTimer?.invalidate()
        impactTimer = nil
        impact?.remove()
        impact = nil
    }

    func exit() {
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
        releaseTimer?.invalidate()
        clearFeedback()
        clearImpact()
    }
}
