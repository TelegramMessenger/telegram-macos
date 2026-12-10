import Cocoa
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit

struct NewsReadingPoint {
    let identity: String
    let fraction: Double
}

private final class NewsChannelFrames: NSObject {
    var tick: ((CFTimeInterval) -> Bool)?
    private var link: AnyObject?
    private var frames: (() -> Void)?

    var isRunning: Bool {
        link != nil || frames != nil
    }

    func start(on view: LoomView) {
        guard !isRunning else { return }
        if #available(macOS 14.0, *) {
            let created = view.displayLink(target: self, selector: #selector(fire(_:)))
            created.add(to: .main, forMode: .common)
            link = created
        } else {
            frames = view.loomFrames(maxFps: 0) { [weak self] _ in
                self?.step(CACurrentMediaTime() + 1.0 / 60.0)
            }
        }
    }

    @available(macOS 14.0, *)
    @objc private func fire(_ link: CADisplayLink) {
        step(link.targetTimestamp)
    }

    private func step(_ time: CFTimeInterval) {
        if tick?(time) != true {
            stop()
        }
    }

    func stop() {
        if #available(macOS 14.0, *), let created = link as? CADisplayLink {
            created.invalidate()
        }
        link = nil
        frames?()
        frames = nil
    }
}

final class NewsReadingChannel {
    private struct Placement {
        let top: CGFloat
        let fraction: CGFloat
        let ordinal: Int
        let progress: CGFloat
        let follow: CGFloat
    }

    private final class Geometry {
        let version: Int
        let firsts: [Int]
        let lasts: [Int]
        let tops: [CGFloat]
        let keys: [String]
        let ordinals: [String: Int]
        let postCount: Int

        init?(_ runtime: LoomRuntime, version: Int) {
            guard case let .list(items)? = runtime.value(of: "channelList"), case let .list(itemY)? = runtime.value(of: "itemY"),
                  case let .list(identities)? = runtime.value(of: "postIdentities"), let postCount = runtime.value(of: "postCount")?.asInt, postCount > 0,
                  items.count == itemY.count else { return nil }
            var firsts: [Int] = []
            var lasts: [Int] = []
            var tops: [CGFloat] = []
            var keys: [String] = []
            for (item, y) in zip(items, itemY) {
                guard case let .record(fields) = item, fields["kind"]?.asString == "channel", let first = fields["first"]?.asInt, let last = fields["last"]?.asInt, let top = y.asDouble else { continue }
                firsts.append(first)
                lasts.append(last)
                tops.append(NewsReadingChannel.pillInset + CGFloat(top))
                keys.append(fields["key"]?.asString ?? "")
            }
            guard !firsts.isEmpty else { return nil }
            self.version = version
            self.firsts = firsts
            self.lasts = lasts
            self.tops = tops
            self.keys = keys
            var ordinals: [String: Int] = [:]
            ordinals.reserveCapacity(identities.count)
            for (index, identity) in identities.enumerated() {
                if let text = identity.asString, ordinals[text] == nil {
                    ordinals[text] = index
                }
            }
            self.ordinals = ordinals
            self.postCount = postCount
        }

        func run(of ordinal: Int) -> Int? {
            var low = 0
            var high = firsts.count
            while low < high {
                let middle = (low + high) / 2
                if firsts[middle] <= ordinal {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            let index = low - 1
            guard index >= 0, ordinal <= lasts[index] else { return nil }
            return index
        }

        func runIndex(identity: String) -> Int? {
            guard let ordinal = ordinals[identity] else { return nil }
            return run(of: ordinal)
        }

        func placement(identity: String, fraction: Double) -> Placement? {
            guard let ordinal = ordinals[identity], let run = run(of: ordinal) else { return nil }
            let clamped = CGFloat(min(1, max(0, fraction)))
            let position = CGFloat(ordinal) + clamped
            let first = CGFloat(firsts[run])
            let next = run + 1 < firsts.count ? CGFloat(firsts[run + 1]) : CGFloat(postCount)
            let t = next > first ? min(1, max(0, (position - first) / (next - first))) : 0
            let top = tops[run]
            let nextTop = run + 1 < tops.count ? tops[run + 1] : top + NewsReadingChannel.rowHeight
            return Placement(top: top, fraction: clamped, ordinal: ordinal, progress: min(1, position / CGFloat(postCount)), follow: top + t * (nextTop - top))
        }
    }

    private struct Rail {
        let fill: CALayer
        let track: CGFloat
    }

    private static let jumpHeightKey = "news.reading.jump.height"
    private static let jumpPositionKey = "news.reading.jump.position"
    private static let channelsScrollId = "channelsScroll"
    private static let railId = "news_reading_rail"
    private static let railFillId = "news_reading_global"
    private static let railMinimum: CGFloat = 3
    private static let jumpDuration: Double = 0.25
    private static let revealDuration: Double = 0.3
    private static let settleDelay: Double = 0.12
    private static let pillInset: CGFloat = 4
    private static let pillHeight: CGFloat = 46
    private static let rowHeight: CGFloat = 50
    private static let headerHeight: CGFloat = 30
    private static let followAnchor: CGFloat = 0.4
    private static let followTime: Double = 0.07
    private static let directionStep: CGFloat = 2
    private static let userMoveThreshold: CGFloat = 1
    private static let userInputWindow: Double = 0.35

    private let value = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let edgeValue = ValuePromise<Value>(.null, ignoreRepeated: true)
    private var edge: Value = .null
    private weak var observedView: LoomView?
    private weak var view: LoomView?
    private var sentIdentity: String?
    private var sentSnapped = false
    private var latest: Value = .null
    private var hostUntil: CFTimeInterval = 0
    private let settle = MetaDisposable()
    private var settleDeadline: CFTimeInterval = 0
    private var settleArmed = false
    private weak var railFill: CALayer?
    private var tracedHeight: CGFloat?
    private var placementPending = true
    private var pendingTab: Int?
    private var attached = true
    private var movingList = false
    private var placedOffset: CGFloat?
    private enum Motion {
        case ease(from: CGFloat, to: CGFloat, start: CFTimeInterval, duration: Double)
        case track(to: CGFloat)
    }
    private var motion: Motion?
    private var motionTime: CFTimeInterval = 0
    private var followDirection: CGFloat = 0
    private var directionAnchor: CGFloat?
    private let motionFrames = NewsChannelFrames()
    private var userInputUntil: CFTimeInterval = 0
    private var geometry: Geometry?
    private var updatingHome = false
    private var followedGeometry: Geometry?
    private var homeUpdatesHeld = 0
    private var holdingChannels = false
    private var heldKey: String?
    private var heldShown: CGFloat = 0
    private var heldFrom: CGFloat = 0
    var tracker: NewsViewedTracker? {
        didSet {
            tracker?.isVisible = { [weak self] in
                guard let window = self?.view?.window else { return false }
                return window.occlusionState.contains(.visible)
            }
        }
    }
    private var tabOffsets: [Int: CGFloat] = [:]
    private var filtering = false
    private var filterAttached = true
    private var unfilteredOffset: CGFloat?
    private var shownTab: Int?
    private var placedFallback = false

    deinit {
        settle.dispose()
        motionFrames.stop()
    }

    static func listRowHeight(_ row: Value) -> CGFloat? {
        guard case let .record(record) = row, let kind = record["kind"]?.asString else { return nil }
        switch kind {
        case "channel":
            return NewsReadingChannel.rowHeight
        case "header":
            return NewsReadingChannel.headerHeight
        default:
            return nil
        }
    }

    func register(into libraries: LoomLibraries) {
        let value = self.value
        let edgeValue = self.edgeValue
        libraries.implementSource("newsHome.reading") { [weak self] _, call, update in
            self?.view = call.origin as? LoomView
            let disposable = (value.get() |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementSource("newsHome.readingEdge") { [weak self] _, call, update in
            if let view = call.origin as? LoomView {
                self?.observeList(view)
            }
            let disposable = (edgeValue.get() |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("newsHome.revealReading") { [weak self] _, _ in
            self?.revealReading()
        }
    }

    func noteUserScroll() {
        userInputUntil = CACurrentMediaTime() + NewsReadingChannel.userInputWindow
    }

    private func isUserMoving(_ view: LoomView, scroll: Element) -> Bool {
        if CACurrentMediaTime() < userInputUntil {
            return true
        }
        guard NSEvent.pressedMouseButtons & 1 != 0, let window = view.window else { return false }
        let point = view.convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        return view.rect(of: scroll).contains(point)
    }

    private func setAttached(_ value: Bool, _ reason: String) {
        guard attached != value else { return }
        attached = value
        if !value {
            stopMotion()
        }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log("reading sidebar \(value ? "attached" : "detached"): \(reason)")
        }
    }

    func expectPlacement() {
        placementPending = true
    }

    func forgetReading() {
        latest = .null
        placementPending = true
        pendingTab = nil
    }

    func appeared() {
        placeIfPending()
    }

    func homeUpdated() {
        guard !updatingHome else { return }
        updatingHome = true
        defer { updatingHome = false }
        if syncFilter() {
            return
        }
        guard !placementPending else {
            placeIfPending()
            return
        }
        followListChange()
    }

    private func followListChange() {
        guard let view, view.window != nil, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId) else { return }
        guard let geometry = currentGeometry(view) else {
            if holdingChannels {
                holdingChannels = false
                heldKey = nil
                view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            }
            return
        }
        guard geometry.version != followedGeometry?.version else { return }
        let previous = followedGeometry
        followedGeometry = geometry
        defer { updateEdge() }
        if holdingChannels {
            holdingChannels = false
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            if let key = heldKey {
                heldKey = nil
                followHeldList(view, scroll: scroll, key: key, version: geometry.version)
                return
            }
        }
        guard attached, let previous, case let .record(record) = latest, let identity = record["identity"]?.asString else { return }
        let fraction = record["fraction"]?.asDouble ?? 0
        guard let before = previous.placement(identity: identity, fraction: fraction), let after = geometry.placement(identity: identity, fraction: fraction) else { return }
        let moved = after.top - before.top
        let preserved = scroll.scrollOffset.y - (placedOffset ?? scroll.scrollOffset.y)
        let residual = moved - preserved
        if case let .ease(from, to, start, duration)? = motion {
            motion = .ease(from: from + moved, to: to + moved, start: start, duration: duration)
        }
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d: run moved %.1f, Loom kept %.1f, residual %.1f", geometry.version, moved, preserved, residual))
        }
        guard abs(residual) > 0.5 else {
            placedOffset = scroll.scrollOffset.y
            return
        }
        setList(view, scroll: scroll, to: scroll.scrollOffset.y + residual)
    }

    private func followHeldList(_ view: LoomView, scroll: Element, key: String, version: Int) {
        let kept = scroll.scrollOffset.y - heldFrom
        if case let .ease(from, to, start, duration)? = motion {
            motion = .ease(from: from + kept, to: to + kept, start: start, duration: duration)
        }
        let residual = NewsReadingChannel.shownTop(view, scroll: scroll, key: key).map { $0 - heldShown } ?? 0
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d: Loom kept %.1f, laid-out residual %.1f", version, kept, residual))
        }
        guard abs(residual) > 0.5 else {
            placedOffset = scroll.scrollOffset.y
            return
        }
        setList(view, scroll: scroll, to: scroll.scrollOffset.y + residual)
    }

    func channelsReplaced() {
        guard attached, !placementPending, !filtering, let view, view.window != nil,
              let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId), let previous = followedGeometry,
              case let .record(record) = latest, let identity = record["identity"]?.asString else { return }
        let version = view.runtime.value(of: "channelsVersion")?.asInt ?? -1
        guard version != previous.version, let next = Geometry(view.runtime, version: version),
              let before = previous.runIndex(identity: identity), let after = next.runIndex(identity: identity),
              let shown = NewsReadingChannel.shownTop(view, scroll: scroll, key: previous.keys[before]) else { return }
        geometry = next
        holdingChannels = true
        heldKey = next.keys[after]
        heldShown = shown
        heldFrom = scroll.scrollOffset.y
        placedOffset = heldFrom
        view.setScrollPosition(LoomView.LoomScrollPosition(key: .string(next.keys[after]), offset: shown), in: scroll, updateImmediately: false)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d held %@ at %.1f", version, next.keys[after], shown))
        }
    }

    private static func shownTop(_ view: LoomView, scroll: Element, key: String) -> CGFloat? {
        guard let visible = view.scrollPosition(of: scroll),
              let list = view.runtime.lazyForEaches.first(where: { NewsReadingChannel.isInside($0, scroll) }),
              let first = view.runtime.lazyIndex(of: visible.key, in: list, hint: nil),
              let row = view.runtime.lazyIndex(of: .string(key), in: list, hint: nil) else { return nil }
        let offsets = list.rowOffsets
        guard first < offsets.count, row < offsets.count else { return nil }
        return visible.offset + offsets[row] - offsets[first]
    }

    private static func isInside(_ element: Element, _ ancestor: Element) -> Bool {
        var current = element.layoutParent
        while let candidate = current {
            if candidate === ancestor {
                return true
            }
            current = candidate.layoutParent
        }
        return false
    }

    private func isFiltered(_ view: LoomView) -> Bool {
        guard let query = view.runtime.value(of: "channelQuery")?.asString else { return false }
        return !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func syncFilter() -> Bool {
        guard let view, view.window != nil, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId) else { return filtering }
        let active = isFiltered(view)
        guard active != filtering else { return filtering }
        filtering = active
        if active {
            filterAttached = attached
            return true
        }
        setAttached(filterAttached, "search cleared")
        if attached, case let .record(record) = latest, let identity = record["identity"]?.asString,
           let target = followOffset(view, scroll: scroll, identity: identity, fraction: record["fraction"]?.asDouble ?? 0) {
            moveList(view, scroll: scroll, to: target, animated: false)
        } else if let unfilteredOffset {
            moveList(view, scroll: scroll, to: unfilteredOffset, animated: false)
        }
        updateEdge()
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar search cleared, offset %.1f", scroll.scrollOffset.y))
        }
        return true
    }

    func willSwitchTab(to tab: Int) {
        if !placementPending, let shownTab, shownTab != tab, let view, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId) {
            tabOffsets[shownTab] = scroll.scrollOffset.y
        }
        if pendingTab != tab {
            placedFallback = false
        }
        pendingTab = tab
        placementPending = true
    }

    func shown(_ identities: [String]) {
        tracker?.shown(identities)
    }

    func publish(_ reading: Value) {
        latest = reading
        if case let .record(record) = reading {
            tracker?.reading(record["identity"]?.asString)
        } else {
            tracker?.reading(nil)
        }
        if filtering {
            if case let .record(record) = reading, record["jump"]?.isTruthy == true {
                filterAttached = true
            }
            send(reading)
            return
        }
        if placementPending {
            if case let .record(record) = reading, record["identity"]?.asString == sentIdentity, sentSnapped {
                placeIfPending()
            } else {
                send(NewsReadingChannel.snapped(reading))
                placeIfPending()
            }
            scheduleSettle()
            return
        }
        guard let view, view.window != nil, case let .record(record) = reading, let identity = record["identity"]?.asString else {
            send(reading)
            return
        }
        let fraction = record["fraction"]?.asDouble ?? 0
        let jump = record["jump"]?.isTruthy == true
        let now = CACurrentMediaTime()
        if jump || identity != sentIdentity {
            let shown = jump ? shownRail(view) : nil
            send(reading, coalesced: !jump)
            if jump {
                hostUntil = now + NewsReadingChannel.jumpDuration
                setAttached(true, "jump")
                animateRail(view, from: shown, identity: identity, fraction: fraction)
                follow(view, identity: identity, fraction: fraction, animated: true)
                updateEdge()
                return
            }
            updateEdge()
        }
        guard now >= hostUntil else { return }
        place(view, identity: identity, fraction: fraction)
        follow(view, identity: identity, fraction: fraction, animated: false, smoothed: true)
        scheduleSettle()
    }

    private func scheduleSettle() {
        settleDeadline = CACurrentMediaTime() + NewsReadingChannel.settleDelay
        guard !settleArmed else { return }
        armSettle(after: NewsReadingChannel.settleDelay)
    }

    private func armSettle(after wait: Double) {
        settleArmed = true
        settle.set((Signal<Void, NoError>.single(Void()) |> delay(wait, queue: .mainQueue())).startStrict(next: { [weak self] _ in
            guard let self else { return }
            let remaining = self.settleDeadline - CACurrentMediaTime()
            if remaining > 0.001 {
                self.armSettle(after: remaining)
                return
            }
            self.settleArmed = false
            self.send(self.placementPending ? NewsReadingChannel.snapped(self.latest) : self.latest)
        }))
    }

    private static func snapped(_ reading: Value) -> Value {
        guard case var .record(record) = reading else { return reading }
        record["snap"] = .bool(true)
        return .record(record)
    }

    private func placeIfPending() {
        guard placementPending, let view, view.window != nil, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId) else { return }
        let tab = view.runtime.value(of: "page")?.asInt ?? 0
        if let pendingTab, pendingTab != tab { return }
        guard scroll.frame.height > 0, case let .record(record) = latest, let identity = record["identity"]?.asString, (record["page"]?.asInt ?? tab) == tab,
              let placement = placement(view, identity: identity, fraction: record["fraction"]?.asDouble ?? 0) else {
            if pendingTab != nil, !placedFallback, scroll.frame.height > 0 {
                placedFallback = true
                let saved = tabOffsets[tab] ?? 0
                if abs(scroll.scrollOffset.y - saved) > 0.25 {
                    moveList(view, scroll: scroll, to: saved, animated: false)
                }
            }
            return
        }
        let fraction = record["fraction"]?.asDouble ?? 0
        setAttached(true, "placement")
        followedGeometry = currentGeometry(view)
        placementPending = false
        placedFallback = false
        pendingTab = nil
        shownTab = tab
        follow(view, identity: identity, fraction: fraction, animated: false)
        place(view, identity: identity, fraction: fraction)
        scheduleSettle()
        updateEdge()
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar placed tab %d ordinal %d offset %.1f", tab, placement.ordinal, scroll.scrollOffset.y))
        }
    }

    private func send(_ reading: Value, coalesced: Bool = false) {
        if case let .record(record) = reading {
            sentIdentity = record["identity"]?.asString
            sentSnapped = record["snap"]?.isTruthy == true
        } else {
            sentIdentity = nil
            sentSnapped = false
        }
        value.set(reading)
        guard homeUpdatesHeld == 0, let view, view.window != nil else { return }
        if coalesced {
            NewsViewUpdates.shared.request(view)
        } else if view.hasPendingUpdate {
            view.updateNow()
            railFill = nil
        }
    }

    func holdingHomeUpdates<T>(_ body: () -> T) -> T {
        homeUpdatesHeld += 1
        defer { homeUpdatesHeld -= 1 }
        return body()
    }

    private func currentGeometry(_ view: LoomView) -> Geometry? {
        let version = view.runtime.value(of: "channelsVersion")?.asInt ?? -1
        if let geometry, geometry.version == version {
            return geometry
        }
        geometry = Geometry(view.runtime, version: version)
        return geometry
    }

    private func placement(_ view: LoomView, identity: String, fraction: Double) -> Placement? {
        currentGeometry(view)?.placement(identity: identity, fraction: fraction)
    }

    private func resolveRail(_ view: LoomView) -> Rail? {
        if railFill == nil || railFill?.superlayer == nil {
            railFill = view.element(id: NewsReadingChannel.railFillId)?.renderObject as? CALayer
        }
        guard let fill = railFill, let rail = view.element(id: NewsReadingChannel.railId) else { return nil }
        let track = view.rect(of: rail).height
        guard track > 0 else { return nil }
        return Rail(fill: fill, track: track)
    }

    private static func railHeight(_ progress: CGFloat, track: CGFloat) -> CGFloat {
        max(NewsReadingChannel.railMinimum, track * min(1, max(0, progress)))
    }

    private static func railPosition(_ fill: CALayer, height: CGFloat) -> CGFloat {
        let top = fill.position.y - fill.bounds.height * fill.anchorPoint.y
        return top + height * fill.anchorPoint.y
    }

    private func setRail(_ rail: Rail, progress: CGFloat) {
        let height = NewsReadingChannel.railHeight(progress, track: rail.track)
        let y = NewsReadingChannel.railPosition(rail.fill, height: height)
        if rail.fill.bounds.height != height || rail.fill.position.y != y {
            rail.fill.bounds.size.height = height
            rail.fill.position.y = y
        }
    }

    private func shownRail(_ view: LoomView) -> (height: CGFloat, y: CGFloat)? {
        guard let rail = resolveRail(view) else { return nil }
        let shown = rail.fill.presentation() ?? rail.fill
        return (shown.bounds.height, shown.position.y)
    }

    private func animateRail(_ view: LoomView, from shown: (height: CGFloat, y: CGFloat)?, identity: String, fraction: Double) {
        guard let placement = placement(view, identity: identity, fraction: fraction), let rail = resolveRail(view) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setRail(rail, progress: placement.progress)
        if let shown, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            for (key, path, from, to) in [(NewsReadingChannel.jumpHeightKey, "bounds.size.height", shown.height, rail.fill.bounds.height), (NewsReadingChannel.jumpPositionKey, "position.y", shown.y, rail.fill.position.y)] where abs(from - to) > 0.25 {
                let animation = CABasicAnimation(keyPath: path)
                animation.fromValue = NSNumber(value: Double(from))
                animation.toValue = NSNumber(value: Double(to))
                animation.duration = NewsReadingChannel.jumpDuration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                rail.fill.add(animation, forKey: key)
            }
        }
        CATransaction.commit()
    }

    func glide(_ points: [NewsReadingPoint?], keyTimes: [NSNumber], begin: CFTimeInterval, duration: CFTimeInterval) -> Bool {
        false
    }

    func glideStep(_ reading: Value) {
        publish(reading)
    }

    func endGlide() {}

    private func place(_ view: LoomView, identity: String, fraction: Double) {
        guard let placement = placement(view, identity: identity, fraction: fraction), let rail = resolveRail(view) else { return }
        traceRail(rail, progress: placement.progress)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setRail(rail, progress: placement.progress)
        CATransaction.commit()
    }

    private func traceRail(_ rail: Rail, progress: CGFloat) {
        guard NewsFeedTrace.enabled else { return }
        let shown = (rail.fill.presentation() ?? rail.fill).bounds.height
        let wanted = NewsReadingChannel.railHeight(progress, track: rail.track)
        if let tracedHeight, abs(shown - tracedHeight) > 0.5, rail.fill.animationKeys()?.isEmpty != false {
            NewsFeedTrace.log(String(format: "reading rail moved outside the host path: placed %.2f shown %.2f next %.2f", tracedHeight, shown, wanted))
        }
        tracedHeight = wanted
    }

    private func visibleRange(_ view: LoomView, scroll: Element) -> ClosedRange<CGFloat>? {
        let bottomInset = CGFloat(view.runtime.value(of: "bottomInset")?.asDouble ?? 0)
        let height = scroll.frame.height - scroll.contentInsetTop - bottomInset
        guard height > 0 else { return nil }
        let offset = scroll.scrollOffset.y
        return offset ... offset + height
    }

    private func followOffset(_ view: LoomView, scroll: Element, identity: String, fraction: Double) -> CGFloat? {
        guard let placement = placement(view, identity: identity, fraction: fraction), let visible = visibleRange(view, scroll: scroll) else { return nil }
        let height = visible.upperBound - visible.lowerBound
        let wanted = placement.follow + NewsReadingChannel.pillHeight / 2 - height * NewsReadingChannel.followAnchor
        return min(max(0, wanted), max(0, scroll.contentSize.height - scroll.frame.height))
    }

    private func follow(_ view: LoomView, identity: String, fraction: Double, animated: Bool, smoothed: Bool = false) {
        guard attached, !holdingChannels, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId), let target = followOffset(view, scroll: scroll, identity: identity, fraction: fraction) else { return }
        if smoothed {
            trackChannels(view, scroll: scroll, to: target)
        } else {
            moveList(view, scroll: scroll, to: target, animated: animated)
        }
    }

    private func moveList(_ view: LoomView, scroll: Element, to target: CGFloat, animated: Bool) {
        moveChannels(view, scroll: scroll, to: target, duration: animated ? NewsReadingChannel.jumpDuration : 0)
    }

    private func moveChannels(_ view: LoomView, scroll: Element, to target: CGFloat, duration: Double) {
        followDirection = 0
        directionAnchor = nil
        guard duration > 0, !NewsMorphMotion.reducesMotion, abs(target - scroll.scrollOffset.y) > 0.25 else {
            stopMotion()
            setList(view, scroll: scroll, to: target)
            return
        }
        let current = scroll.scrollOffset.y
        let reach = scroll.frame.height
        let from = abs(target - current) > reach ? (target > current ? target - reach : target + reach) : current
        placedOffset = current
        motion = .ease(from: from, to: target, start: CACurrentMediaTime(), duration: duration)
        startMotion(view)
    }

    private func trackChannels(_ view: LoomView, scroll: Element, to target: CGFloat) {
        if NewsFeedTrace.enabled, abs(target - scroll.scrollOffset.y) > scroll.frame.height / 2 {
            NewsFeedTrace.log(String(format: "reading sidebar follow far: target %.1f offset %.1f version %d", target, scroll.scrollOffset.y, geometry?.version ?? -1))
        }
        if let anchor = directionAnchor {
            if abs(target - anchor) >= NewsReadingChannel.directionStep {
                followDirection = target > anchor ? 1 : -1
                directionAnchor = target
            }
        } else {
            directionAnchor = target
        }
        if case let .ease(from, _, start, duration)? = motion, CACurrentMediaTime() < start + duration {
            motion = .ease(from: from, to: target, start: start, duration: duration)
            return
        }
        guard abs(target - scroll.scrollOffset.y) > 0.25 else {
            if case .track? = motion {
                stopMotion()
            }
            return
        }
        guard abs(target - scroll.scrollOffset.y) < scroll.frame.height, !NewsMorphMotion.reducesMotion else {
            stopMotion()
            setList(view, scroll: scroll, to: target)
            return
        }
        if motion == nil {
            placedOffset = scroll.scrollOffset.y
        }
        motion = .track(to: target)
        startMotion(view)
    }

    private func setList(_ view: LoomView, scroll: Element, to target: CGFloat) {
        movingList = true
        if abs(target - scroll.scrollOffset.y) > 0.01 {
            view.scroll(scroll, toOffset: target, animated: false)
        }
        placedOffset = scroll.scrollOffset.y
        movingList = false
    }

    private func startMotion(_ view: LoomView) {
        if !motionFrames.isRunning {
            motionTime = CACurrentMediaTime()
        }
        motionFrames.tick = { [weak self, weak view] time in
            guard let self, let view else { return false }
            return self.stepMotion(view, at: time)
        }
        motionFrames.start(on: view)
    }

    private func stopMotion() {
        motion = nil
        motionFrames.stop()
    }

    private func stepMotion(_ view: LoomView, at time: CFTimeInterval) -> Bool {
        guard let motion, view.window != nil, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId) else {
            self.motion = nil
            return false
        }
        let elapsed = min(0.05, max(0, time - motionTime))
        motionTime = time
        if holdingChannels {
            return true
        }
        let shifted = placedOffset.map { scroll.scrollOffset.y - $0 } ?? 0
        switch motion {
        case var .ease(from, to, start, duration):
            if abs(shifted) > 0.5 {
                from += shifted
                to += shifted
                self.motion = .ease(from: from, to: to, start: start, duration: duration)
            }
            let progress = CGFloat(min(1, max(0, (time - start) / duration)))
            let eased = progress * progress * (3 - 2 * progress)
            setList(view, scroll: scroll, to: from + (to - from) * eased)
            if progress >= 1 {
                self.motion = nil
                return false
            }
            return true
        case var .track(to):
            guard attached else {
                self.motion = nil
                return false
            }
            if case let .record(record) = latest, let identity = record["identity"]?.asString,
               let target = followOffset(view, scroll: scroll, identity: identity, fraction: record["fraction"]?.asDouble ?? 0) {
                to = target
            } else if abs(shifted) > 0.5 {
                to += shifted
            }
            self.motion = .track(to: to)
            let current = scroll.scrollOffset.y
            var next = abs(to - current) <= 0.25 ? to : current + (to - current) * CGFloat(1 - exp(-elapsed / NewsReadingChannel.followTime))
            if followDirection != 0, (next - current) * followDirection < 0, abs(to - current) < NewsReadingChannel.directionStep * 2 {
                next = current
            }
            setList(view, scroll: scroll, to: next)
            if next == to || next == current {
                self.motion = nil
                return false
            }
            return true
        }
    }

    private func readingTop(_ view: LoomView) -> CGFloat? {
        guard case let .record(record) = latest, let identity = record["identity"]?.asString else { return nil }
        return placement(view, identity: identity, fraction: record["fraction"]?.asDouble ?? 0)?.top
    }

    private func observeList(_ view: LoomView) {
        guard observedView !== view else { return }
        observedView = view
        view.addScrollObserver { [weak self, weak view] element in
            guard let self, let view, element === view.scrollElement(id: NewsReadingChannel.channelsScrollId) else { return }
            if self.filtering || self.isFiltered(view) {
                return
            }
            self.unfilteredOffset = element.scrollOffset.y
            if !self.movingList, !self.placementPending, self.attached, abs(element.scrollOffset.y - (self.placedOffset ?? -.greatestFiniteMagnitude)) > NewsReadingChannel.userMoveThreshold, self.isUserMoving(view, scroll: element) {
                self.setAttached(false, String(format: "user scroll to %.1f, placed %.1f", element.scrollOffset.y, self.placedOffset ?? -1))
            }
            self.updateEdge()
        }
    }

    private func updateEdge() {
        guard !attached, let view, view.window != nil, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId),
              let visible = visibleRange(view, scroll: scroll), let top = readingTop(view) else {
            setEdge(.null)
            return
        }
        let middle = top + NewsReadingChannel.pillHeight / 2
        setEdge(middle < visible.lowerBound ? .string("above") : (middle > visible.upperBound ? .string("below") : .null))
    }

    private func setEdge(_ next: Value) {
        guard next != edge else { return }
        edge = next
        edgeValue.set(next)
    }

    func scrollChannelsToTop() -> Bool {
        guard let view, view.window != nil, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId) else { return false }
        guard scroll.scrollOffset.y > 0.5 else { return true }
        setAttached(false, "scroll to top")
        moveChannels(view, scroll: scroll, to: 0, duration: NewsReadingChannel.revealDuration)
        updateEdge()
        return true
    }

    private func revealReading() {
        guard let view, let scroll = view.scrollElement(id: NewsReadingChannel.channelsScrollId), case let .record(record) = latest, let identity = record["identity"]?.asString,
              let target = followOffset(view, scroll: scroll, identity: identity, fraction: record["fraction"]?.asDouble ?? 0) else { return }
        setAttached(true, "reveal")
        updateEdge()
        guard abs(target - scroll.scrollOffset.y) > 0.25 else { return }
        moveChannels(view, scroll: scroll, to: target, duration: NewsReadingChannel.revealDuration)
    }
}

enum NewsHomeLoomLibrary {
    static let headerHeight: CGFloat = 136
    static let searchTop: CGFloat = 90

    private static var usesModernChrome: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    struct Actions {
        let selectTab: (Int) -> Void
        let reloadFeed: () -> Void
        let markAllRead: () -> Void
        let setMode: (NewsDisplayMode) -> Void
        let search: (String) -> Void
        let searchState: (Bool, Bool) -> Void
        let searchResponder: (Bool) -> Void
    }

    static func record(mode: NewsDisplayMode, hasReader: Bool = false, readerMode: NewsDisplayMode = .expanded) -> Value {
        .record(["mode": .int(mode.rawValue), "hasReader": .bool(hasReader), "settingsInline": .bool(hasReader), "readerMode": .int(readerMode.rawValue), "now": .int(Int(Date().timeIntervalSince1970) / 60 * 60), "tz": .int(TimeZone.current.secondsFromGMT())])
    }

    static func initialState() -> [String: Value] {
        ["modernChrome": .bool(usesModernChrome), "searchTop": .double(Double(searchTop)), "headerHeight": .double(Double(headerHeight))]
    }

    static func make(state: Signal<Value, NoError>, actions: Actions, feeds: NewsHomeFeeds) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, layers: LoomHostedLayerFactory, images: LoomImageSource) {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("newsHome.state") { _, _, update in
            let disposable = (state |> deliverOnMainQueue).start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("newsHome.selectTab") { args, _ in
            guard let index = args.first?.asInt, index == 0 || index == 1 else { return }
            actions.selectTab(index)
        }
        libraries.implementAction("newsHome.reloadFeed") { _, _ in
            actions.reloadFeed()
        }
        libraries.implementAction("newsHome.markAllRead") { _, _ in
            actions.markAllRead()
        }
        libraries.implementAction("newsHome.setMode") { args, _ in
            guard let raw = args.first?.asInt, let mode = NewsDisplayMode(rawValue: raw) else { return }
            actions.setMode(mode)
        }
        libraries.implementAction("newsHome.search") { args, _ in
            actions.search(args.first?.text ?? "")
        }
        libraries.implementAction("newsHome.searchState") { args, _ in
            actions.searchState(args.first?.isTruthy ?? false, args.count > 1 && args[1].isTruthy)
        }
        libraries.implementAction("newsHome.searchResponder") { args, _ in
            actions.searchResponder(args.first?.isTruthy ?? false)
        }
        libraries.implement("newsHome.pinchMath") { args in
            guard let ratio = args.first?.asFiniteDouble, ratio > 0 else { return .null }
            let progress = log(ratio) / -log(0.8)
            return ["progress": .double(progress), "tangent": .double(tanh(progress)), "reduceMotion": .bool(NewsMorphMotion.reducesMotion)]
        }
        feeds.register(into: libraries)
        return (libraries, feeds.media, NewsRefreshDropMedia.layers, feeds.imageSource)
    }
}
