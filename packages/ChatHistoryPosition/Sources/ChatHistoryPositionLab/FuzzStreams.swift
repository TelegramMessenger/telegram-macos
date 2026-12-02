import Foundation
import ChatHistoryPosition

public enum FuzzProfile: String, CaseIterable {
    case readingUpdates
    case pinnedArrivals
    case navigationStorm
    case inputAndLocks
    case promptStream
    case linesAndLayout
    case partialWindow
    case everything
}

public enum FuzzStreams {
    public static func scenario(profile: FuzzProfile, seed: UInt64, frames: Int = 240) -> Scenario {
        var rng = PositionFuzzRNG(seed: seed &* 7919 &+ UInt64(FuzzProfile.allCases.firstIndex(of: profile) ?? 0))
        var world = World.w300()
        if profile == .partialWindow || (profile == .everything && rng.chance(0.3)) {
            let low = rng.int(40...160)
            world.loaded = low..<min(300, low + rng.int(60...120))
        }
        if rng.chance(0.25) {
            world.viewport.topPt = Double(rng.int(40...260))
            world.viewport.topPt = min(world.viewport.topPt, world.viewport.bottomPt - 200)
        }
        let start: ScenarioStart
        var center: Int
        switch profile {
        case .pinnedArrivals, .promptStream:
            start = .pinned
            center = 299
        default:
            let options: [ScenarioStart] = [.pinned, .reading(row: rng.int(world.loaded.lowerBound..<world.loaded.upperBound), offsetPt: Double(rng.int(0...80))),
                                            .held(row: rng.int(world.loaded.lowerBound..<world.loaded.upperBound), placement: .center)]
            start = rng.pick(options)
            switch start {
            case .pinned: center = world.loaded.upperBound - 1
            case .reading(let row, _): center = row
            case .held(let row, _): center = row
            case .open: center = 150
            }
        }
        var scenario = Scenario(name: "fuzz \(profile.rawValue) \(seed)", world: world, start: start, frames: frames)
        var minted: Int64 = 800_000
        var renamed: Int64 = 700_000
        var locked = false
        var hidden = false
        let activeFrames = frames - 60
        func near(_ spread: Int = 6) -> RowRef {
            .r(min(max(world.loaded.lowerBound, center + rng.int(-spread...spread)), world.loaded.upperBound - 1))
        }
        func location() -> LocationSpec {
            switch rng.int(0..<4) {
            case 0: return .end
            case 1: return .start
            case 2: return .at(Double(rng.int(0...60)))
            default: return .whole
            }
        }
        func curve() -> MotionCurve? {
            rng.chance(0.5) ? .easeOut(duration: Double(rng.int(10...35)) / 100) : nil
        }
        let weights: [(Int, Int)]
        switch profile {
        case .readingUpdates: weights = [(0, 10), (1, 4), (2, 3), (3, 1), (8, 1), (13, 1), (14, 1), (15, 1)]
        case .pinnedArrivals: weights = [(0, 6), (3, 8), (1, 2), (2, 2), (7, 2), (10, 1)]
        case .navigationStorm: weights = [(4, 6), (0, 8), (1, 3), (2, 3), (3, 2), (5, 2), (6, 1), (7, 2), (13, 1)]
        case .inputAndLocks: weights = [(7, 8), (8, 4), (9, 3), (0, 6), (3, 3), (4, 2), (2, 1)]
        case .promptStream: weights = [(11, 2), (12, 12), (3, 2), (7, 2), (10, 2), (16, 1), (14, 1), (0, 2)]
        case .linesAndLayout: weights = [(10, 6), (15, 3), (0, 6), (3, 3), (4, 2), (7, 2), (16, 2)]
        case .partialWindow: weights = [(4, 4), (17, 4), (7, 6), (0, 4), (5, 2), (3, 1)]
        case .everything: weights = [(0, 6), (1, 3), (2, 3), (3, 3), (4, 3), (5, 1), (6, 1), (7, 4), (8, 2), (9, 2), (10, 2), (11, 1), (12, 3),
                                     (13, 1), (14, 1), (15, 1), (16, 1), (17, 1)]
        }
        let total = weights.reduce(0) { $0 + $1.1 }
        let count = rng.int(20...60)
        var streaming: Int64?
        for _ in 0..<count {
            let frame = rng.int(0..<activeFrames)
            var roll = rng.int(0..<total)
            var kind = weights[0].0
            for (candidate, weight) in weights {
                if roll < weight {
                    kind = candidate
                    break
                }
                roll -= weight
            }
            var events: [ScenarioEvent] = []
            switch kind {
            case 0:
                events.append(.grow(near(), byPt: Double(rng.int(-30...160)), at: location(), byUser: rng.chance(0.2)))
            case 1:
                events.append(.insert(count: rng.int(1...3), heightPt: Double(rng.int(20...220)), at: rng.chance(0.5) ? .after(near()) : .before(near())))
                minted += 3
            case 2:
                events.append(.delete([near()]))
            case 3:
                minted += 1
                events.append(.incoming(heightPt: Double(rng.int(30...260))))
            case 4:
                center = rng.int(world.loaded.lowerBound..<world.loaded.upperBound)
                events.append(.jump(.r(center), JumpSpec(placement: rng.pick([.center, .top(gapPx: 0), .minimalVisible]), animated: rng.chance(0.8),
                                                        highlight: rng.chance(0.6) ? .message : nil, skipsWhenFullyVisible: rng.chance(0.7))))
            case 5:
                events.append(rng.pick([.toNewest, .goDown, .reselect]))
                center = world.loaded.upperBound - 1
            case 6:
                events.append(.toOldest)
                center = world.loaded.lowerBound
            case 7:
                events.append(.input(.wheel(lines: rng.int(-12...12))))
            case 8:
                if locked {
                    events.append(.unlock)
                } else {
                    events.append(.lock(near(3), pointPt: Double(rng.int(0...40)), rng.pick([.menu, .reactionPicker, .hoverPanel, .tooltip, .expansion])))
                }
                locked.toggle()
            case 9:
                events.append(.grow(near(2), byPt: Double(rng.int(20...200)), at: .at(Double(rng.int(0...40))), byUser: true))
            case 10:
                events.append(.insets(topPt: rng.chance(0.5) ? Double(rng.int(40...200)) : nil, bottomPt: rng.chance(0.6) ? Double(rng.int(560...720)) : nil,
                                      curve: curve()))
            case 11:
                minted += 1
                let prompt = minted
                minted += 1
                streaming = minted
                events.append(.incoming(heightPt: Double(rng.int(40...120))))
                events.append(.promptHold(.key(prompt), gapPt: Double(rng.pick([0, 0, 8]))))
                scenario = scenario.at(min(activeFrames, frame + rng.int(2...6)), .incoming(heightPt: Double(rng.int(20...60))))
            case 12:
                if let reply = streaming {
                    let begin = frame
                    let length = rng.int(5...40)
                    let step = rng.int(1...2)
                    for f in stride(from: begin, to: min(activeFrames, begin + length), by: step) {
                        scenario = scenario.at(f, .grow(.key(reply), byPt: Double(rng.int(4...24)), at: .end, byUser: false))
                    }
                } else {
                    events.append(.grow(.newest, byPt: Double(rng.int(4...24)), at: .end, byUser: false))
                }
            case 13:
                events.append(.keepInPlace(near(2)))
            case 14:
                renamed += 1
                events.append(.rename(near(3), toKey: renamed))
            case 15:
                events.append(.reflow(rows: .rows((0..<6).map { _ in near(4) }), factor: Double(rng.int(80...125)) / 100))
            case 16:
                events.append(hidden ? .show : .hide)
                hidden.toggle()
            default:
                let target = rng.int(0..<300)
                if !world.loaded.contains(target) {
                    events.append(.jumpUnloaded(historyIndex: target, JumpSpec(animated: rng.chance(0.8), highlight: rng.chance(0.5) ? .message : nil)))
                } else {
                    center = target
                    events.append(.jump(.r(target), JumpSpec()))
                }
            }
            for event in events {
                scenario = scenario.at(frame, event)
            }
        }
        if hidden { scenario = scenario.at(activeFrames, .show) }
        if locked { scenario = scenario.at(activeFrames, .unlock) }
        return scenario.run(frames: frames)
    }

    public static func shrink(_ scenario: Scenario, failing: (Scenario) -> Bool) -> Scenario {
        var current = scenario
        var events = current.events.sorted { $0.key < $1.key }.flatMap { frame, list in list.map { (frame, $0) } }
        var granularity = 2
        while events.count >= 2 {
            let chunk = max(1, events.count / granularity)
            var reduced = false
            var start = 0
            while start < events.count {
                var candidate = events
                candidate.removeSubrange(start..<min(events.count, start + chunk))
                var trial = current
                trial.events = Dictionary(grouping: candidate, by: { $0.0 }).mapValues { $0.map { $0.1 } }
                if failing(trial) {
                    events = candidate
                    current = trial
                    reduced = true
                } else {
                    start += chunk
                }
            }
            if !reduced {
                if chunk == 1 { break }
                granularity = min(events.count, granularity * 2)
            }
        }
        return current
    }

    public static func describe(_ scenario: Scenario) -> String {
        var lines = ["start: \(scenario.start)", "loaded: \(scenario.world.loaded) top: \(scenario.world.viewport.topPt)"]
        for (frame, events) in scenario.events.sorted(by: { $0.key < $1.key }) {
            lines.append(".at(\(frame), \(events.map { "\($0)" }.joined(separator: ", ")))")
        }
        return lines.joined(separator: "\n")
    }
}
