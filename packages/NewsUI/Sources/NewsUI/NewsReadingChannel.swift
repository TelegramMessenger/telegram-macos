import Foundation
import LoomCore
import PlatformServices
import LoomUI
import SwiftSignalKit

final class NewsReadingChannel {
    private struct Reading {
        let identity: String
        let fraction: Double
        let record: LoomRecord
    }

    private struct Placement {
        let top: CGFloat
        let ordinal: Int
        let follow: CGFloat
    }

    private struct Run {
        let first: Int
        let last: Int
        let top: CGFloat
        let key: String
    }

    private final class Geometry {
        let version: Int
        let runs: [Run]
        let ordinals: [String: Int]
        let postCount: Int

        init?(_ runtime: LoomRuntime, version: Int) {
            guard case let .list(items)? = runtime.value(of: "channelList"), case let .list(itemY)? = runtime.value(of: "itemY"),
                  case let .list(identities)? = runtime.value(of: "postIdentities"), let postCount = runtime.value(of: "postCount")?.asInt, postCount > 0,
                  items.count == itemY.count else { return nil }
            let runs: [Run] = zip(items, itemY).compactMap { item, y in
                guard case let .record(fields) = item, fields["kind"]?.asString == "channel",
                      let first = fields["first"]?.asInt, let last = fields["last"]?.asInt, let top = y.asDouble else { return nil }
                return Run(first: first, last: last, top: NewsReadingChannel.pillInset + CGFloat(top), key: fields["key"]?.asString ?? "")
            }
            guard !runs.isEmpty else { return nil }
            self.version = version
            self.runs = runs
            var ordinals: [String: Int] = [:]
            ordinals.reserveCapacity(identities.count)
            for (index, identity) in identities.enumerated() {
                if let text = identity.asString, ordinals[text] == nil { ordinals[text] = index }
            }
            self.ordinals = ordinals
            self.postCount = postCount
        }

        func run(of ordinal: Int) -> Int? {
            let index = newsPartitionIndex(count: runs.count) { runs[$0].first <= ordinal } - 1
            return index >= 0 && ordinal <= runs[index].last ? index : nil
        }

        func runIndex(identity: String) -> Int? { ordinals[identity].flatMap(run(of:)) }

        func placement(_ reading: Reading) -> Placement? {
            guard let ordinal = ordinals[reading.identity], let run = run(of: ordinal) else { return nil }
            let clamped = CGFloat(min(1, max(0, reading.fraction)))
            let position = CGFloat(ordinal) + clamped
            let first = CGFloat(runs[run].first)
            let next = run + 1 < runs.count ? CGFloat(runs[run + 1].first) : CGFloat(postCount)
            let t = next > first ? min(1, max(0, (position - first) / (next - first))) : 0
            let top = runs[run].top
            let nextTop = run + 1 < runs.count ? runs[run + 1].top : top + NewsRowMeasurement.channelHeight
            return Placement(top: top, ordinal: ordinal, follow: top + t * (nextTop - top))
        }
    }

    private enum Motion {
        case ease(from: CGFloat, to: CGFloat, start: TimeInterval, duration: Double)
        case track(to: CGFloat)
    }

    private static let channelsScrollId = "channelsScroll"
    private static let jumpDuration: Double = 0.25
    private static let revealDuration: Double = 0.3
    private static let settleDelay: Double = 0.12
    private static let pillInset: CGFloat = 4
    private static let pillHeight: CGFloat = 46
    private static let followAnchor: CGFloat = 0.4
    private static let followTime: Double = 0.07
    private static let directionStep: CGFloat = 2
    private static let userMoveThreshold: CGFloat = 1
    private static let userInputWindow: Double = 0.35

    private let value = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let edgeValue = ValuePromise<Value>(.null, ignoreRepeated: true)
    private weak var observedView: LoomView?
    private weak var view: LoomView?
    private var sent: Reading?
    private var latest: Value = .null
    private var hostUntil: TimeInterval = 0
    private lazy var settleTimer = NewsDeadlineTimer { [weak self] in
        guard let self else { return }
        self.send(self.placementPending ? Self.snapped(self.latest) : self.latest)
    }
    private var placementPending = true
    private var pendingTab: Int?
    private var attached = true
    private var movingList = false
    private var placedOffset: CGFloat?
    private var motion: Motion?
    private var motionTime: TimeInterval = 0
    private var followDirection: CGFloat = 0
    private var directionAnchor: CGFloat?
    private let motionFrames = NewsDisplayLink()
    private var userInputUntil: TimeInterval = 0
    private var geometry: Geometry?
    private var updatingHome = false
    private var followedGeometry: Geometry?
    private var homeUpdatesHeld = 0
    private var held: (key: String, shown: CGFloat, from: CGFloat)?
    private var tabOffsets: [Int: CGFloat] = [:]
    private var shownTab: Int?
    private var placedFallback = false

    var tracker: NewsViewedTracker? {
        didSet {
            tracker?.isVisible = { [weak self] in
                self?.view?.window.map { Platform.current.application.windowState($0).isVisible } ?? false
            }
        }
    }

    deinit {
        motionFrames.stop()
    }

    static func listRowHeight(_ row: Value) -> CGFloat? {
        guard case let .record(record) = row, let kind = record["kind"]?.asString else { return nil }
        switch kind {
        case "channel": return NewsRowMeasurement.channelHeight
        case "header": return NewsRowMeasurement.channelHeaderHeight
        default: return nil
        }
    }

    private func channelsScroll(in view: LoomView) -> Element? {
        view.scrollElement(id: Self.channelsScrollId)
    }

    private var latestReading: Reading? { Self.parsed(latest) }

    private static func parsed(_ reading: Value) -> Reading? {
        guard case let .record(record) = reading, let identity = record["identity"]?.asString else { return nil }
        return Reading(identity: identity, fraction: record["fraction"]?.asDouble ?? 0, record: record)
    }

    func observeReading(call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        view = call.origin as? LoomView
        return (value.get() |> deliverOnMainQueue).start(next: update).dispose
    }

    func observeReadingEdge(call: LoomCall, update: @escaping (Value) -> Void) -> () -> Void {
        if let view = call.origin as? LoomView { observeList(view) }
        return (edgeValue.get() |> deliverOnMainQueue).start(next: update).dispose
    }

    func noteUserScroll() { userInputUntil = ProcessInfo.processInfo.systemUptime + Self.userInputWindow }
    func expectPlacement() { placementPending = true }
    func appeared() { placeIfPending() }
    func shown(_ identities: [String]) { tracker?.shown(identities) }

    func forgetReading() {
        latest = .null
        placementPending = true
        pendingTab = nil
    }

    private func isUserMoving(_ view: LoomView, scroll: Element) -> Bool {
        if ProcessInfo.processInfo.systemUptime < userInputUntil { return true }
        guard Platform.current.input.pressedMouseButtons & 1 != 0, let window = view.window else { return false }
        return view.rect(of: scroll).contains(view.convert(window.convertPoint(fromScreen: Platform.current.input.mouseLocation), from: nil))
    }

    private func setAttached(_ value: Bool, _ reason: String) {
        guard attached != value else { return }
        attached = value
        if !value { stopMotion() }
        if NewsFeedTrace.enabled { NewsFeedTrace.log("reading sidebar \(value ? "attached" : "detached"): \(reason)") }
    }

    func homeUpdated() {
        guard !updatingHome else { return }
        updatingHome = true
        defer { updatingHome = false }
        if placementPending { placeIfPending() } else { followListChange() }
    }

    private func applyListShift(_ view: LoomView, scroll: Element, shift: CGFloat, residual: CGFloat) {
        if case let .ease(from, to, start, duration)? = motion {
            motion = .ease(from: from + shift, to: to + shift, start: start, duration: duration)
        }
        guard abs(residual) > 0.5 else {
            placedOffset = scroll.scrollOffset.y
            return
        }
        setList(view, scroll: scroll, to: scroll.scrollOffset.y + residual)
    }

    private func followListChange() {
        guard let view, view.window != nil, let scroll = channelsScroll(in: view) else { return }
        guard let geometry = currentGeometry(view) else {
            if held != nil {
                held = nil
                view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            }
            return
        }
        guard geometry.version != followedGeometry?.version else { return }
        let previous = followedGeometry
        followedGeometry = geometry
        defer { updateEdge() }
        if let held {
            self.held = nil
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            let kept = scroll.scrollOffset.y - held.from
            let residual = Self.shownTop(view, scroll: scroll, key: held.key).map { $0 - held.shown } ?? 0
            if NewsFeedTrace.enabled {
                NewsFeedTrace.log(String(format: "reading sidebar list version %d: Loom kept %.1f, laid-out residual %.1f", geometry.version, kept, residual))
            }
            applyListShift(view, scroll: scroll, shift: kept, residual: residual)
            return
        }
        guard attached, let previous, let current = latestReading,
              let before = previous.placement(current), let after = geometry.placement(current) else { return }
        let moved = after.top - before.top
        let preserved = scroll.scrollOffset.y - (placedOffset ?? scroll.scrollOffset.y)
        let residual = moved - preserved
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d: run moved %.1f, Loom kept %.1f, residual %.1f", geometry.version, moved, preserved, residual))
        }
        applyListShift(view, scroll: scroll, shift: moved, residual: residual)
    }

    func channelsReplaced() {
        guard attached, !placementPending, let view, view.window != nil, let scroll = channelsScroll(in: view),
              let previous = followedGeometry, let current = latestReading else { return }
        let version = view.runtime.value(of: "channelsVersion")?.asInt ?? -1
        guard version != previous.version, let next = Geometry(view.runtime, version: version),
              let before = previous.runIndex(identity: current.identity), let after = next.runIndex(identity: current.identity),
              let shown = Self.shownTop(view, scroll: scroll, key: previous.runs[before].key) else { return }
        geometry = next
        held = (key: next.runs[after].key, shown: shown, from: scroll.scrollOffset.y)
        placedOffset = scroll.scrollOffset.y
        view.setScrollPosition(LoomView.LoomScrollPosition(key: .string(next.runs[after].key), offset: shown), in: scroll, updateImmediately: false)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d held %@ at %.1f", version, next.runs[after].key, shown))
        }
    }

    private static func shownTop(_ view: LoomView, scroll: Element, key: String) -> CGFloat? {
        guard let visible = view.scrollPosition(of: scroll), let list = newsLazyList(in: view, scroll: scroll),
              let first = view.runtime.lazyIndex(of: visible.key, in: list, hint: nil),
              let row = view.runtime.lazyIndex(of: .string(key), in: list, hint: nil) else { return nil }
        let offsets = list.rowOffsets
        guard first < offsets.count, row < offsets.count else { return nil }
        return visible.offset + offsets[row] - offsets[first]
    }

    func willSwitchTab(to tab: Int) {
        if !placementPending, let shownTab, shownTab != tab, let view, let scroll = channelsScroll(in: view) {
            tabOffsets[shownTab] = scroll.scrollOffset.y
        }
        if pendingTab != tab { placedFallback = false }
        pendingTab = tab
        placementPending = true
    }

    func publish(_ reading: Value) {
        latest = reading
        tracker?.reading(latestReading?.identity)
        if placementPending {
            if latestReading?.identity != sent?.identity || sent?.record["snap"]?.isTruthy != true { send(Self.snapped(reading)) }
            placeIfPending()
            settleTimer.push(delay: Self.settleDelay)
            return
        }
        guard let view, view.window != nil, let current = latestReading else {
            send(reading)
            return
        }
        let jump = current.record["jump"]?.isTruthy == true
        let now = ProcessInfo.processInfo.systemUptime
        if jump || current.identity != sent?.identity || (now >= hostUntil && current.fraction != sent?.fraction) {
            send(reading, coalesced: !jump)
            if jump {
                hostUntil = now + Self.jumpDuration
                setAttached(true, "jump")
                follow(view, current, animated: true)
                updateEdge()
                return
            }
            updateEdge()
        }
        guard now >= hostUntil else { return }
        follow(view, current, animated: false, smoothed: true)
        settleTimer.push(delay: Self.settleDelay)
    }

    private static func snapped(_ reading: Value) -> Value {
        guard case var .record(record) = reading else { return reading }
        record["snap"] = .bool(true)
        return .record(record)
    }

    private func placeIfPending() {
        guard placementPending, let view, view.window != nil, let scroll = channelsScroll(in: view) else { return }
        let tab = view.runtime.value(of: "page")?.asInt ?? 0
        if let pendingTab, pendingTab != tab { return }
        guard scroll.frame.height > 0, let current = latestReading, (current.record["page"]?.asInt ?? tab) == tab,
              let placement = placement(view, current) else {
            if pendingTab != nil, !placedFallback, scroll.frame.height > 0 {
                placedFallback = true
                let saved = tabOffsets[tab] ?? 0
                if abs(scroll.scrollOffset.y - saved) > 0.25 { moveChannels(view, scroll: scroll, to: saved, duration: 0) }
            }
            return
        }
        setAttached(true, "placement")
        followedGeometry = currentGeometry(view)
        placementPending = false
        placedFallback = false
        pendingTab = nil
        shownTab = tab
        follow(view, current, animated: false)
        settleTimer.push(delay: Self.settleDelay)
        updateEdge()
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar placed tab %d ordinal %d offset %.1f", tab, placement.ordinal, scroll.scrollOffset.y))
        }
    }

    private func send(_ reading: Value, coalesced: Bool = false) {
        sent = Self.parsed(reading)
        value.set(reading)
        guard homeUpdatesHeld == 0, let view, view.window != nil else { return }
        if coalesced {
            NewsViewUpdates.shared.request(view)
        } else if view.hasPendingUpdate {
            view.updateNow()
        }
    }

    func holdingHomeUpdates<T>(_ body: () -> T) -> T {
        homeUpdatesHeld += 1
        defer { homeUpdatesHeld -= 1 }
        return body()
    }

    private func currentGeometry(_ view: LoomView) -> Geometry? {
        let version = view.runtime.value(of: "channelsVersion")?.asInt ?? -1
        if let geometry, geometry.version == version { return geometry }
        geometry = Geometry(view.runtime, version: version)
        return geometry
    }

    private func placement(_ view: LoomView, _ reading: Reading) -> Placement? {
        currentGeometry(view)?.placement(reading)
    }

    private func visibleRange(_ view: LoomView, scroll: Element) -> ClosedRange<CGFloat>? {
        let bottomInset = CGFloat(view.runtime.value(of: "bottomInset")?.asDouble ?? 0)
        let height = scroll.frame.height - scroll.contentInsetTop - bottomInset
        guard height > 0 else { return nil }
        return scroll.scrollOffset.y ... scroll.scrollOffset.y + height
    }

    private func followOffset(_ view: LoomView, scroll: Element, _ reading: Reading) -> CGFloat? {
        guard let placement = placement(view, reading), let visible = visibleRange(view, scroll: scroll) else { return nil }
        let wanted = placement.follow + Self.pillHeight / 2 - (visible.upperBound - visible.lowerBound) * Self.followAnchor
        return min(max(0, wanted), max(0, scroll.contentSize.height - scroll.frame.height))
    }

    private func follow(_ view: LoomView, _ reading: Reading, animated: Bool, smoothed: Bool = false) {
        guard attached, held == nil, let scroll = channelsScroll(in: view), let target = followOffset(view, scroll: scroll, reading) else { return }
        if smoothed { trackChannels(view, scroll: scroll, to: target) }
        else { moveChannels(view, scroll: scroll, to: target, duration: animated ? Self.jumpDuration : 0) }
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
        motion = .ease(from: from, to: target, start: ProcessInfo.processInfo.systemUptime, duration: duration)
        startMotion(view)
    }

    private func trackChannels(_ view: LoomView, scroll: Element, to target: CGFloat) {
        if NewsFeedTrace.enabled, abs(target - scroll.scrollOffset.y) > scroll.frame.height / 2 {
            NewsFeedTrace.log(String(format: "reading sidebar follow far: target %.1f offset %.1f version %d", target, scroll.scrollOffset.y, geometry?.version ?? -1))
        }
        if let anchor = directionAnchor {
            if abs(target - anchor) >= Self.directionStep {
                followDirection = target > anchor ? 1 : -1
                directionAnchor = target
            }
        } else {
            directionAnchor = target
        }
        if case let .ease(from, _, start, duration)? = motion, ProcessInfo.processInfo.systemUptime < start + duration {
            motion = .ease(from: from, to: target, start: start, duration: duration)
            return
        }
        guard abs(target - scroll.scrollOffset.y) > 0.25 else {
            if case .track? = motion { stopMotion() }
            return
        }
        guard abs(target - scroll.scrollOffset.y) < scroll.frame.height, !NewsMorphMotion.reducesMotion else {
            stopMotion()
            setList(view, scroll: scroll, to: target)
            return
        }
        if motion == nil { placedOffset = scroll.scrollOffset.y }
        motion = .track(to: target)
        startMotion(view)
    }

    private func setList(_ view: LoomView, scroll: Element, to target: CGFloat) {
        movingList = true
        if abs(target - scroll.scrollOffset.y) > 0.01 { view.scroll(scroll, toOffset: target, animated: false) }
        placedOffset = scroll.scrollOffset.y
        movingList = false
    }

    private func startMotion(_ view: LoomView) {
        if !motionFrames.isRunning { motionTime = ProcessInfo.processInfo.systemUptime }
        motionFrames.start(on: view) { [weak self, weak view] time in
            guard let self, let view else { return false }
            return self.stepMotion(view, at: time)
        }
    }

    private func stopMotion() {
        motion = nil
        motionFrames.stop()
    }

    private func stepMotion(_ view: LoomView, at time: TimeInterval) -> Bool {
        guard let motion, view.window != nil, let scroll = channelsScroll(in: view) else {
            self.motion = nil
            return false
        }
        let elapsed = min(0.05, max(0, time - motionTime))
        motionTime = time
        if held != nil { return true }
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
            if progress >= 1 { self.motion = nil; return false }
            return true
        case var .track(to):
            guard attached else { self.motion = nil; return false }
            if let current = latestReading, let target = followOffset(view, scroll: scroll, current) {
                to = target
            } else if abs(shifted) > 0.5 {
                to += shifted
            }
            self.motion = .track(to: to)
            let current = scroll.scrollOffset.y
            var next = abs(to - current) <= 0.25 ? to : current + (to - current) * CGFloat(1 - exp(-elapsed / Self.followTime))
            if followDirection != 0, (next - current) * followDirection < 0, abs(to - current) < Self.directionStep * 2 { next = current }
            setList(view, scroll: scroll, to: next)
            if next == to || next == current { self.motion = nil; return false }
            return true
        }
    }

    private func observeList(_ view: LoomView) {
        guard observedView !== view else { return }
        observedView = view
        view.addScrollObserver { [weak self, weak view] element in
            guard let self, let view, element === self.channelsScroll(in: view) else { return }
            if !self.movingList, !self.placementPending, self.attached, abs(element.scrollOffset.y - (self.placedOffset ?? -.greatestFiniteMagnitude)) > Self.userMoveThreshold, self.isUserMoving(view, scroll: element) {
                self.setAttached(false, String(format: "user scroll to %.1f, placed %.1f", element.scrollOffset.y, self.placedOffset ?? -1))
            }
            self.updateEdge()
        }
    }

    private func updateEdge() {
        guard !attached, let view, view.window != nil, let scroll = channelsScroll(in: view),
              let visible = visibleRange(view, scroll: scroll),
              let current = latestReading, let top = placement(view, current)?.top else {
            edgeValue.set(.null)
            return
        }
        let middle = top + Self.pillHeight / 2
        edgeValue.set(middle < visible.lowerBound ? .string("above") : (middle > visible.upperBound ? .string("below") : .null))
    }

    func scrollChannelsToTop() -> Bool {
        guard let view, view.window != nil, let scroll = channelsScroll(in: view) else { return false }
        guard scroll.scrollOffset.y > 0.5 else { return true }
        setAttached(false, "scroll to top")
        moveChannels(view, scroll: scroll, to: 0, duration: Self.revealDuration)
        updateEdge()
        return true
    }

    func revealReading() {
        guard let view, let scroll = channelsScroll(in: view), let current = latestReading,
              let target = followOffset(view, scroll: scroll, current) else { return }
        setAttached(true, "reveal")
        updateEdge()
        guard abs(target - scroll.scrollOffset.y) > 0.25 else { return }
        moveChannels(view, scroll: scroll, to: target, duration: Self.revealDuration)
    }
}

struct NewsHomeActions {
    let selectTab: (Int) -> Void
    var reloadFeed: (() -> Void)?
    var markAllRead: (() -> Void)?
    let setMode: (NewsDisplayMode) -> Void
    let search: (String) -> Void
    var searchState: ((Bool, Bool) -> Void)?
    var searchResponder: ((Bool) -> Void)?
}

enum NewsHomeChrome {
    static func headerHeight(_ standalone: Bool) -> CGFloat { standalone ? 102 : 136 }
    private static var usesModernChrome: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static func record(mode: NewsDisplayMode, hasReader: Bool = false, readerMode: NewsDisplayMode = .expanded) -> Value {
        .record(["mode": .int(mode.rawValue), "hasReader": .bool(hasReader), "readerMode": .int(readerMode.rawValue), "now": .int(Int(Date().timeIntervalSince1970) / 60 * 60), "tz": .int(TimeZone.current.secondsFromGMT())])
    }

    static func initialState(standalone: Bool) -> [String: Value] {
        ["modernChrome": .bool(usesModernChrome), "standalone": .bool(standalone), "headerHeight": .double(Double(headerHeight(standalone))), "searchTop": .int(standalone ? 54 : 90)]
    }
}
