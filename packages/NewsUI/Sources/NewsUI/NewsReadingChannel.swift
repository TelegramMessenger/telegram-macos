import LoomSignalBridge; import Foundation
import LoomApp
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
    private let edge = ValuePromise<Value>(.null, ignoreRepeated: true)
    private weak var observedView: (any LoomPageView)?
    private weak var view: (any LoomPageView)?
    private var stopFollowing: (() -> Void)?
    private var followedOffset: CGFloat = 0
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
    private var updatingHome = false
    private var followed: (version: Int?, goal: CGFloat?, shift: CGFloat) = (nil, nil, 0)
    private var homeUpdatesHeld = 0

    var tracker: NewsViewedTracker? {
        didSet {
            tracker?.isVisible = { [weak self] in
                self?.view?.window.map { Platform.current.application.windowState($0).isVisible } ?? false
            }
        }
    }

    deinit {
        motionFrames.stop()
        stopFollowing?()
    }

    private func channelsScroll(in view: any LoomPageView) -> (any LoomScrollMetrics)? { view.scrollView(Self.channelsScrollId) }

    private var latestReading: NewsReading? { Self.parsed(latest) }

    private static func parsed(_ reading: Value) -> NewsReading? {
        guard case let .record(record) = reading, let identity = record["identity"]?.asString else { return nil }
        return NewsReading(identity: identity, fraction: record["fraction"]?.asDouble ?? 0, page: record["page"]?.asInt, jumps: record["jump"]?.isTruthy == true, snaps: record["snap"]?.isTruthy == true)
    }

    func observeReading(in view: (any LoomPageView)?, update: @escaping (Value) -> Void) -> () -> Void {
        self.view = view
        return (value.get() |> deliverOnMainQueue).start(next: update).dispose
    }

    func observeReadingEdge(in view: (any LoomPageView)?, update: @escaping (Value) -> Void) -> () -> Void {
        if let view { observeList(view) }
        return (edge.get() |> deliverOnMainQueue).start(next: update).dispose
    }

    func noteUserScroll() { userInputUntil = ProcessInfo.processInfo.systemUptime + Self.userInputWindow }
    func expectPlacement() { tabs.expect() }
    func appeared() { placeIfPending() }
    func shown(_ identities: [String]) { tracker?.shown(identities) }

    func forgetReading() {
        latest = .null
        tabs.forget()
    }

    private func isUserMoving(_ view: any LoomPageView) -> Bool {
        if ProcessInfo.processInfo.systemUptime < userInputUntil { return true }
        guard Platform.current.input.pressedMouseButtons & 1 != 0, let window = view.window else { return false }
        return view.pageRect(id: Self.channelsScrollId)?.contains(view.convert(window.convertPoint(fromScreen: Platform.current.input.mouseLocation), from: nil)) == true
    }

    private func setAttached(_ value: Bool, _ reason: String) {
        guard attached != value else { return }
        attached = value
        if value { edge.set(.null) } else { stopMotion() }
        if NewsFeedTrace.enabled { NewsFeedTrace.log("reading sidebar \(value ? "attached" : "detached"): \(reason)") }
    }

    func homeUpdated() {
        guard !updatingHome else { return }
        updatingHome = true
        defer { updatingHome = false }
        if tabs.isPending { placeIfPending() } else { followHome() }
        if !attached, let view, let scroll = channelsScroll(in: view) { updateEdge(view, scroll) }
    }

    private func followHome() {
        guard let view, view.window != nil, let scroll = channelsScroll(in: view) else { return }
        let version = view.value(of: "channelsVersion")?.asInt, shift = channelsShift(view), goal = followOffset(view)
        if version != followed.version {
            let kept = attached && goal != nil ? (motion.placed ?? scroll.scrollOffset.y) + shift - followed.shift : scroll.scrollOffset.y
            motion.listMoved(to: kept)
            if abs(kept - scroll.scrollOffset.y) > 0.5 { setList(view, scroll: scroll, to: kept) }
        }
        (followed.version, followed.shift) = (version, shift)
        guard goal != followed.goal, ProcessInfo.processInfo.systemUptime >= relay.jumpsUntil else { return }
        followed.goal = goal
        if attached, let goal { trackChannels(view, scroll: scroll, to: goal) }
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
        if following == .jump {
            setAttached(true, "jump")
            updatingHome = true
            send(reading)
            updatingHome = false
            if let scroll = channelsScroll(in: view), let target = followOffset(view) {
                followed.goal = target
                moveChannels(view, scroll: scroll, to: target, duration: NewsReadingRelay.jumpDuration)
            }
        } else if sends {
            send(reading, coalesced: true)
        }
        if following == .glide { settleTimer.push(delay: Self.settleDelay) }
    }

    private static func snapped(_ reading: Value) -> Value {
        guard case var .record(record) = reading else { return reading }
        record["snap"] = .bool(true)
        return .record(record)
    }

    private func placeIfPending() {
        guard tabs.isPending, let view, view.window != nil, let scroll = channelsScroll(in: view) else { return }
        let tab = view.value(of: "page")?.asInt ?? 0
        guard !tabs.waits(on: tab) else { return }
        guard scroll.frame.height > 0, latestReading != nil, let target = followOffset(view) else {
            if scroll.frame.height > 0, let saved = tabs.savedOffset(on: tab), abs(scroll.scrollOffset.y - saved) > 0.25 {
                moveChannels(view, scroll: scroll, to: saved, duration: 0)
            }
            return
        }
        setAttached(true, "placement")
        tabs.placed(on: tab)
        (followed.version, followed.shift) = (view.value(of: "channelsVersion")?.asInt, channelsShift(view))
        moveChannels(view, scroll: scroll, to: target, duration: 0)
        settleTimer.push(delay: Self.settleDelay)
        if NewsFeedTrace.enabled {
            NewsFeedTrace.log(String(format: "reading sidebar placed tab %d offset %.1f", tab, scroll.scrollOffset.y))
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

    private func followOffset(_ view: any LoomPageView) -> CGFloat? { view.value(of: "readingGoal")?.asDouble.map { CGFloat($0) } }

    private func channelsShift(_ view: any LoomPageView) -> CGFloat { CGFloat(view.value(of: "channelsShift")?.asDouble ?? 0) }

    private func updateEdge(_ view: any LoomPageView, _ scroll: any LoomScrollMetrics) {
        let seen = view.value(of: "readingSeen")?.asList?.compactMap(\.asDouble) ?? [], offset = Double(scroll.scrollOffset.y)
        edge.set(seen.count != 2 || offset >= seen[0] && offset <= seen[1] ? .null : .string(offset > seen[1] ? "above" : "below"))
    }

    private func moveChannels(_ view: any LoomPageView, scroll: any LoomScrollMetrics, to target: CGFloat, duration: Double) {
        apply(motion.move(to: target, from: scroll.scrollOffset.y, height: scroll.frame.height, duration: NewsMorphMotion.reducesMotion ? 0 : duration, at: PlatformClock.now), view, scroll: scroll)
    }

    private func trackChannels(_ view: any LoomPageView, scroll: any LoomScrollMetrics, to target: CGFloat) {
        if NewsFeedTrace.enabled, abs(target - scroll.scrollOffset.y) > scroll.frame.height / 2 {
            NewsFeedTrace.log(String(format: "reading sidebar follow far: target %.1f offset %.1f version %d", target, scroll.scrollOffset.y, followed.version ?? -1))
        }
        apply(motion.track(to: target, from: scroll.scrollOffset.y, height: scroll.frame.height, animated: !NewsMorphMotion.reducesMotion, at: PlatformClock.now), view, scroll: scroll)
    }

    private func apply(_ step: NewsReadingMotion.Step, _ view: any LoomPageView, scroll: any LoomScrollMetrics) {
        switch step {
        case .hold: break
        case .stop: motionFrames.stop()
        case .run: startMotion(view)
        case let .place(target):
            motionFrames.stop()
            setList(view, scroll: scroll, to: target)
        }
    }

    private func setList(_ view: any LoomPageView, scroll: any LoomScrollMetrics, to target: CGFloat) {
        movingList = true
        if abs(target - scroll.scrollOffset.y) > 0.01 { view.scrollRows(in: Self.channelsScrollId, to: target, animated: false) }
        motion.placed = channelsScroll(in: view)?.scrollOffset.y
        movingList = false
    }

    private func startMotion(_ view: any LoomPageView) {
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

    private func stepMotion(_ view: any LoomPageView, at time: TimeInterval) -> Bool {
        guard view.window != nil, let scroll = channelsScroll(in: view) else {
            motion.stop()
            return false
        }
        let (offset, runs) = motion.step(at: time, offset: scroll.scrollOffset.y, isAttached: attached) { followOffset(view) }
        if let offset { setList(view, scroll: scroll, to: offset) }
        return runs
    }

    private func observeList(_ view: any LoomPageView) {
        guard observedView !== view else { return }
        observedView = view
        stopFollowing?()
        followedOffset = channelsScroll(in: view)?.scrollOffset.y ?? 0
        stopFollowing = view.followScrolls { [weak self, weak view] in
            guard let self, let view, let scroll = self.channelsScroll(in: view), scroll.scrollOffset.y != self.followedOffset else { return }
            self.followedOffset = scroll.scrollOffset.y
            if !self.movingList, !self.tabs.isPending, self.attached, self.motion.isMoved(to: scroll.scrollOffset.y), self.isUserMoving(view) {
                self.setAttached(false, String(format: "user scroll to %.1f, placed %.1f", scroll.scrollOffset.y, self.motion.placed ?? -1))
            }
            if !self.attached { self.updateEdge(view, scroll) }
        }
    }

    func scrollChannelsToTop() -> Bool {
        guard let view, view.window != nil, let scroll = channelsScroll(in: view) else { return false }
        guard scroll.scrollOffset.y > 0.5 else { return true }
        setAttached(false, "scroll to top")
        moveChannels(view, scroll: scroll, to: 0, duration: Self.revealDuration)
        return true
    }

    func revealReading() {
        guard let view, let scroll = channelsScroll(in: view), latestReading != nil, let target = followOffset(view) else { return }
        setAttached(true, "reveal")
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
