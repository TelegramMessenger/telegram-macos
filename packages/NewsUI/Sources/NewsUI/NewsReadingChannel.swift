import LoomSignalBridge; import Foundation
import LoomCore
import PlatformServices
import LoomUI
import SwiftSignalKit
import NewsRules

final class NewsReadingChannel {
    private static let channelsScrollId = "channelsScroll"
    private static let revealDuration: Double = 0.3
    private static let settleDelay: Double = 0.12
    private static let userInputWindow: Double = 0.35

    private let value = ValuePromise<Value>(.null, ignoreRepeated: true)
    private let edgeValue = ValuePromise<Value>(.null, ignoreRepeated: true)
    private weak var observedView: LoomView?
    private weak var view: LoomView?
    private var relay = NewsReadingRelay()
    private var latest: Value = .null
    private lazy var settleTimer = NewsDeadlineTimer { [weak self] in
        guard let self else { return }
        self.send(self.tabs.isPending ? Self.snapped(self.latest) : self.latest)
    }
    private var tabs = NewsReadingTabs()
    private var attached = true
    private var movingList = false
    private var motion = NewsReadingMotion()
    private let motionFrames = DisplayTicker(beforeTick: NewsViewUpdates.joinRunLoopCommit)
    private var userInputUntil: TimeInterval = 0
    private var runs: NewsReadingRuns?
    private var updatingHome = false
    private var followedRuns: NewsReadingRuns?
    private var homeUpdatesHeld = 0
    private var held: (key: String, shown: CGFloat, from: CGFloat)?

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

    private var latestReading: NewsReading? { Self.parsed(latest) }

    private static func parsed(_ reading: Value) -> NewsReading? {
        guard case let .record(record) = reading, let identity = record["identity"]?.asString else { return nil }
        return NewsReading(identity: identity, fraction: record["fraction"]?.asDouble ?? 0, page: record["page"]?.asInt, jumps: record["jump"]?.isTruthy == true, snaps: record["snap"]?.isTruthy == true)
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
    func expectPlacement() { tabs.expect() }
    func appeared() { placeIfPending() }
    func shown(_ identities: [String]) { tracker?.shown(identities) }

    func forgetReading() {
        latest = .null
        tabs.forget()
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
        if tabs.isPending { placeIfPending() } else { followListChange() }
    }

    private func applyListShift(_ view: LoomView, scroll: Element, shift: CGFloat, residual: CGFloat) {
        if let target = motion.listMoved(by: shift, residual: residual, at: scroll.scrollOffset.y) { setList(view, scroll: scroll, to: target) }
    }

    private func followListChange() {
        guard let view, view.window != nil, let scroll = channelsScroll(in: view) else { return }
        guard let runs = currentRuns(view) else {
            if held != nil {
                held = nil
                view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            }
            return
        }
        guard runs.version != followedRuns?.version else { return }
        let previous = followedRuns
        followedRuns = runs
        defer { updateEdge() }
        if let held {
            self.held = nil
            view.setScrollPosition(nil, in: scroll, updateImmediately: false)
            let kept = scroll.scrollOffset.y - held.from
            let residual = Self.shownTop(view, scroll: scroll, key: held.key).map { $0 - held.shown } ?? 0
            if NewsFeedTrace.enabled {
                NewsFeedTrace.log(String(format: "reading sidebar list version %d: Loom kept %.1f, laid-out residual %.1f", runs.version, kept, residual))
            }
            applyListShift(view, scroll: scroll, shift: kept, residual: residual)
            return
        }
        guard attached, let previous, let current = latestReading,
              let before = previous.placement(current), let after = runs.placement(current) else { return }
        let moved = after.top - before.top
        let kept = motion.kept(at: scroll.scrollOffset.y)
        let residual = moved - kept
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d: run moved %.1f, Loom kept %.1f, residual %.1f", runs.version, moved, kept, residual))
        }
        applyListShift(view, scroll: scroll, shift: moved, residual: residual)
    }

    func channelsReplaced() {
        guard attached, !tabs.isPending, let view, view.window != nil, let scroll = channelsScroll(in: view),
              let previous = followedRuns, let current = latestReading else { return }
        let version = view.runtime.value(of: "channelsVersion")?.asInt ?? -1
        guard version != previous.version, let next = Self.readRuns(view.runtime, version: version),
              let before = previous.run(identity: current.identity), let after = next.run(identity: current.identity),
              let shown = Self.shownTop(view, scroll: scroll, key: before.key) else { return }
        runs = next
        held = (key: after.key, shown: shown, from: scroll.scrollOffset.y)
        motion.placed = scroll.scrollOffset.y
        view.setScrollPosition(LoomView.LoomScrollPosition(key: .string(after.key), offset: shown), in: scroll, updateImmediately: false)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar list version %d held %@ at %.1f", version, after.key, shown))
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
        tabs.willSwitch(to: tab, offset: view.flatMap(channelsScroll)?.scrollOffset.y)
    }

    func publish(_ reading: Value) {
        latest = reading
        tracker?.reading(latestReading?.identity)
        if tabs.isPending {
            if relay.snaps(latestReading) { send(Self.snapped(reading)) }
            placeIfPending()
            settleTimer.push(delay: Self.settleDelay)
            return
        }
        guard let view, view.window != nil, let current = latestReading else {
            send(reading)
            return
        }
        let (sends, following) = relay.take(current, at: ProcessInfo.processInfo.systemUptime)
        if sends { send(reading, coalesced: !current.jumps) }
        if current.jumps { setAttached(true, "jump") }
        if following == .jump { follow(view, current, animated: true) }
        if sends { updateEdge() }
        guard following == .glide else { return }
        follow(view, current, animated: false, smoothed: true)
        settleTimer.push(delay: Self.settleDelay)
    }

    private static func snapped(_ reading: Value) -> Value {
        guard case var .record(record) = reading else { return reading }
        record["snap"] = .bool(true)
        return .record(record)
    }

    private func placeIfPending() {
        guard tabs.isPending, let view, view.window != nil, let scroll = channelsScroll(in: view) else { return }
        let tab = view.runtime.value(of: "page")?.asInt ?? 0
        guard !tabs.waits(on: tab) else { return }
        guard scroll.frame.height > 0, let current = latestReading, (current.page ?? tab) == tab,
              let placement = currentRuns(view)?.placement(current) else {
            if scroll.frame.height > 0, let saved = tabs.savedOffset(on: tab), abs(scroll.scrollOffset.y - saved) > 0.25 {
                moveChannels(view, scroll: scroll, to: saved, duration: 0)
            }
            return
        }
        setAttached(true, "placement")
        followedRuns = currentRuns(view)
        tabs.placed(on: tab)
        follow(view, current, animated: false)
        settleTimer.push(delay: Self.settleDelay)
        updateEdge()
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar placed tab %d ordinal %d offset %.1f", tab, placement.ordinal, scroll.scrollOffset.y))
        }
    }

    private func send(_ reading: Value, coalesced: Bool = false) {
        relay.sent = Self.parsed(reading)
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

    private static func readRuns(_ runtime: LoomRuntime, version: Int) -> NewsReadingRuns? {
        guard case let .list(items)? = runtime.value(of: "channelList"), case let .list(itemY)? = runtime.value(of: "itemY"),
              case let .list(identities)? = runtime.value(of: "postIdentities"), let postCount = runtime.value(of: "postCount")?.asInt,
              items.count == itemY.count else { return nil }
        let runs: [NewsReadingRuns.Run] = zip(items, itemY).compactMap { item, y in
            guard case let .record(fields) = item, fields["kind"]?.asString == "channel",
                  let first = fields["first"]?.asInt, let last = fields["last"]?.asInt, let top = y.asDouble else { return nil }
            return NewsReadingRuns.Run(first: first, last: last, top: NewsReadingViewport.pillInset + CGFloat(top), key: fields["key"]?.asString ?? "")
        }
        return NewsReadingRuns(version: version, runs: runs, identities: identities.map(\.asString), postCount: postCount, rowHeight: NewsRowMeasurement.channelHeight)
    }

    private func currentRuns(_ view: LoomView) -> NewsReadingRuns? {
        let version = view.runtime.value(of: "channelsVersion")?.asInt ?? -1
        if runs?.version != version { runs = Self.readRuns(view.runtime, version: version) }
        return runs
    }

    private func viewport(_ view: LoomView, scroll: Element) -> NewsReadingViewport? {
        NewsReadingViewport(offset: scroll.scrollOffset.y, height: scroll.frame.height, topInset: scroll.contentInsetTop,
                            bottomInset: CGFloat(view.runtime.value(of: "bottomInset")?.asDouble ?? 0), contentHeight: scroll.contentSize.height)
    }

    private func followOffset(_ view: LoomView, scroll: Element, _ reading: NewsReading) -> CGFloat? {
        guard let placement = currentRuns(view)?.placement(reading) else { return nil }
        return viewport(view, scroll: scroll)?.followOffset(placement)
    }

    private func follow(_ view: LoomView, _ reading: NewsReading, animated: Bool, smoothed: Bool = false) {
        guard attached, held == nil, let scroll = channelsScroll(in: view), let target = followOffset(view, scroll: scroll, reading) else { return }
        if smoothed { trackChannels(view, scroll: scroll, to: target) }
        else { moveChannels(view, scroll: scroll, to: target, duration: animated ? NewsReadingRelay.jumpDuration : 0) }
    }

    private func moveChannels(_ view: LoomView, scroll: Element, to target: CGFloat, duration: Double) {
        apply(motion.move(to: target, from: scroll.scrollOffset.y, height: scroll.frame.height, duration: NewsMorphMotion.reducesMotion ? 0 : duration, at: PlatformClock.now), view, scroll: scroll)
    }

    private func trackChannels(_ view: LoomView, scroll: Element, to target: CGFloat) {
        if NewsFeedTrace.enabled, abs(target - scroll.scrollOffset.y) > scroll.frame.height / 2 {
            NewsFeedTrace.log(String(format: "reading sidebar follow far: target %.1f offset %.1f version %d", target, scroll.scrollOffset.y, runs?.version ?? -1))
        }
        apply(motion.track(to: target, from: scroll.scrollOffset.y, height: scroll.frame.height, animated: !NewsMorphMotion.reducesMotion, at: PlatformClock.now), view, scroll: scroll)
    }

    private func apply(_ step: NewsReadingMotion.Step, _ view: LoomView, scroll: Element) {
        switch step {
        case .hold: break
        case .stop: motionFrames.stop()
        case .run: startMotion(view)
        case let .place(target):
            motionFrames.stop()
            setList(view, scroll: scroll, to: target)
        }
    }

    private func setList(_ view: LoomView, scroll: Element, to target: CGFloat) {
        movingList = true
        if abs(target - scroll.scrollOffset.y) > 0.01 { view.scroll(scroll, toOffset: target, animated: false) }
        motion.placed = scroll.scrollOffset.y
        movingList = false
    }

    private func startMotion(_ view: LoomView) {
        if !motionFrames.isRunning { motion.begin(at: PlatformClock.now) }
        motionFrames.start(on: view) { [weak self, weak view] time in
            guard let self, let view else { return false }
            return self.stepMotion(view, at: time)
        }
    }

    private func stopMotion() {
        motion.stop()
        motionFrames.stop()
    }

    private func stepMotion(_ view: LoomView, at time: TimeInterval) -> Bool {
        guard view.window != nil, let scroll = channelsScroll(in: view) else {
            motion.stop()
            return false
        }
        let (offset, runs) = motion.step(at: time, offset: scroll.scrollOffset.y, isHeld: held != nil, isAttached: attached) {
            latestReading.flatMap { followOffset(view, scroll: scroll, $0) }
        }
        if let offset { setList(view, scroll: scroll, to: offset) }
        return runs
    }

    private func observeList(_ view: LoomView) {
        guard observedView !== view else { return }
        observedView = view
        view.addScrollObserver { [weak self, weak view] element in
            guard let self, let view, element === self.channelsScroll(in: view) else { return }
            if !self.movingList, !self.tabs.isPending, self.attached, self.motion.isMoved(to: element.scrollOffset.y), self.isUserMoving(view, scroll: element) {
                self.setAttached(false, String(format: "user scroll to %.1f, placed %.1f", element.scrollOffset.y, self.motion.placed ?? -1))
            }
            self.updateEdge()
        }
    }

    private func updateEdge() {
        guard !attached, let view, view.window != nil, let scroll = channelsScroll(in: view),
              let viewport = viewport(view, scroll: scroll), let current = latestReading,
              let edge = currentRuns(view)?.placement(current).flatMap(viewport.edge) else {
            edgeValue.set(.null)
            return
        }
        edgeValue.set(.string(edge.rawValue))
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
    static var usesModernChrome: Bool { if #available(macOS 26.0, *) { true } else { false } }
    #if os(Android)
    static let fillsScreen = true
    #else
    static let fillsScreen = false
    #endif

    static func record(mode: NewsDisplayMode, hasReader: Bool = false, readerMode: NewsDisplayMode = .expanded) -> Value {
        .record(["mode": .int(mode.rawValue), "hasReader": .bool(hasReader), "readerMode": .int(readerMode.rawValue), "now": .int(Int(Date().timeIntervalSince1970) / 60 * 60), "tz": .int(TimeZone.current.secondsFromGMT())])
    }
}
