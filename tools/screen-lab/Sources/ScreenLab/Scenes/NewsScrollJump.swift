import AppKit
import QuartzCore
import Postbox
import TelegramCore
import NewsUI
import TelegramContext
import InputDataUI
import LoomCore
@_spi(LoomBench) import LoomUI

enum NewsScrollJump {
    struct Reading {
        let key: Int
        let identity: String
        let laid: Double
        let shown: Double
    }

    static func readerParts(_ host: NewsGateScene.NewsHost) -> (view: LoomView, scroll: Element)? {
        guard let view = host.bench.loomView(.reader), let id = host.bench.scrollId(.reader), let scroll = view.scrollElement(id: id) else { return nil }
        return (view, scroll)
    }

    static func rowTops(_ view: LoomView, _ scroll: Element, key: Int) -> (laid: Double, shown: Double)? {
        guard let row = view.element(id: "news_row_\(key)") else { return nil }
        let laid = Double(view.rect(of: row).minY - view.rect(of: scroll).minY)
        let shown: Double
        if let layer = NewsReadingProgress.layer(of: row), let scrollLayer = NewsReadingProgress.layer(of: scroll) {
            shown = Double(NewsReadingProgress.presentedRect(layer, upTo: view.layer).minY - NewsReadingProgress.presentedRect(scrollLayer, upTo: view.layer).minY)
        } else {
            shown = laid
        }
        return (laid, shown)
    }

    static func readingRow(_ host: NewsGateScene.NewsHost, fraction: Double = 1.0 / 3.0) -> Reading? {
        guard let (view, scroll) = readerParts(host) else { return nil }
        let inset = Double(host.bench.readerInsetTop)
        let line = inset + (Double(scroll.frame.height) - inset) * fraction
        for (key, identity) in host.bench.readerPostKeys(top: -.greatestFiniteMagnitude, bottom: .greatestFiniteMagnitude) {
            guard let row = view.element(id: "news_row_\(key)") else { continue }
            let rect = view.rect(of: row)
            let top = Double(rect.minY - view.rect(of: scroll).minY)
            if top <= line, top + Double(rect.height) > line, let tops = rowTops(view, scroll, key: key) {
                return Reading(key: key, identity: identity, laid: tops.laid, shown: tops.shown)
            }
        }
        return nil
    }

    static func visiblePosts(_ host: NewsGateScene.NewsHost) -> [(key: Int, identity: String, top: Double, height: Double)] {
        guard let (view, scroll) = readerParts(host) else { return [] }
        var result: [(key: Int, identity: String, top: Double, height: Double)] = []
        for (key, identity) in host.bench.readerPostKeys(top: -.greatestFiniteMagnitude, bottom: .greatestFiniteMagnitude) {
            guard let row = view.element(id: "news_row_\(key)") else { continue }
            let rect = view.rect(of: row)
            result.append((key, identity, Double(rect.minY - view.rect(of: scroll).minY), Double(rect.height)))
        }
        return result.sorted { $0.top < $1.top }
    }

    static func editMessages(_ context: any AccountContextProtocol, ids: [MessageId], transform: @escaping (String) -> String) {
        guard !ids.isEmpty else { return }
        var done = false
        let disposable = context.account.postbox.transaction { transaction -> Void in
            for id in ids {
                transaction.updateMessage(id, update: { current in
                    let forwardInfo = current.forwardInfo.map(StoreMessageForwardInfo.init)
                    return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: forwardInfo, authorId: current.author?.id, text: transform(current.text), attributes: current.attributes, media: current.media))
                })
            }
        }.start(completed: { done = true })
        _ = Measure.spin(until: { done }, timeout: 5)
        disposable.dispose()
    }

    static let longTail = "\n\nAn added paragraph that makes the post taller by several lines of text, so the row above the reading line grows when the edit lands in the feed and every row below it would move if nothing held the reading position in place."

    static func still(_ name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, settle: Double = 2.0, event: () -> Void) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        guard let (view, scroll) = readerParts(host), let start = readingRow(host) else {
            step.notes.append("no reading row")
            step.set("gate", 0)
            return step
        }
        let offsetBefore = Double(scroll.scrollOffset.y)
        var worstLaid = 0.0
        var worstShown = 0.0
        var steps = 0
        var lastShown: Double?
        var frames = 0
        clock.onFrame = { _ in
            guard let tops = rowTops(view, scroll, key: start.key) else { return }
            frames += 1
            worstLaid = max(worstLaid, abs(tops.laid - start.laid))
            worstShown = max(worstShown, abs(tops.shown - start.shown))
            if let lastShown, abs(tops.shown - lastShown) > 1 {
                steps += 1
            }
            lastShown = tops.shown
        }
        event()
        NewsGateScene.spin(settle)
        clock.onFrame = nil
        let end = rowTops(view, scroll, key: start.key)
        step.set("frames", Double(frames))
        step.set("worstLaidPt", worstLaid)
        step.set("worstShownPt", worstShown)
        step.set("stepsOver1", Double(steps))
        step.set("finalPt", end.map { $0.laid - start.laid } ?? -9999)
        step.set("offsetDelta", Double(scroll.scrollOffset.y) - offsetBefore)
        step.set("gate", end != nil && worstLaid <= 1 && worstShown <= 1 ? 1 : 0)
        step.notes.append("reading \(start.identity) key \(start.key) at \(Int(start.laid))")
        return step
    }

    static func momentum(_ name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, speed: Double, during: (() -> Void)?) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        guard let (view, scroll) = readerParts(host), let start = readingRow(host) else {
            step.notes.append("no reading row")
            step.set("gate", 0)
            return step
        }
        var lastShown: Double?
        var biggest = 0.0
        var steps: [Double] = []
        clock.onFrame = { _ in
            guard let tops = rowTops(view, scroll, key: start.key) else { return }
            if let lastShown {
                let delta = tops.shown - lastShown
                steps.append(delta)
                biggest = max(biggest, abs(delta))
            }
            lastShown = tops.shown
        }
        var remainder = 0.0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole)) else { return }
            view.scrollWheel(with: event, scrolling: scroll)
        }
        send(.began, 0)
        for _ in 0 ..< 6 {
            send(.changed, speed / 60)
            NewsGateScene.spin(1.0 / 60)
        }
        send(.ended, 0)
        send(.momentumBegan, speed / 60)
        var velocity = speed
        var fired = false
        let momentumStart = CACurrentMediaTime()
        while velocity > 20 {
            velocity *= 0.95
            send(.momentumChanged, velocity / 60)
            NewsGateScene.spin(1.0 / 60)
            if !fired, CACurrentMediaTime() - momentumStart > 0.15, let during {
                fired = true
                during()
            }
        }
        send(.momentumEnded, 0)
        NewsGateScene.spin(1.5)
        clock.onFrame = nil
        let typical = steps.map { abs($0) }.sorted()
        let median = typical.isEmpty ? 0 : typical[typical.count / 2]
        step.set("frames", Double(steps.count))
        step.set("biggestStepPt", biggest)
        step.set("medianStepPt", median)
        step.set("gate", biggest <= max(40, speed / 30) ? 1 : 0)
        step.notes.append("tracked \(start.identity) key \(start.key)")
        return step
    }

    static func drag(_ name: String, host: NewsGateScene.NewsHost, clock: NewsGateClock, perFrame: Double, frames: Int, momentum: Double = 0, wheel: Bool = false, during: (() -> Void)? = nil) -> NewsGateStep {
        var step = NewsGateStep(name: name)
        guard let (view, scroll) = readerParts(host) else {
            step.notes.append("no reader")
            step.set("gate", 0)
            return step
        }
        NewsTraceMonitor.resetScrollJumps()
        let offsetBefore = Double(scroll.scrollOffset.y)
        var remainder = 0.0
        func send(_ kind: LabWheel.Kind, _ distance: Double) {
            remainder += distance
            let whole = remainder.rounded(.towardZero)
            remainder -= whole
            guard let event = LabWheel.event(kind, dy: Int32(-whole), continuous: !wheel) else { return }
            NewsTraceMonitor.noteScrollInput(event)
            view.scrollWheel(with: event, scrolling: scroll)
        }
        if wheel {
            for index in 0 ..< frames {
                send(.phaseless, perFrame)
                NewsGateScene.spin(1.0 / 30)
                if index == frames / 3 {
                    during?()
                }
            }
        } else {
            send(.began, 0)
            for index in 0 ..< frames {
                send(.changed, perFrame)
                NewsGateScene.spin(1.0 / 60)
                if index == frames / 3 {
                    during?()
                }
            }
            send(.ended, 0)
            if momentum != 0 {
                send(.momentumBegan, momentum / 60)
                var velocity = momentum
                while abs(velocity) > 20 {
                    velocity *= 0.95
                    send(.momentumChanged, velocity / 60)
                    NewsGateScene.spin(1.0 / 60)
                }
                send(.momentumEnded, 0)
            }
        }
        NewsGateScene.spin(1.5)
        let jumps = NewsTraceMonitor.scrollJumps
        step.set("travel", Double(scroll.scrollOffset.y) - offsetBefore)
        step.set("jumps", Double(jumps.count))
        step.set("worstJumpPt", jumps.worst)
        step.set("visualJumps", Double(jumps.visual))
        step.set("worstVisualJumpPt", jumps.worstVisual)
        step.set("jumpGate", jumps.count == 0 ? 1 : 0)
        return step
    }

    static func place(_ host: NewsGateScene.NewsHost, identity: String, top: CGFloat) {
        guard let (view, scroll) = readerParts(host), let rect = host.bench.readerRowRect(identity: identity) else { return }
        view.scroll(scroll, toOffset: rect.minY + host.bench.readerInsetTop - top, animated: false)
        NewsGateScene.spin(1.5)
    }

    static func latest(host: NewsGateScene.NewsHost, clock: NewsGateClock, identities: [String]) -> NewsGateStep {
        var step = NewsGateStep(name: "latest.sidebar")
        guard let (reader, readerScroll) = readerParts(host), let home = host.bench.homeView, let channels = home.scrollElement(id: "channelsScroll"), identities.count > 80 else {
            step.notes.append("no reader or channel list")
            step.set("gate", 0)
            return step
        }
        place(host, identity: identities[70], top: 200)
        NewsGateScene.spin(1.0)
        let listBefore = Double(channels.scrollOffset.y)
        let readerBefore = Double(readerScroll.scrollOffset.y)
        var shown: [Double] = []
        var biggest = 0.0
        var last: Double?
        clock.onFrame = { _ in
            let value = Double(NewsGateScene.displayedOffset(home, channels))
            shown.append(value)
            if let last {
                biggest = max(biggest, abs(value - last))
            }
            last = value
        }
        host.bench.readerOpenNewPosts()
        NewsGateScene.spin(1.5)
        clock.onFrame = nil
        let listAfter = Double(channels.scrollOffset.y)
        let travel = abs(listAfter - listBefore)
        let deltas = zip(shown, shown.dropFirst()).map { $0.1 - $0.0 }.filter { abs($0) > 0.25 }
        let moving = deltas.count
        let easedBiggest = deltas.dropFirst().map { abs($0) }.max() ?? 0
        step.set("readerFrom", readerBefore)
        step.set("readerTo", Double(readerScroll.scrollOffset.y))
        step.set("listFrom", listBefore)
        step.set("listTo", listAfter)
        step.set("listTravelPt", travel)
        step.set("biggestFrameStepPt", biggest)
        step.set("movingFrames", Double(moving))
        step.set("biggestEasedStepPt", easedBiggest)
        let viewport = Double(channels.frame.height)
        step.set("gate", travel < 1 || (moving >= 8 && easedBiggest < viewport * 0.3) ? 1 : 0)
        _ = reader
        return step
    }

    static func sidebarFling(host: NewsGateScene.NewsHost, clock: NewsGateClock, peak: Double, direction: Double, name: String, hoverAt: CGFloat? = nil) -> NewsGateStep {
        guard let home = host.bench.homeView, let channels = home.scrollElement(id: "channelsScroll") else {
            var step = NewsGateStep(name: name)
            step.notes.append("no channel list")
            return step
        }
        var hovered: Int?
        var hovers = 0
        var hoverTimer: Timer?
        if let hoverAt, let screen = host.bench.homeScreen, let list = NewsGateScene.mainList(home) {
            let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in
                let y = channels.scrollOffset.y + hoverAt - (list.layoutParent?.frame.minY ?? 0)
                let offsets = list.rowOffsets
                let heights = list.rowHeightList
                guard let index = offsets.indices.first(where: { offsets[$0] <= y && $0 < heights.count && offsets[$0] + heights[$0] > y }),
                      let items = home.runtime.value(of: "channelList")?.asList, index < items.count,
                      case let .record(record) = items[index], let rowKey = record["rowKey"]?.asInt, rowKey != hovered else { return }
                if let previous = hovered {
                    _ = screen.handle("channelHover", [.int(previous), .bool(false)])
                }
                hovered = rowKey
                hovers += 1
                _ = screen.handle("channelHover", [.int(rowKey), .bool(true)])
            }
            RunLoop.main.add(timer, forMode: .common)
            hoverTimer = timer
        }
        let target = NewsGateScene.FlingTarget(name: name, view: home, scroll: channels, direction: direction, placeholders: { [] }, pageArrival: {})
        var step = NewsGateScene.fling(target, clock: clock, peak: peak)
        hoverTimer?.invalidate()
        if hoverAt != nil {
            step.set("hoverEnters", Double(hovers))
        }
        return step
    }

    static func run(out: String?) -> Bool {
        Bootstrap.install()
        LabImageDecoder.install()
        ChatHistoryScene.prepare()
        _ = NewsGateContent.installed
        guard let context = LabAccount.context else { return false }
        LoomView.framesIgnoreOcclusion = true
        var steps: [NewsGateStep] = []
        func report(_ step: NewsGateStep) {
            print(step.line)
            fflush(stdout)
            steps.append(step)
        }
        let window = PerfSide.window(NSSize(width: NewsGateScene.sidebarWidth + NewsGateScene.readerWidth, height: NewsGateScene.height), index: 0)
        if let screen = NSScreen.main {
            window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20))
        }
        window.orderFrontRegardless()
        guard let root = window.contentView else { return false }
        let clock = NewsGateClock()
        clock.start(root)
        defer {
            clock.stop()
            window.close()
        }
        guard let stored = NewsGateFixture.store(context: context, total: 560, forYouCount: 400) else { return false }
        let host = NewsGateScene.NewsHost(context: context)
        host.attach(to: root)
        guard Measure.spin(until: { host.hasContent }, timeout: 8) else {
            print("news-scroll-jump: no content")
            return false
        }
        NewsGateScene.spin(1.5)
        let only = ProcessInfo.processInfo.environment["NEWS_SCROLL_JUMP_ONLY"] ?? ""
        let identities = host.bench.readerPostIdentities()
        let spare = stored.pages.flatMap { $0 }
        if only.isEmpty || only.contains("still") {
            place(host, identity: identities[120], top: 260)
            report(still("still.idle", host: host, clock: clock) {})
            let visible = visiblePosts(host)
            if let first = visible.first(where: { $0.top < 0 && $0.top + $0.height > 0 }) ?? visible.first {
                report(still("still.editTopRow.grow", host: host, clock: clock) {
                    editMessages(context, ids: host.bench.readerMessageIds(identity: first.identity)) { $0 + longTail }
                })
            }
            let above = visible.filter { $0.top + $0.height <= 0 }.suffix(4).map(\.identity)
            report(still("still.editAbove.grow", host: host, clock: clock) {
                editMessages(context, ids: above.flatMap { host.bench.readerMessageIds(identity: $0) }) { $0 + longTail }
            })
            report(still("still.editAbove.shrink", host: host, clock: clock) {
                editMessages(context, ids: above.flatMap { host.bench.readerMessageIds(identity: $0) }) { $0.replacingOccurrences(of: longTail, with: "") }
            })
            if let reading = readingRow(host) {
                let below = visible.filter { $0.top > Double(reading.laid) + 1 }.prefix(2).map(\.identity)
                report(still("still.editBelow.grow", host: host, clock: clock) {
                    editMessages(context, ids: below.flatMap { host.bench.readerMessageIds(identity: $0) }) { $0 + longTail }
                })
            }
            report(still("still.prepend10", host: host, clock: clock, settle: 3.0) {
                host.bench.prependForYou(Array(spare.prefix(10)))
            })
            report(still("still.prepend10.again", host: host, clock: clock, settle: 3.0) {
                host.bench.prependForYou(Array(spare.dropFirst(10).prefix(10)))
            })
            place(host, identity: identities[140], top: -12)
            if let reading = readingRow(host) {
                let rows = visiblePosts(host)
                if let upper = rows.last(where: { $0.top + $0.height <= reading.laid + 1 && $0.top + $0.height > 0 }) {
                    report(still("still.editRowAboveLine.grow", host: host, clock: clock) {
                        editMessages(context, ids: host.bench.readerMessageIds(identity: upper.identity)) { "One added line\nTwo added line\nThree added line\n" + $0 }
                    })
                }
                let around = rows.prefix(12).map(\.identity)
                report(still("still.updateMany.prepend", host: host, clock: clock, settle: 3.0) {
                    editMessages(context, ids: around.flatMap { host.bench.readerMessageIds(identity: $0) }) { $0 + " " }
                    host.bench.prependForYou(Array(spare.dropFirst(30).prefix(10)))
                })
            }
            let current = host.bench.readerPostIdentities()
            place(host, identity: current[min(current.count - 1, 150)], top: 260)
            report(momentum("momentum.control", host: host, clock: clock, speed: 900, during: nil))
            place(host, identity: current[min(current.count - 1, 150)], top: 260)
            report(momentum("momentum.prepend10", host: host, clock: clock, speed: 900) {
                host.bench.prependForYou(Array(spare.dropFirst(20).prefix(10)))
            })
            let visibleNow = visiblePosts(host)
            let aboveNow = visibleNow.filter { $0.top + $0.height <= 0 }.suffix(3).map(\.identity)
            report(momentum("momentum.editAbove", host: host, clock: clock, speed: 900) {
                editMessages(context, ids: aboveNow.flatMap { host.bench.readerMessageIds(identity: $0) }) { $0 + longTail }
            })
        }
        if only.isEmpty || only.contains("scroll") {
            let current = host.bench.readerPostIdentities()
            place(host, identity: current[min(current.count - 1, 220)], top: 260)
            report(drag("scroll.trackpad.up", host: host, clock: clock, perFrame: -14, frames: 240))
            report(drag("scroll.trackpad.down", host: host, clock: clock, perFrame: 14, frames: 240))
            report(drag("scroll.fling.down", host: host, clock: clock, perFrame: 40, frames: 6, momentum: 3000))
            report(drag("scroll.fling.up", host: host, clock: clock, perFrame: -40, frames: 6, momentum: -3000))
            place(host, identity: current[min(current.count - 1, 300)], top: 120)
            report(drag("scroll.wheel.up", host: host, clock: clock, perFrame: -4, frames: 60, wheel: true))
            place(host, identity: current[min(current.count - 1, 260)], top: 260)
            let visibleNow = visiblePosts(host)
            let aboveNow = visibleNow.filter { $0.top + $0.height <= 0 }.suffix(3).map(\.identity)
            report(drag("scroll.trackpad.up.editAbove", host: host, clock: clock, perFrame: -6, frames: 120) {
                editMessages(context, ids: aboveNow.flatMap { host.bench.readerMessageIds(identity: $0) }) { $0 + longTail }
            })
            report(drag("scroll.trackpad.down.prepend", host: host, clock: clock, perFrame: 6, frames: 120) {
                host.bench.prependForYou(Array(spare.dropFirst(40).prefix(10)))
            })
        }
        if only.isEmpty || only.contains("latest") {
            report(latest(host: host, clock: clock, identities: host.bench.readerPostIdentities()))
        }
        if only.isEmpty || only.contains("fling") {
            if let home = host.bench.homeView, let channels = home.scrollElement(id: "channelsScroll") {
                home.scroll(channels, toOffset: 0, animated: false)
                NewsGateScene.spin(1.0)
            }
            let peak = Double(ProcessInfo.processInfo.environment["NEWS_SCROLL_JUMP_PEAK"] ?? "") ?? 8000
            report(sidebarFling(host: host, clock: clock, peak: peak, direction: -1, name: "sidebar.fling.down"))
            report(sidebarFling(host: host, clock: clock, peak: peak, direction: 1, name: "sidebar.fling.up"))
            report(sidebarFling(host: host, clock: clock, peak: peak, direction: -1, name: "sidebar.fling.down.hover", hoverAt: 300))
            report(sidebarFling(host: host, clock: clock, peak: peak, direction: 1, name: "sidebar.fling.up.hover", hoverAt: 300))
        }
        if let out {
            let payload: [String: Any] = ["date": ISO8601DateFormatter().string(from: Date()), "steps": steps.map(\.json)]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: URL(fileURLWithPath: out))
            }
        }
        let failed = steps.contains { step in step.values.contains { $0.0 == "gate" && $0.1 == 0 } }
        print("news-scroll-jump result \(failed ? "FAIL" : "PASS")")
        return !failed
    }
}
