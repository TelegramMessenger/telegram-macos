import AppKit
import MachO
import ChatHistoryModel
import ChatUI
import LoomUI
import InputDataUI
import InputView
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

enum ChatFloatingAvatarsBench {
    private typealias Controller = ChatController<LabAccountContext>

    private static let group = ChatBubbleLoomBench.group(7_770_301, title: "Avatar Group")
    private static let members = [ChatHistoryLoomBench.user(7_770_311, "Alice", "Run"),
                                  ChatHistoryLoomBench.user(7_770_312, "Bob", "Swap"),
                                  ChatHistoryLoomBench.user(7_770_313, "Carol", "Tail")]
    private static let size = NSSize(width: 600, height: 800)
    private static let tolerance: CGFloat = 0.5
    private static let baseTimestamp: Int32 = {
        let day = DateComponents(year: 2025, month: 11, day: 27, hour: 12)
        return Int32(Calendar(identifier: .gregorian).date(from: day)!.timeIntervalSince1970)
    }()
    private static let environment = ProcessInfo.processInfo.environment
    private static let verbose = environment["FLOATAV_VERBOSE"] == "1"

    private struct Fixture {
        let peerId: PeerId
        let accountId: PeerId
        let count: Int32

        func id(_ value: Int32) -> MessageId {
            MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: value)
        }

        func author(_ value: Int32) -> PeerId? {
            if value <= 40 {
                return members[Int(value) % 2].id
            }
            if value <= 80 {
                return members[0].id
            }
            switch (value - 81) % 10 {
            case 0, 1, 2: return members[0].id
            case 3, 4: return members[1].id
            case 5: return nil
            default: return members[2].id
            }
        }

        func isHole(_ value: Int32) -> Bool {
            value > count - 40 && value < count - 25 && value % 7 == 0
        }

        func message(_ value: Int32, author: PeerId?? = nil, text: String? = nil) -> StoreMessage {
            let authorId = author ?? self.author(value)
            let words = String(repeating: "words ", count: Int(value % 5) * 4)
            return StoreMessage(id: id(value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                timestamp: baseTimestamp + value, flags: authorId == nil ? [] : [.Incoming], tags: [], globalTags: [],
                                localTags: [], forwardInfo: nil, authorId: authorId ?? accountId,
                                text: text ?? "Avatar bench message \(value) \(words)", attributes: [], media: photos.isEmpty || value % 6 != 0 ? [] : [photos[1 + value % 24]].compactMap { $0 })
        }

        func seed(_ postbox: Postbox, holeTop: Int32 = 0) -> Bool {
            transact(postbox) { transaction in
                _ = transaction.addMessages((holeTop + 1 ... count).filter { !isHole($0) }.map { message($0) }, location: .UpperHistoryBlock)
                transaction.removeHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: holeTop + 1 ... Int32.max)
                transaction.setMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud, anchor: .id(count))
                transaction.resetIncomingReadStates([peerId: [
                    Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count, maxOutgoingReadId: count, maxKnownId: count, count: 0, markedUnread: false)
                ]])
                return transaction.getMessage(id(count)) != nil
            } == true
        }
    }

    struct Check {
        var runs = 0
        var avatars = 0
        var extra = 0
        var missing = 0
        var maxError: CGFloat = 0
        var hitMisses = 0
        var detail = ""

        var passed: Bool { extra == 0 && missing == 0 && hitMisses == 0 }

        mutating func merge(_ other: Check) {
            runs = max(runs, other.runs)
            avatars = max(avatars, other.avatars)
            extra = max(extra, other.extra)
            missing = max(missing, other.missing)
            maxError = max(maxError, other.maxError)
            hitMisses = max(hitMisses, other.hitMisses)
            if detail.isEmpty, !other.passed { detail = other.detail }
        }
    }

    static func evaluate(_ probe: ChatFloatingAvatarBenchProbe) -> Check {
        var runs: [[ChatFloatingAvatarBenchProbe.Row]] = []
        var current: [ChatFloatingAvatarBenchProbe.Row] = []
        for row in probe.rows {
            if row.floats, let last = current.last, last.authorId == row.authorId {
                current.append(row)
                continue
            }
            if !current.isEmpty { runs.append(current) }
            current = row.floats ? [row] : []
        }
        if !current.isEmpty { runs.append(current) }

        let viewport = probe.viewport
        let line = viewport.minY + probe.bottomGap
        var expected: [(y: CGFloat, run: [ChatFloatingAvatarBenchProbe.Row])] = []
        for run in runs {
            guard let newest = run.first, let oldest = run.last else { continue }
            let bottom = newest.frame.minY + 3
            let top = oldest.frame.maxY - 3
            let y = max(bottom, min(line, top - 36))
            if y < viewport.maxY, y + 36 > viewport.minY {
                expected.append((y, run))
            }
        }
        let visible = probe.avatars.filter { $0.frame.minY < viewport.maxY && $0.frame.maxY > viewport.minY }
        var used = Set<Int>()
        var check = Check(runs: expected.count, avatars: visible.count)
        check.hitMisses = probe.hitMisses
        for value in expected {
            var best: (index: Int, error: CGFloat)?
            for (index, avatar) in visible.enumerated() where !used.contains(index) {
                let error = abs(avatar.frame.minY - value.y)
                if best == nil || error < best!.error { best = (index, error) }
            }
            if let best, best.error <= tolerance {
                used.insert(best.index)
                check.maxError = max(check.maxError, best.error)
            } else {
                check.missing += 1
                let error = best?.error ?? .infinity
                check.maxError = max(check.maxError, error)
                if check.detail.isEmpty {
                    check.detail = String(format: "missing run msgs=%@ expectedY=%.1f nearestErr=%.1f", run(value.run), value.y, error)
                }
            }
        }
        check.extra = visible.enumerated().filter { !used.contains($0.offset) && $0.element.opacity > 0.5 }.count
        if verbose {
            print("floatav     expected=" + expected.map { String(format: "%.1f", $0.y) }.joined(separator: ",") + " avatars=" + visible.map { String(format: "%.1f@%.2f", $0.frame.minY, $0.opacity) }.joined(separator: ","))
        }
        if check.extra > 0, check.detail.isEmpty {
            let stray = visible.enumerated().filter { !used.contains($0.offset) }.map { String(format: "%.1f", $0.element.frame.minY) }
            check.detail = "extra avatars at y=" + stray.joined(separator: ",")
        }
        return check
    }

    private static func run(_ rows: [ChatFloatingAvatarBenchProbe.Row]) -> String {
        let ids = rows.compactMap { $0.messageId?.id }
        guard let first = ids.last, let last = ids.first else { return "?" }
        return "\(first)…\(last)"
    }

    private static func transact<T>(_ postbox: Postbox, _ body: @escaping (Transaction) -> T) -> T? {
        var result: T?
        let disposable = (postbox.transaction(body) |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        guard Measure.spin(until: { result != nil }, timeout: 10) else { return nil }
        return result
    }

    private static func settled(_ controller: Controller, window: NSWindow, extra: () -> Bool = { true }) -> Bool {
        Measure.spin(until: {
            window.displayIfNeeded()
            guard controller.benchmarkHistoryStatus?.isComplete == true, extra() else { return false }
            Measure.finishPass()
            return controller.benchmarkHistoryStatus?.isComplete == true && extra()
        }, timeout: 30)
    }

    private static func probe(_ controller: Controller) -> Check? {
        controller.benchmarkFloatingAvatars().map(evaluate)
    }

    private static var photos: [Int32: TelegramMediaImage] = [:]
    private static var failures: [String] = []
    private static var results: [String] = []

    private static func record(_ name: String, _ check: Check?, frames: Int = 1) {
        guard let check else {
            failures.append(name)
            print("floatav check=\(name) probe=unavailable")
            return
        }
        if !check.passed { failures.append(name) }
        if check.hitMisses > 0 { print("floatav miss \(name) \(Controller.benchmarkFloatingAvatarMissDetail)") }
        let line = String(format: "floatav check=%@ frames=%d runs=%d avatars=%d extra=%d missing=%d maxErr=%.2f hitMisses=%d passed=%@ %@",
                          name, frames, check.runs, check.avatars, check.extra, check.missing, check.maxError, check.hitMisses, check.passed ? "yes" : "no", check.detail)
        results.append(line)
        print(line)
        fflush(stdout)
    }

    private static func still(_ name: String, _ controller: Controller, window: NSWindow) {
        window.displayIfNeeded()
        Measure.finishPass()
        record(name, probe(controller))
    }

    private static func animated(_ name: String, _ controller: Controller, window: NSWindow, seconds: Double = 0.5, action: () -> Bool) {
        Controller.benchmarkFloatingAvatarMInstr = 0
        let meter = EventMeter()
        let (sample, applied) = Sample.take(action)
        let costs = meter.finish()
        guard applied else {
            failures.append(name)
            print("floatav check=\(name) action=failed")
            return
        }
        print(String(format: "floatav update=%@ mainMInstr=%.3f avatarsMInstr=%.3f ", name, sample.instructions, Controller.benchmarkFloatingAvatarMInstr) + costs.fields)
        var merged = Check()
        var frames = 0
        var first = true
        let shots = environment["FLOATAV_SHOTS"]
        let end = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < end {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 120))
            window.displayIfNeeded()
            CATransaction.flush()
            guard let check = probe(controller) else { continue }
            frames += 1
            if verbose || (!check.passed && first) {
                print(String(format: "floatav   frame %@[%d] runs=%d avatars=%d extra=%d missing=%d maxErr=%.2f %@", name, frames, check.runs, check.avatars, check.extra, check.missing, check.maxError, check.detail))
                if let shots, !check.passed, first {
                    ChatHistoryScene.render(controller.view, to: "\(shots)/floatav-\(name)-frame\(frames).png")
                }
                if !check.passed { first = false }
            }
            merged.merge(check)
        }
        _ = settled(controller, window: window)
        if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/floatav-\(name).png") }
        if let check = probe(controller) { merged.merge(check) }
        record(name, merged, frames: frames)
    }

    private static func glide(_ name: String, _ controller: Controller, window: NSWindow, reference: MessageId, seconds: Double = 0.8, moves: Bool = false, action: () -> Bool) {
        _ = settled(controller, window: window)
        guard let start = controller.benchmarkPresentedFrame(reference)?.minY else {
            failures.append(name)
            print("floatav glide=\(name) reference=missing")
            return
        }
        Controller.benchmarkFloatingAvatarMInstr = 0
        Controller.benchmarkFloatingAvatarLayouts = 0
        guard action() else {
            failures.append(name)
            print("floatav glide=\(name) action=failed")
            return
        }
        var samples: [(t: Double, y: CGFloat)] = []
        var trail: [String] = []
        var avatars = Check()
        var frames = 0
        let begin = CACurrentMediaTime()
        while CACurrentMediaTime() - begin < seconds {
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 120))
            window.displayIfNeeded()
            CATransaction.flush()
            guard let y = controller.benchmarkPresentedFrame(reference)?.minY else { continue }
            let t = CACurrentMediaTime() - begin
            if trail.count < 40, samples.last.map({ abs($0.y - y) > 0.01 }) ?? true {
                trail.append(String(format: "%.0f:%.1f", t * 1000, y - start))
            }
            samples.append((t, y))
            if let check = probe(controller) {
                frames += 1
                avatars.merge(check)
            }
        }
        _ = settled(controller, window: window)
        if let check = probe(controller) { avatars.merge(check) }
        record(name + "-avatars", avatars, frames: frames)
        guard let end = samples.last?.y else {
            failures.append(name)
            print("floatav glide=\(name) samples=none")
            return
        }
        let total = end - start
        let direction: CGFloat = total < 0 ? -1 : 1
        var previous = start
        var monotonic = true
        var maxStep: CGFloat = 0
        var leftAt: Double?
        var arrivedAt: Double?
        for sample in samples {
            if (sample.y - previous) * direction < -0.25 { monotonic = false }
            maxStep = max(maxStep, abs(sample.y - previous))
            previous = sample.y
            if leftAt == nil, abs(sample.y - start) > 0.25 { leftAt = sample.t }
            if arrivedAt == nil, leftAt != nil, abs(sample.y - end) <= 0.25 { arrivedAt = sample.t }
        }
        let movingMs = leftAt.map { left in ((arrivedAt ?? left) - left) * 1000 } ?? 0
        let frames60 = Int((movingMs / (1000.0 / 60)).rounded(.down)) + (leftAt == nil ? 0 : 1)
        let smooth = (!moves && abs(total) <= 0.5) || (monotonic && frames60 >= 8 && maxStep <= abs(total) * 0.35)
        if !smooth { failures.append(name) }
        let line = String(format: "floatav glide=%@ shiftPt=%.2f movingMs=%.0f frames60=%d maxStepPt=%.2f monotonic=%@ passed=%@ avatarLayouts=%d avatarsMInstr=%.3f trail=%@",
                          name, total, movingMs, frames60, maxStep, monotonic ? "yes" : "no", smooth ? "yes" : "no", Controller.benchmarkFloatingAvatarLayouts, Controller.benchmarkFloatingAvatarMInstr, trail.joined(separator: " "))
        results.append(line)
        print(line)
    }

    private static func flick(_ controller: Controller, window: NSWindow, dy: Int32, steps: Int = 8, during: (() -> Void)? = nil) -> Bool {
        _ = settled(controller, window: window)
        func pump(_ seconds: Double) {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
            }
            window.displayIfNeeded()
            CATransaction.flush()
        }
        guard let began = LabWheel.event(.began, dy: 0), controller.benchmarkScrollWheel(began) else { return false }
        for _ in 0 ..< steps {
            pump(1.0 / 120)
            guard let changed = LabWheel.event(.changed, dy: dy) else { return false }
            _ = controller.benchmarkScrollWheel(changed)
        }
        pump(1.0 / 120)
        guard let ended = LabWheel.event(.ended, dy: 0) else { return false }
        _ = controller.benchmarkScrollWheel(ended)
        if let during {
            pump(0.1)
            during()
        }
        let start = CACurrentMediaTime()
        while CACurrentMediaTime() - start < 3 {
            pump(1.0 / 60)
            if !controller.benchmarkGlideActive, CACurrentMediaTime() - start > 0.3 { break }
        }
        pump(0.3)
        return settled(controller, window: window)
    }

    private static func fling(_ name: String, _ controller: Controller, window: NSWindow, velocity: Double) {
        _ = settled(controller, window: window)
        let rate = 4.42
        let interval = 1.0 / 120
        var lastDistance = 0
        var merged = Check()
        var frames = 0
        var glideFrames = 0
        let measuresOnly = ProcessInfo.processInfo.environment["FLOATAV_FLING_MEASURE"] != nil
        func send(_ kind: LabWheel.Kind, _ dy: Int32) -> Bool {
            guard let event = LabWheel.event(kind, dy: dy) else { return false }
            return controller.benchmarkScrollWheel(event)
        }
        Controller.benchmarkFloatingAvatarMInstr = 0
        Controller.benchmarkFloatingAvatarLayouts = 0
        Controller.benchmarkFloatingAvatarFollows = 0
        Controller.benchmarkFloatingAvatarFollowInstalls = (0, 0)
        guard send(.began, 0), send(.ended, 0) else {
            record(name, nil)
            return
        }
        let startInstructions = Measure.counters().instructions
        let start = CACurrentMediaTime()
        for i in 1 ... 180 {
            let due = start + Double(i) * interval
            while CACurrentMediaTime() < due {
                RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
            }
            if i <= 100 {
                let distance = Int((velocity / rate * (1 - exp(-rate * Double(i) * interval))).rounded())
                let dy = Int32(distance - lastDistance)
                lastDistance = distance
                _ = send(i == 1 ? .momentumBegan : .momentumChanged, dy)
            } else if i == 101 {
                _ = send(.momentumEnded, 0)
            }
            window.displayIfNeeded()
            CATransaction.flush()
            if measuresOnly {
                frames += 1
                continue
            }
            if controller.benchmarkGlideActive { glideFrames += 1 }
            if let check = probe(controller) {
                merged.merge(check)
                frames += 1
            }
        }
        let flingMInstr = Measure.counters().instructions - startInstructions
        _ = settled(controller, window: window)
        if let check = probe(controller) { merged.merge(check) }
        record(name, merged, frames: frames)
        let installs = Controller.benchmarkFloatingAvatarFollowInstalls
        print(String(format: "floatav fling=%@ mainMInstr=%.1f frames=%d glideFrames=%d glides=%d layouts=%d follows=%d installs=%d shifts=%d avatarsMInstr=%.3f", name, flingMInstr, frames, glideFrames, 1, Controller.benchmarkFloatingAvatarLayouts, Controller.benchmarkFloatingAvatarFollows, installs.installs, installs.shifts, Controller.benchmarkFloatingAvatarMInstr))
    }

    private static func frame(_ window: NSWindow) {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 120))
        window.displayIfNeeded()
        CATransaction.flush()
    }

    private static func swipe(_ name: String, _ controller: Controller, window: NSWindow, id: MessageId) {
        var merged = Check()
        var frames = 0
        guard let rest = controller.benchmarkSwipePositions(id) else {
            failures.append(name)
            print("floatav check=\(name) positions=unavailable")
            return
        }
        var worst: CGFloat = 0
        var trace: [String] = []
        func compare(_ phase: String) -> CGFloat? {
            guard let now = controller.benchmarkSwipePositions(id) else { return nil }
            let row = now.row - rest.row
            let avatar = now.avatar - rest.avatar
            worst = max(worst, abs(row - avatar))
            if trace.count < 16 { trace.append(String(format: "%@%.1f/%.1f", phase, row, avatar)) }
            return row
        }
        for step in 1 ... 10 {
            guard controller.benchmarkSwipe(id, delta: -CGFloat(step) * 4) else {
                failures.append(name)
                print("floatav check=\(name) action=failed")
                return
            }
            frame(window)
            frame(window)
            _ = compare("d")
            if let check = probe(controller) {
                merged.merge(check)
                frames += 1
            }
        }
        let dragged = compare("D") ?? 0
        guard controller.benchmarkSwipeRelease(id) else {
            failures.append(name)
            print("floatav check=\(name) release=failed")
            return
        }
        var moving = 0
        let end = CACurrentMediaTime() + 0.4
        while CACurrentMediaTime() < end {
            frame(window)
            if let row = compare("r"), abs(row) > 0.5, abs(row) < abs(dragged) - 0.5 { moving += 1 }
            if let check = probe(controller) {
                merged.merge(check)
                frames += 1
            }
        }
        _ = settled(controller, window: window)
        _ = compare("s")
        if worst > tolerance || moving == 0 || abs(dragged) < 10 {
            merged.missing = max(merged.missing, 1)
            merged.detail = String(format: "swipe row/avatar x mismatch %.2f dragged=%.1f releaseFrames=%d trace=%@", worst, dragged, moving, trace.joined(separator: " "))
        }
        print(String(format: "floatav swipe=%@ dragged=%.1f releaseFrames=%d maxXError=%.2f", name, dragged, moving, worst))
        record(name, merged, frames: frames)
    }

    private static func sweep(_ name: String, _ controller: Controller, window: NSWindow, steps: Int, delta: CGFloat) -> Double {
        var merged = Check()
        for _ in 0 ..< steps {
            controller.benchmarkScroll(by: delta)
            Measure.finishPass()
            window.displayIfNeeded()
            CATransaction.flush()
            if let check = probe(controller) { merged.merge(check) }
        }
        record(name, merged, frames: steps)
        _ = settled(controller, window: window)
        Measure.pump(0.3)
        func bounds() -> String {
            controller.benchmarkHistoryContents().map { "\($0.originalIds.first?.id ?? 0)…\($0.originalIds.last?.id ?? 0)" } ?? "none"
        }
        let windowBefore = bounds()
        var instructions: [Double] = []
        Controller.benchmarkFloatingAvatarLayouts = 0
        Controller.benchmarkFloatingAvatarMInstr = 0
        for _ in 0 ..< steps {
            let (sample, _) = Sample.take {
                controller.benchmarkScroll(by: -delta)
                Measure.finishPass()
                window.displayIfNeeded()
                return true
            }
            instructions.append(sample.instructions)
        }
        if environment["FLOATAV_SWEEP_DUMP"] == "1" {
            print("floatav   sweep \(name) frames " + instructions.map { String(format: "%.3f", $0) }.joined(separator: ","))
        }
        instructions.sort()
        let median = instructions.isEmpty ? 0 : instructions[instructions.count / 2]
        let lowQuartile = instructions.isEmpty ? 0 : instructions[instructions.count / 4]
        let highQuartile = instructions.isEmpty ? 0 : instructions[instructions.count * 3 / 4]
        print(String(format: "floatav perf=%@-back steps=%d medianFrameMInstr=%.3f p25FrameMInstr=%.3f p75FrameMInstr=%.3f totalMInstr=%.2f layouts=%d avatarsMInstr=%.3f ", name, steps, median, lowQuartile, highQuartile, instructions.reduce(0, +), Controller.benchmarkFloatingAvatarLayouts, Controller.benchmarkFloatingAvatarMInstr) + "window=\(windowBefore)->\(bounds())")
        return median
    }

    private static func loadMore(_ name: String, _ controller: Controller, window: NSWindow, steps: Int, delta: CGFloat, onFrame: (Int) -> Void = { _ in }) -> Bool {
        var frames = 0
        var unavailable = 0
        var blinks = 0
        var loads = 0
        var worst = Check()
        var trace: [String] = []
        var bounds = controller.benchmarkHistoryContents().map { ($0.originalIds.first, $0.originalIds.last) }
        var loadFrame = -100
        let shots = environment["FLOATAV_SHOTS"]
        var shot = 0
        var samples: [(turn: Bool, count: Int, frame: Int, step: Int, time: Double)] = []
        var loadTurns = Set<Int>()
        var loadHazards = 0
        let exposureLimit = (Double(environment["FLOATAV_EXPOSURE_MS"] ?? "") ?? 8) / 1000
        var own = false
        var step = 0
        var lastIds = Set<ObjectIdentifier>()
        var replacedTurns = 0
        var undrawnSamples = 0
        func visibleAvatars() -> Int? {
            guard let presented = controller.benchmarkPresentedFloatingAvatars else { return nil }
            let viewport = presented.viewport.insetBy(dx: 0, dy: 40)
            let inside = presented.avatars.filter { $0.frame.intersects(viewport) }
            if inside.contains(where: { !$0.drawn }) { undrawnSamples += 1 }
            if own {
                let ids = Set(inside.map { $0.id })
                if !lastIds.isEmpty, !ids.isEmpty, lastIds.intersection(ids).isEmpty { replacedTurns += 1 }
                lastIds = ids
            }
            return inside.filter { $0.drawn }.count
        }
        CommitWatch.install()
        var lastTurnCount: Int?
        var stacks = 0
        CommitWatch.observer = { _ in
            guard let count = visibleAvatars() else { return }
            samples.append((own, count, frames, step, CACurrentMediaTime()))
            if own {
                lastTurnCount = count
            } else if let before = lastTurnCount, (count == 0 && before >= 1) || before - count >= 2, stacks < 3, environment["FLOATAV_STACKS"] == "1" {
                stacks += 1
                let header = _dyld_get_image_header(0).map { UInt(bitPattern: $0) } ?? 0
                let addresses = Thread.callStackReturnAddresses.prefix(40).map { String(format: "0x%lx", $0.uintValue) }.joined(separator: " ")
                print("floatav   stack step=\(step) frame=\(frames) before=\(before) commit=\(count) load=0x\(String(header, radix: 16)) \(addresses)")
            }
        }
        defer { CommitWatch.observer = nil }
        while step < steps {
            controller.benchmarkScroll(by: delta)
            for _ in 0 ..< 2 {
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(1.0 / 120))
                window.displayIfNeeded()
                own = true
                CATransaction.flush()
                own = false
                frames += 1
                onFrame(frames)
                let contents = controller.benchmarkHistoryContents()
                let now = contents.map { ($0.originalIds.first, $0.originalIds.last) }
                if let now, let was = bounds, now.0 != was.0 || now.1 != was.1 {
                    loads += 1
                    loadFrame = frames
                    loadTurns.insert(frames - 1)
                    if verbose { print("floatav   load \(name) step=\(step) frame=\(frames) \(was.0?.id ?? 0)…\(was.1?.id ?? 0) -> \(now.0?.id ?? 0)…\(now.1?.id ?? 0)") }
                }
                bounds = now ?? bounds
                guard let probe = controller.benchmarkFloatingAvatars() else {
                    unavailable += 1
                    continue
                }
                let check = evaluate(probe)
                if !check.passed {
                    blinks += 1
                    worst.merge(check)
                    if trace.count < 12 {
                        trace.append("turn step=\(step) frame=\(frames) sinceLoad=\(frames - loadFrame) runs=\(check.runs) avatars=\(check.avatars) missing=\(check.missing) extra=\(check.extra) \(check.detail)")
                    }
                    if let shots, shot < 4 {
                        shot += 1
                        ChatHistoryScene.render(controller.view, to: "\(shots)/floatav-\(name)-blink\(shot).png")
                    }
                }
            }
            step += 1
        }
        CommitWatch.observer = nil
        if environment["FLOATAV_DUMP"] == "1" {
            var loadFrames = Set<Int>()
            for (index, sample) in samples.enumerated() where index > 0 && sample.turn {
                if let previous = samples[..<index].last(where: { $0.turn }), previous.count != sample.count { loadFrames.insert(sample.frame) }
            }
            print("floatav   dump frames with count changes: \(loadFrames.sorted().prefix(40))")
            print("floatav   dump " + samples.enumerated().map { index, sample in
                let next = index + 1 < samples.count ? samples[index + 1].time : sample.time
                return "\(sample.frame)\(sample.turn ? "T" : "c")\(sample.count)+\(Int((next - sample.time) * 1000))"
            }.joined(separator: " "))
        }
        var commitBlinks = 0
        var hazards = 0
        var worstExposure: Double = 0
        var lastTurn: Int?
        for (index, sample) in samples.enumerated() {
            if sample.turn {
                lastTurn = sample.count
                continue
            }
            guard let before = lastTurn, let after = samples[(index + 1)...].first(where: { $0.turn })?.count else { continue }
            let floor = min(before, after)
            if (sample.count == 0 && floor >= 1) || floor - sample.count >= 2 {
                let exposure = (index + 1 < samples.count ? samples[index + 1].time : sample.time) - sample.time
                worstExposure = max(worstExposure, exposure)
                if loadTurns.contains(sample.frame) {
                    loadHazards += 1
                    if trace.count < 24 {
                        trace.append(String(format: "load-merge commit step=%d frame=%d avatars before=%d commit=%d after=%d exposedMs=%.1f", sample.step, sample.frame, before, sample.count, after, exposure * 1000))
                    }
                    continue
                }
                guard exposure >= exposureLimit else {
                    hazards += 1
                    continue
                }
                commitBlinks += 1
                if trace.count < 24 {
                    trace.append(String(format: "commit step=%d frame=%d avatars before=%d commit=%d after=%d exposedMs=%.1f", sample.step, sample.frame, before, sample.count, after, exposure * 1000))
                }
            }
        }
        _ = settled(controller, window: window)
        let passed = blinks == 0 && commitBlinks == 0 && loadHazards == 0 && loads > 0
        let line = String(format: "floatav loadmore=%@ steps=%d frames=%d commits=%d loads=%d blinkFrames=%d commitBlinks=%d loadMergeBlinks=%d scrollHazards=%d worstExposedMs=%.1f undrawnSamples=%d replacedTurns=%d unavailable=%d maxMissing=%d maxExtra=%d passed=%@",
                          name, steps, frames, samples.filter { !$0.turn }.count, loads, blinks, commitBlinks, loadHazards, hazards, worstExposure * 1000, undrawnSamples, replacedTurns, unavailable, worst.missing, worst.extra, passed ? "yes" : "no")
        print(line)
        trace.forEach { print("floatav   blink \($0)") }
        fflush(stdout)
        results.append(line)
        if !passed { failures.append("loadmore-\(name)") }
        return passed
    }

    static func run(_ options: ChatUpdateOptions) -> Bool {
        Bootstrap.install()
        Controller.benchmarkFloatingAvatarMeter { Measure.counters().instructions }
        if ProcessInfo.processInfo.environment["FLOATAV_NO_CAPTURE"] == "1" {
            Controller.benchmarkSkipsAvatarCapture = true
        }
        if ProcessInfo.processInfo.environment["FLOATAV_VIEWS"] == "1" {
            Controller.benchmarkFloatingAvatarViews = true
        }
        _ = LabLoom.environment
        LabAccount.seed([group] + members)
        LabAccount.open()
        LabChatHooks.install()
        let listMode = environment["SCREENLAB_LIST_MODE"] == "1"
        ChatBubbleCorpus.applyTheme(dark: environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: !listMode)
        ChatInputUIHooks.install(.placeholder)
        if !ChatHistoryModelHooks.isInstalled { ChatHistoryModelHooks.install(.placeholder) }
        guard let context = LabAccount.context else { return false }
        if environment["FLOATAV_PHOTOS"] == "1" {
            let mediaBox = context.account.postbox.mediaBox
            photos = ChatOpenLoomBench.benchmarkPhotos(Array(1 ... 30), mediaBox: mediaBox)
            let pictured: [Peer] = members.enumerated().map { index, member in
                guard let user = member as? TelegramUser, let photo = photos[Int32(25 + index)] else { return member }
                return TelegramUser(id: user.id, accessHash: nil, firstName: user.firstName, lastName: user.lastName, username: nil, phone: nil, photo: photo.representations, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            }
            _ = transact(context.account.postbox) { transaction in
                transaction.updatePeersInternal(pictured, update: { _, updated in updated })
                return true
            }
        }
        let fixture = Fixture(peerId: group.id, accountId: context.peerId, count: Int32(options.messages))
        let holeChunk = Int32(environment["FLOATAV_HOLES"] ?? "") ?? 0
        var holeTop: Int32 = holeChunk > 0 ? fixture.count - 150 : 0
        guard fixture.seed(context.account.postbox, holeTop: holeTop) else {
            print("floatav seeding failed")
            return false
        }

        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        guard let root = window.contentView else { return false }
        InputDataUIHooks.install(.init(checkSendingAbility: { _ in false }, mainWindow: { [weak window] in window! },
                                       detectExternalURL: { _ in nil }, loomEnvironment: { _ in LabLoom.environment }))
        let rootController = ViewController()
        let navigation = MajorNavigationController(ViewController.self, rootController, window)
        navigation.loadViewIfNeeded(root.bounds)
        navigation.view.frame = root.bounds
        root.addSubview(navigation.view)
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        Measure.pump(0.5)
        print("floatav messages=\(options.messages) mode=\(listMode ? "list" : "bubbles") viewport=600x800 scale=\(window.backingScaleFactor)")

        return ChatOpenLoomBench.withDrawnChat {
            let postbox = context.account.postbox
            let controller = ChatController(context: context, chatLocation: .peer(group.id))
            controller.configureHistoryBenchmark(window: options.window)
            navigation.push(controller, false)
            guard Measure.spin(until: {
                window.displayIfNeeded()
                return navigation.controller === controller && controller.benchmarkFirstHistoryFrameReady
            }, timeout: 30), settled(controller, window: window) else {
                print("floatav open timed out")
                return false
            }
            Measure.pump(0.3)
            if let shots = environment["FLOATAV_SHOTS"] { ChatHistoryScene.render(controller.view, to: "\(shots)/floatav-open.png") }
            still("open", controller, window: window)

            if let cycles = environment["FLOATAV_LOADMORE"].flatMap({ Int($0) }), cycles > 0 {
                let steps = Int(environment["FLOATAV_LOADMORE_STEPS"] ?? "") ?? 400
                let delta = CGFloat(Double(environment["FLOATAV_LOADMORE_DELTA"] ?? "") ?? 40)
                let fillDelay = Int(environment["FLOATAV_FILL_DELAY"] ?? "") ?? 6
                var fillAt: Int?
                var filling = false
                let fill: (Int) -> Void = { frame in
                    guard holeChunk > 0, holeTop > 0, !filling else { return }
                    guard let oldest = controller.benchmarkHistoryContents()?.originalIds.first?.id, oldest <= holeTop + 40 else {
                        fillAt = nil
                        return
                    }
                    guard let at = fillAt else {
                        fillAt = frame + fillDelay
                        return
                    }
                    guard frame >= at else { return }
                    fillAt = nil
                    filling = true
                    let upper = holeTop
                    let lower = max(1, upper - holeChunk + 1)
                    holeTop = lower - 1
                    if verbose { print("floatav   fill \(lower)…\(upper) at frame \(frame)") }
                    _ = (postbox.transaction { transaction in
                        _ = transaction.addMessages((lower ... upper).filter { !fixture.isHole($0) }.map { fixture.message($0) }, location: .Random)
                        transaction.removeHole(peerId: fixture.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: lower ... upper)
                    } |> deliverOnMainQueue).start(completed: {
                        filling = false
                    })
                }
                for cycle in 0 ..< cycles {
                    _ = loadMore("up\(cycle)", controller, window: window, steps: steps, delta: -delta, onFrame: fill)
                    _ = loadMore("down\(cycle)", controller, window: window, steps: steps, delta: delta)
                }
                print("floatav summary checks=\(results.count) failed=\(failures.count) [\(failures.joined(separator: ","))]")
                navigation.back(animated: false)
                return failures.isEmpty
            }

            let interaction = controller.chatInteraction
            var next = fixture.count + 1
            func add(_ author: PeerId?, text: String? = nil) -> Bool {
                let value = next
                next += 1
                let stored = transact(postbox) { transaction in
                    _ = transaction.addMessages([fixture.message(value, author: .some(author), text: text)], location: .InOrder)
                    return transaction.getMessage(fixture.id(value)) != nil
                } == true
                let shown = stored && settled(controller, window: window, extra: { controller.benchmarkEntry(fixture.id(value)) != nil })
                if !shown, let status = controller.benchmarkHistoryStatus {
                    print("floatav add \(value) stored=\(stored) entry=\(controller.benchmarkEntry(fixture.id(value)) != nil) applied=\(status.appliedRevision) runtime=\(status.runtimeRevision) loading=\(status.isLoading) pending=\(status.presentationPending) target=\(status.targetRowCount) model=\(status.modelRowCount) runtimeRows=\(status.runtimeRowCount) last=\(controller.benchmarkHistoryContents()?.originalIds.last?.id ?? 0)")
                }
                return shown
            }
            func remove(_ value: Int32) -> Bool {
                transact(postbox) { transaction in
                    transaction.deleteMessages([fixture.id(value)], forEachMedia: nil)
                    return transaction.getMessage(fixture.id(value)) == nil
                } == true && settled(controller, window: window, extra: { controller.benchmarkEntry(fixture.id(value)) == nil })
            }
            func fill(_ value: Int32) -> Bool {
                transact(postbox) { transaction in
                    _ = transaction.addMessages([fixture.message(value)], location: .Random)
                    return transaction.getMessage(fixture.id(value)) != nil
                } == true && settled(controller, window: window, extra: { controller.benchmarkEntry(fixture.id(value)) != nil })
            }

            func store(_ author: PeerId?, text: String? = nil) -> Bool {
                let value = next
                next += 1
                return transact(postbox) { transaction in
                    _ = transaction.addMessages([fixture.message(value, author: .some(author), text: text)], location: .InOrder)
                    return transaction.getMessage(fixture.id(value)) != nil
                } == true
            }
            glide("glide-same-author", controller, window: window, reference: fixture.id(next - 1)) { store(fixture.author(next - 1) ?? members[2].id) }
            glide("glide-new-author", controller, window: window, reference: fixture.id(next - 1)) { store(fixture.author(next - 1) == members[0].id ? members[1].id : members[0].id) }
            glide("glide-send", controller, window: window, reference: fixture.id(next - 1)) { store(nil) }
            do {
                let ignoredOcclusion = LoomView.framesIgnoreOcclusion
                LoomView.framesIgnoreOcclusion = true
                let origin = window.frame.origin
                if let screen = NSScreen.main { window.setFrameOrigin(screen.visibleFrame.origin) }
                let flickedUp = flick(controller, window: window, dy: 40)
                let flickedDown = flick(controller, window: window, dy: -60)
                if !flickedUp || !flickedDown || controller.benchmarkGlideActive { failures.append("flick") }
                print("floatav flick up=\(flickedUp) down=\(flickedDown) glideActive=\(controller.benchmarkGlideActive)")
                glide("glide-after-flick-incoming", controller, window: window, reference: fixture.id(next - 1), moves: true) { store(members[1].id) }
                glide("glide-after-flick-send", controller, window: window, reference: fixture.id(next - 1), moves: true) { store(nil) }
                let flickedAway = flick(controller, window: window, dy: 40)
                var arrivedMidGlide = false
                let flickedBack = flick(controller, window: window, dy: -60, during: { arrivedMidGlide = store(members[2].id) })
                if !flickedAway || !flickedBack || !arrivedMidGlide || controller.benchmarkGlideActive { failures.append("flick-arrival") }
                print("floatav flick-arrival away=\(flickedAway) back=\(flickedBack) arrived=\(arrivedMidGlide) glideActive=\(controller.benchmarkGlideActive)")
                glide("glide-after-arrival-in-flick-incoming", controller, window: window, reference: fixture.id(next - 1), moves: true) { store(members[1].id) }
                glide("glide-after-arrival-in-flick-send", controller, window: window, reference: fixture.id(next - 1), moves: true) { store(nil) }
                window.setFrameOrigin(origin)
                LoomView.framesIgnoreOcclusion = ignoredOcclusion
            }
            animated("incoming-same-author", controller, window: window) { add(fixture.author(fixture.count) ?? members[2].id) }
            animated("incoming-new-author", controller, window: window) { add(members[1].id) }
            animated("incoming-same-author-2", controller, window: window) { add(members[1].id, text: "A taller incoming message\nwith a second line\nand a third line") }
            animated("send", controller, window: window) { add(nil) }
            animated("incoming-after-send", controller, window: window) { add(members[0].id) }

            let replyTarget = controller.benchmarkEntry(fixture.id(next - 1))?.message
            animated("reply-open", controller, window: window) {
                interaction.setupReplyMessage(replyTarget, replyTarget.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) })
                return replyTarget != nil
            }
            animated("reply-close", controller, window: window) {
                interaction.setupReplyMessage(nil, nil)
                return true
            }
            animated("incoming-run", controller, window: window) { add(members[0].id) }
            animated("delete-newest", controller, window: window) { remove(next - 1) }

            let steps = Int(environment["FLOATAV_SWEEP_STEPS"] ?? "") ?? 80
            for _ in 0 ..< max(1, Int(environment["FLOATAV_SWEEP_REPEAT"] ?? "") ?? 1) {
                _ = sweep("sweep-up", controller, window: window, steps: steps, delta: -23)
            }

            controller.benchmarkScroll(by: -900)
            Measure.finishPass()
            _ = settled(controller, window: window)
            still("scrolled-middle", controller, window: window)
            animated("reply-open-scrolled", controller, window: window) {
                interaction.setupReplyMessage(replyTarget, replyTarget.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) })
                return replyTarget != nil
            }
            animated("reply-close-scrolled", controller, window: window) {
                interaction.setupReplyMessage(nil, nil)
                return true
            }
            var pinnedSteps = 0
            while !listMode, controller.benchmarkPinnedFloatingAvatars == 0, pinnedSteps < 120 {
                controller.benchmarkScroll(by: pinnedSteps < 60 ? -30 : 30)
                Measure.finishPass()
                window.displayIfNeeded()
                pinnedSteps += 1
            }
            _ = settled(controller, window: window)
            print("floatav pinned=\(controller.benchmarkPinnedFloatingAvatars) steps=\(pinnedSteps)")
            if !listMode {
                animated("reply-open-pinned", controller, window: window) {
                    interaction.setupReplyMessage(replyTarget, replyTarget.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) })
                    return replyTarget != nil && controller.benchmarkPinnedFloatingAvatars > 0
                }
                animated("reply-close-pinned", controller, window: window) {
                    interaction.setupReplyMessage(nil, nil)
                    return true
                }
            }
            let holes = (1 ... fixture.count).filter(fixture.isHole)
            if let hole = holes.first {
                animated("insert-above", controller, window: window) { fill(hole) }
            }
            if holes.count >= 2 {
                animated("insert-scrolled", controller, window: window) { fill(holes[holes.count - 1]) }
            }
            animated("incoming-while-scrolled", controller, window: window) { add(members[2].id) }
            animated("scroll-to-bottom", controller, window: window, seconds: 0.9) {
                controller.scrollup()
                return true
            }
            animated("reply-open-bottom", controller, window: window) {
                interaction.setupReplyMessage(replyTarget, replyTarget.map { EngineMessageReplySubject(messageId: $0.id, quote: nil, innerSubject: nil) })
                return replyTarget != nil
            }
            animated("reply-close-bottom", controller, window: window) {
                interaction.setupReplyMessage(nil, nil)
                return true
            }
            if !listMode {
                swipe("swipe-release", controller, window: window, id: fixture.id(next - 1))
            }
            animated("theme", controller, window: window) {
                ChatBubbleCorpus.applyTheme(dark: environment["SCREENLAB_DARK"] == nil, wallpaper: "gradient", bubbled: !listMode)
                return true
            }
            animated("resize", controller, window: window) {
                window.setContentSize(NSSize(width: 760, height: 700))
                navigation.view.frame = root.bounds
                return true
            }

            if environment["FLOATAV_FLING"] != nil {
                let ignoredOcclusion = LoomView.framesIgnoreOcclusion
                LoomView.framesIgnoreOcclusion = true
                defer { LoomView.framesIgnoreOcclusion = ignoredOcclusion }
                let origin = window.frame.origin
                if let screen = NSScreen.main { window.setFrameOrigin(screen.visibleFrame.origin) }
                defer { window.setFrameOrigin(origin) }
                _ = settled(controller, window: window)
                Measure.pump(0.5)
                for _ in 0 ..< max(1, Int(environment["FLOATAV_FLING_REPEAT"] ?? "") ?? 1) {
                    fling("fling-older-avatars", controller, window: window, velocity: 6000)
                    fling("fling-newer-avatars", controller, window: window, velocity: -6000)
                }
            }

            print("floatav summary checks=\(results.count) failed=\(failures.count) [\(failures.joined(separator: ","))]")
            navigation.back(animated: false)
            return failures.isEmpty
        }
    }
}
