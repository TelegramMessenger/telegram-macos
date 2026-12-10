import Cocoa
import LoomCore
import LoomUI

#if DEBUG || LOOM_BENCH
final class NewsScrollJumps {
    static let shared = NewsScrollJumps()

    static let tolerance: CGFloat = 2
    private static let eventCapacity = 768
    private static let wheelWindow: CFTimeInterval = 0.15
    private static let shownEvents = 48

    private final class Entry {
        weak var probe: NewsScrollJumpProbe?

        init(_ probe: NewsScrollJumpProbe) {
            self.probe = probe
        }
    }

    private var entries: [Entry] = []
    private var events: [(seq: Int, text: String)] = []
    private(set) var sequence = 0
    private var monitor: Any?
    private(set) var lastWheel: CFTimeInterval = 0
    private(set) var wheelTotal: CGFloat = 0
    private(set) var wheelPhase = "none"
    private(set) var jumps = 0
    private(set) var worstJump: CGFloat = 0

    var isActive: Bool { !entries.isEmpty }

    func register(_ probe: NewsScrollJumpProbe) {
        entries.removeAll { $0.probe == nil }
        entries.append(Entry(probe))
        installWheelMonitor()
        NewsFeedHitches.shared.start()
    }

    func note(_ text: String) {
        guard !entries.isEmpty else { return }
        sequence += 1
        if events.count >= NewsScrollJumps.eventCapacity {
            events.removeFirst(events.count / 2)
        }
        events.append((sequence, text))
    }

    func events(after seq: Int) -> String {
        var parts: [(text: String, count: Int)] = []
        var dropped = 0
        for event in events where event.seq > seq {
            if let last = parts.last, last.text == event.text {
                parts[parts.count - 1].count += 1
            } else {
                parts.append((event.text, 1))
            }
        }
        if parts.count > NewsScrollJumps.shownEvents {
            dropped = parts.count - NewsScrollJumps.shownEvents
            parts.removeFirst(dropped)
        }
        let shown = parts.map { $0.count > 1 ? "\($0.text) x\($0.count)" : $0.text }.joined(separator: ", ")
        return dropped > 0 ? "... \(dropped) earlier, \(shown)" : shown
    }

    var wheelActive: Bool {
        CACurrentMediaTime() - lastWheel < NewsScrollJumps.wheelWindow
    }

    private(set) var visualJumps = 0
    private(set) var worstVisualJump: CGFloat = 0

    func countVisual(_ size: CGFloat) {
        visualJumps += 1
        worstVisualJump = max(worstVisualJump, abs(size))
    }

    func countJump(_ size: CGFloat) {
        jumps += 1
        worstJump = max(worstJump, abs(size))
    }

    func resetCounts() {
        jumps = 0
        worstJump = 0
        visualJumps = 0
        worstVisualJump = 0
    }

    func tick() {
        guard !entries.isEmpty else { return }
        for entry in entries {
            entry.probe?.frameEnded()
        }
    }

    func activeScroll() -> String? {
        for entry in entries {
            if let description = entry.probe?.activeDescription() {
                return description
            }
        }
        return nil
    }

    private func installWheelMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.noteWheel(event)
            return event
        }
    }

    func noteWheel(_ event: NSEvent) {
        lastWheel = CACurrentMediaTime()
        wheelTotal += -(event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10)
        if !event.momentumPhase.isEmpty {
            wheelPhase = "momentum"
        } else if event.phase.isEmpty {
            wheelPhase = "wheel"
        } else {
            wheelPhase = "trackpad"
        }
    }
}

final class NewsScrollJumpProbe {
    private struct Sample {
        let time: CFTimeInterval
        let offset: CGFloat
        let visual: CGFloat
        let key: Value?
        let index: Int
        let top: CGFloat
        let content: CGFloat
        let maxOffset: CGFloat
        let heights: [CGFloat]
        let records: [Value]
        let seq: Int
        let wheel: CGFloat
    }

    private enum Interval {
        case user
        case work(String)
        case frame
        case programmatic
    }

    private weak var list: NewsFeedList?
    private weak var lazyList: Element?
    private let name: String
    private var last: Sample?
    private var depth = 0
    private var bracket: String?
    private var userStep: (delta: CGFloat, at: CFTimeInterval)?
    private static let frameSpacing: CFTimeInterval = 0.012
    private var shown: (time: CFTimeInterval, key: Value, screen: CGFloat, velocity: CGFloat?, seq: Int)?
    private var tracked: (key: Value?, top: CGFloat?, visual: CGFloat)?

    static func make(name: String) -> NewsScrollJumpProbe? {
        guard NewsFeedTrace.enabled else { return nil }
        return NewsScrollJumpProbe(name: name)
    }

    private init(name: String) {
        self.name = name
    }

    func attach(_ list: NewsFeedList) {
        self.list = list
        NewsScrollJumps.shared.register(self)
    }

    func begin(_ label: @autoclosure () -> String) {
        if depth == 0 {
            measure(.frame)
            bracket = label()
            NewsScrollJumps.shared.note("\(name) \(bracket ?? "")")
        }
        depth += 1
    }

    func end() {
        guard depth > 0 else { return }
        depth -= 1
        guard depth == 0 else { return }
        measure(.work(bracket ?? "work"))
        bracket = nil
    }

    func scrollStep(applying: Bool) {
        guard depth == 0 else { return }
        if applying, isUserActive {
            measure(.user)
        } else {
            measure(applying ? .programmatic : .frame)
        }
    }

    func scrollWorkEnded() {
        guard depth == 0 else { return }
        measure(.work("scroll work"))
    }

    func frameEnded() {
        guard depth == 0 else { return }
        measure(.frame)
        checkPresented()
    }

    private func checkPresented() {
        guard let now = last, let key = now.key else {
            shown = nil
            return
        }
        var velocity: CGFloat?
        let gliding = glides
        if let previous = shown, now.time - previous.time < NewsScrollJumpProbe.frameSpacing {
            return
        }
        if gliding, let previous = shown, let tracked, tracked.key == previous.key, let top = tracked.top {
            let interval = now.time - previous.time
            let screen = top - tracked.visual
            let step = screen - previous.screen
            if interval > 0.001 {
                velocity = step / CGFloat(interval)
                if let speed = previous.velocity, interval < 0.25 {
                    let expected = speed * CGFloat(interval)
                    let deviation = step - expected
                    if abs(deviation) > max(16, abs(expected) * 0.5) {
                        NewsScrollJumps.shared.countVisual(deviation)
                        NewsFeedTrace.log("VJUMP \(name) Δ\(signed(deviation)) shown step \(signed(step)) expected \(signed(expected)) in \(String(format: "%.1f", interval * 1000)) ms speed \(Int(speed)) pt/s anchor \(describe(previous.key)) screen \(f(previous.screen))->\(f(screen)) visual \(f(tracked.visual)) model \(f(now.offset)) glide \(NewsScrollJumps.shared.wheelPhase) ran [\(NewsScrollJumps.shared.events(after: previous.seq))]")
                    }
                }
            }
        }
        shown = (now.time, key, now.top - now.visual, velocity, now.seq)
    }

    func activeDescription() -> String? {
        guard let list, list.view?.window != nil, isUserActive, let last else { return nil }
        return "\(name) offset \(Int(last.offset)) \(glides ? "glide" : NewsScrollJumps.shared.wheelPhase)"
    }

    private var isUserActive: Bool {
        guard let list else { return false }
        return NewsScrollJumps.shared.wheelActive || list.isUserScrolling || NSEvent.pressedMouseButtons != 0 || glides
    }

    private var glides: Bool {
        guard let list, let view = list.view, let scroll = list.feedScroll, let content = view.scrollContentLayers(of: scroll).first else { return false }
        return content.animation(forKey: LoomView.glideAnimationKey) != nil
    }

    private func findLazyList(_ view: LoomView, _ scroll: Element) -> Element? {
        if let cached = lazyList, NewsScrollJumpProbe.isInside(cached, scroll) {
            return cached
        }
        let found = view.runtime.lazyForEaches.first { NewsScrollJumpProbe.isInside($0, scroll) }
        lazyList = found
        return found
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

    private static func key(at index: Int, slots: [Element?]?, records: [Value], view: LoomView) -> Value? {
        if let slots, index < slots.count, let row = slots[index], let key = view.runtime.rowKey(of: row) {
            return key
        }
        guard index < records.count else { return nil }
        if case let .record(record) = records[index] {
            return record["key"]
        }
        return records[index]
    }

    private func read(tracking key: Value?, hint: Int) -> (sample: Sample, trackedTop: CGFloat?, trackedIndex: Int?)? {
        guard let list, let view = list.view, view.window != nil, let scroll = list.feedScroll, scroll.frame.height > 0,
              let lazy = findLazyList(view, scroll) else { return nil }
        let offsets = lazy.rowOffsets
        let heights = lazy.rowHeightList
        guard !offsets.isEmpty, offsets.count == heights.count else { return nil }
        let parent = lazy.layoutParent?.frame.minY ?? 0
        let offset = scroll.scrollOffset.y
        var visual = offset
        if let content = view.scrollContentLayers(of: scroll).first, content.animationKeys()?.isEmpty == false, let presented = content.presentation() {
            visual = -presented.position.y
        }
        let records = list.publishedRecords
        let slots = lazy.lazyRows
        var trackedTop: CGFloat?
        var trackedIndex: Int?
        if let key, let index = view.runtime.lazyIndex(of: key, in: lazy, hint: hint), index < offsets.count {
            trackedTop = parent + offsets[index]
            trackedIndex = index
        }
        let visibleTop = offset + list.contentInsets.top - parent
        var low = 0
        var high = offsets.count
        while low < high {
            let mid = (low + high) / 2
            if offsets[mid] < visibleTop - 0.5 {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var anchor = min(low, offsets.count - 1)
        if anchor > 0, offsets[anchor] >= visibleTop + scroll.frame.height - list.contentInsets.top {
            anchor -= 1
        }
        while anchor < offsets.count - 1, heights[anchor] <= 0.5 {
            anchor += 1
        }
        let anchorKey = NewsScrollJumpProbe.key(at: anchor, slots: slots, records: records, view: view)
        let sample = Sample(time: CACurrentMediaTime(), offset: offset, visual: visual, key: anchorKey, index: anchor, top: parent + offsets[anchor],
                            content: scroll.contentSize.height, maxOffset: scroll.maxScrollOffset,
                            heights: heights, records: records, seq: NewsScrollJumps.shared.sequence, wheel: NewsScrollJumps.shared.wheelTotal)
        return (sample, trackedTop, trackedIndex)
    }

    private func measure(_ interval: Interval) {
        guard let current = read(tracking: last?.key, hint: last?.index ?? 0) else {
            last = nil
            tracked = nil
            return
        }
        tracked = (last?.key, current.trackedTop, current.sample.visual)
        defer { last = current.sample }
        guard let previous = last, previous.key != nil else { return }
        let now = current.sample
        guard let trackedTop = current.trackedTop else {
            if previous.key != nil, abs(now.offset - previous.offset) > NewsScrollJumps.tolerance || abs(now.content - previous.content) > NewsScrollJumps.tolerance {
                NewsFeedTrace.log("\(name) anchor \(describe(previous.key)) gone, offset \(f(previous.offset))->\(f(now.offset)) content \(f(previous.content))->\(f(now.content)) ran [\(NewsScrollJumps.shared.events(after: previous.seq))]")
            }
            return
        }
        let docShift = trackedTop - previous.top
        let offsetShift = now.offset - previous.offset
        let screenShift = docShift - offsetShift
        let input = now.wheel - previous.wheel
        var expectedUser: CGFloat = 0
        var unexplained = screenShift
        switch interval {
        case .user:
            if abs(docShift) <= NewsScrollJumps.tolerance {
                userStep = (offsetShift, now.time)
                return
            }
            if let step = userStep, now.time - step.at < 0.05 {
                expectedUser = step.delta
            } else {
                expectedUser = input
            }
            unexplained = screenShift + expectedUser
            guard abs(unexplained) > NewsScrollJumps.tolerance + abs(expectedUser) * 0.35 else { return }
        case .work, .frame:
            guard abs(unexplained) > NewsScrollJumps.tolerance else { return }
        case .programmatic:
            guard abs(unexplained) > NewsScrollJumps.tolerance, abs(docShift) > NewsScrollJumps.tolerance else { return }
        }
        let intended = list?.recentProgrammaticScroll(within: 1.0)
        let isMove: Bool
        switch interval {
        case let .work(label):
            isMove = label.hasPrefix("mode switch")
        case .programmatic:
            isMove = intended.map { NewsScrollJumpProbe.movesOnPurpose($0) } ?? false
        case .user, .frame:
            isMove = false
        }
        if !isMove {
            NewsScrollJumps.shared.countJump(unexplained)
        }
        let kind: String
        switch interval {
        case .user:
            kind = "user"
        case let .work(label):
            kind = label
        case .frame:
            kind = "frame"
        case .programmatic:
            kind = "programmatic"
        }
        var flags: [String] = []
        if previous.offset <= 0.5 || now.offset <= 0.5 {
            flags.append("edge top")
        }
        if now.offset >= now.maxOffset - 0.5 {
            flags.append("edge end")
        }
        if glides {
            flags.append("glide")
        }
        if let intended {
            flags.append("last programmatic \(intended)")
        }
        let drift = previous.key.flatMap { list?.modelScreenTop(key: $0) }.map { " model drift \(f(trackedTop - now.offset - $0))" } ?? ""
        let above = heightChangesAbove(previous: previous, now: now, trackedIndex: current.trackedIndex ?? now.index)
        let ms = (now.time - previous.time) * 1000
        NewsFeedTrace.log("\(isMove ? "MOVE" : "JUMP") \(name) Δ\(signed(unexplained)) kind \(kind) user \(signed(expectedUser)) input \(signed(input)) \(NewsScrollJumps.shared.wheelPhase) in \(String(format: "%.1f", ms)) ms offset \(f(previous.offset))->\(f(now.offset)) (\(signed(offsetShift))) visual \(f(previous.visual))->\(f(now.visual)) anchor \(describe(previous.key)) index \(previous.index)->\(current.trackedIndex ?? -1) doc \(f(previous.top))->\(f(trackedTop)) (\(signed(docShift))) screen \(f(previous.top - previous.offset))->\(f(trackedTop - now.offset))\(drift) content \(f(previous.content))->\(f(now.content)) (\(signed(now.content - previous.content)))\(flags.isEmpty ? "" : " [\(flags.joined(separator: ", "))]") above {\(above)} ran [\(NewsScrollJumps.shared.events(after: previous.seq))]")
    }

    private static func movesOnPurpose(_ reason: String) -> Bool {
        let purposeful = ["scroll to", "jump", "latest", "selection focus", "warm focus"]
        return purposeful.contains { reason.hasPrefix($0) }
    }

    private func heightChangesAbove(previous: Sample, now: Sample, trackedIndex: Int) -> String {
        guard let view = list?.view else { return "" }
        func keyed(_ sample: Sample, upTo end: Int) -> [String: CGFloat] {
            var result: [String: CGFloat] = [:]
            let limit = min(end, sample.heights.count, sample.records.count)
            guard limit > 0 else { return result }
            for index in 0 ..< limit {
                let key = NewsScrollJumpProbe.key(at: index, slots: nil, records: sample.records, view: view)
                result[key.map(NewsScrollJumpProbe.keyText) ?? "#\(index)"] = sample.heights[index]
            }
            return result
        }
        let before = keyed(previous, upTo: previous.index)
        let after = keyed(now, upTo: trackedIndex)
        var changed: [(key: String, old: CGFloat, new: CGFloat)] = []
        for (key, height) in after {
            if let old = before[key], abs(old - height) > 0.5 {
                changed.append((key, old, height))
            }
        }
        changed.sort { abs($0.new - $0.old) > abs($1.new - $1.old) }
        let inserted = after.keys.filter { before[$0] == nil }
        let deleted = before.keys.filter { after[$0] == nil }
        var parts: [String] = []
        if !changed.isEmpty {
            let total = changed.reduce(CGFloat(0)) { $0 + $1.new - $1.old }
            parts.append("heights \(changed.count) total \(signed(total)): " + changed.prefix(6).map { "\(rowName($0.key)) \(f($0.old))->\(f($0.new))" }.joined(separator: " "))
        }
        if !inserted.isEmpty {
            let total = inserted.reduce(CGFloat(0)) { $0 + (after[$1] ?? 0) }
            parts.append("inserted \(inserted.count) \(signed(total)): " + inserted.prefix(4).map(rowName).joined(separator: " "))
        }
        if !deleted.isEmpty {
            let total = deleted.reduce(CGFloat(0)) { $0 + (before[$1] ?? 0) }
            parts.append("deleted \(deleted.count) -\(f(total)): " + deleted.prefix(4).map(rowName).joined(separator: " "))
        }
        return parts.joined(separator: "; ")
    }

    private func rowName(_ key: String) -> String {
        guard let list, let int = Int(key), let row = list.rows.row(forKey: int) else { return key }
        if let post = row as? NewsPostRowItem {
            return "\(key)=\(post.post.identity)"
        }
        return "\(key)=\(row.stableId)"
    }

    private func describe(_ key: Value?) -> String {
        guard let key else { return "-" }
        return rowName(NewsScrollJumpProbe.keyText(key))
    }

    private static func keyText(_ key: Value) -> String {
        key.asInt.map(String.init) ?? "\(key)"
    }

    private func f(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    private func signed(_ value: CGFloat) -> String {
        String(format: "%+.1f", Double(value))
    }
}
#else
final class NewsScrollJumpProbe {
    static func make(name: String) -> NewsScrollJumpProbe? { nil }
    @inline(__always) func attach(_ list: NewsFeedList) {}
    @inline(__always) func begin(_ label: @autoclosure () -> String) {}
    @inline(__always) func end() {}
    @inline(__always) func scrollStep(applying: Bool) {}
    @inline(__always) func scrollWorkEnded() {}
}
#endif

@inline(__always) func newsJumpNote(_ text: @autoclosure () -> String) {
    #if DEBUG || LOOM_BENCH
    guard NewsScrollJumps.shared.isActive else { return }
    NewsScrollJumps.shared.note(text())
    #endif
}
