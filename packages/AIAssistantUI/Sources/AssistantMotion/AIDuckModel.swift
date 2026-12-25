import Foundation
import PlatformServices

package enum AIDuckStyle: String {
    case blue
    case clear
    case yellow
}

package enum AIDuckSkin: String, CaseIterable {
    case classic
    case ghost

    package static let key = "ai.floating.duckSkin"

    package static var current: AIDuckSkin {
        get {
            return UserDefaults.settings.string(forKey: key).flatMap(AIDuckSkin.init) ?? .ghost
        }
        set {
            UserDefaults.settings.set(newValue.rawValue, forKey: key)
        }
    }

    package func style(online: Bool) -> (style: AIDuckStyle, dimmed: Bool) {
        switch self {
        case .ghost:
            return (online ? .blue : .clear, false)
        case .classic:
            return (.yellow, !online)
        }
    }
}

package enum AIDuckPose: String {
    case rest
    case chat
    case laptop
    case detective

    package var clip: String {
        switch self {
        case .rest, .chat:
            return "chat"
        case .laptop:
            return "laptop"
        case .detective:
            return "detective"
        }
    }

    package var loops: Bool {
        return self != .rest
    }

    package func key(_ style: AIDuckStyle) -> String {
        return "\(style.rawValue)-\(clip)"
    }
}

package struct AIDuckClipLayout: Equatable {
    static let introLength = 60
    let loopLength: Int
    let outroLength: Int

    package static func of(_ key: String) -> AIDuckClipLayout {
        return key.hasSuffix("-chat") ? AIDuckClipLayout(loopLength: 120, outroLength: 87) : AIDuckClipLayout(loopLength: 180, outroLength: 68)
    }

    var introForward: Range<Int> {
        return 1 ..< 1 + AIDuckClipLayout.introLength
    }

    var loopForward: Range<Int> {
        return introForward.upperBound ..< introForward.upperBound + loopLength
    }

    var loopBackward: Range<Int> {
        return loopForward.upperBound ..< loopForward.upperBound + loopLength - 2
    }

    var outro: Range<Int> {
        return loopBackward.upperBound ..< loopBackward.upperBound + outroLength
    }

    var introBackward: Range<Int> {
        return outro.upperBound ..< outro.upperBound + AIDuckClipLayout.introLength
    }

    package var count: Int {
        return introBackward.upperBound
    }

    enum Segment: Equatable {
        case base
        case introForward
        case loopForward
        case loopBackward
        case outro
        case introBackward
    }

    package func sample(_ index: Int) -> Int {
        let (segment, offset) = locate(index)
        switch segment {
        case .base:
            return 0
        case .introForward:
            return 28 + offset
        case .loopForward:
            return 88 + offset
        case .loopBackward:
            return 88 + loopLength - 2 - offset
        case .outro:
            return 88 + loopLength + offset
        case .introBackward:
            return 87 - offset
        }
    }

    func locate(_ index: Int) -> (segment: Segment, offset: Int) {
        for (segment, range) in [(Segment.introForward, introForward), (.loopForward, loopForward), (.loopBackward, loopBackward), (.outro, outro), (.introBackward, introBackward)] where range.contains(index) {
            return (segment, index - range.lowerBound)
        }
        return (.base, 0)
    }
}

package struct AIDuckRun: Equatable {
    package let clip: String
    package let range: Range<Int>
    package let rate: Double
}

package struct AIDuckProgram: Equatable {
    package var runs: [AIDuckRun]
    package var loop: [AIDuckRun]

    package init(runs: [AIDuckRun], loop: [AIDuckRun]) {
        self.runs = runs
        self.loop = loop
    }
}

package struct AIDuckPosition: Equatable {
    package let clip: String
    package let index: Int

    package init(clip: String, index: Int) {
        self.clip = clip
        self.index = index
    }
}

package enum AIDuckPlanner {
    static let exitRate: Double = 1.5

    private static func run(_ clip: String, _ range: Range<Int>, from offset: Int = 0, rate: Double = 1) -> [AIDuckRun] {
        let start = range.lowerBound + offset
        guard start < range.upperBound else {
            return []
        }
        return [AIDuckRun(clip: clip, range: start ..< range.upperBound, rate: rate)]
    }

    package static func loop(_ clip: String) -> [AIDuckRun] {
        let layout = AIDuckClipLayout.of(clip)
        return run(clip, layout.loopForward) + run(clip, layout.loopBackward)
    }

    static func exit(_ position: AIDuckPosition, rate: Double = exitRate) -> [AIDuckRun] {
        let clip = position.clip
        let layout = AIDuckClipLayout.of(clip)
        let n = layout.loopLength
        let intro = AIDuckClipLayout.introLength
        let (segment, offset) = layout.locate(position.index)
        switch segment {
        case .base:
            return []
        case .introForward:
            return run(clip, layout.introBackward, from: intro - offset, rate: rate)
        case .introBackward:
            return run(clip, layout.introBackward, from: offset + 1, rate: rate)
        case .outro:
            return run(clip, layout.outro, from: offset + 1, rate: rate)
        case .loopForward, .loopBackward:
            let advancing = segment == .loopForward
            let index = advancing ? offset : n - 2 - offset
            let forward = run(clip, layout.loopForward, from: index + 1, rate: rate) + run(clip, layout.outro, rate: rate)
            guard index < n - 1 else {
                return forward
            }
            let nextReverse = advancing ? n - 1 - offset : offset + 1
            let backward = run(clip, layout.loopBackward, from: nextReverse, rate: rate) + run(clip, layout.introBackward, rate: rate)
            let difference = cost(forward) - cost(backward)
            return difference < 0 || (difference == 0 && advancing) ? forward : backward
        }
    }

    private static func cost(_ runs: [AIDuckRun]) -> Int {
        return runs.reduce(0) { $0 + $1.range.count }
    }

    package static func program(from position: AIDuckPosition?, style: AIDuckStyle, pose: AIDuckPose) -> AIDuckProgram {
        let target = pose.key(style)
        let layout = AIDuckClipLayout.of(target)
        func program(_ runs: [AIDuckRun]) -> AIDuckProgram {
            AIDuckProgram(runs: runs, loop: pose.loops ? loop(target) : [])
        }
        guard let position else {
            let first = run(target, 0 ..< 1)
            return program(pose.loops ? first + run(target, layout.introForward) : first)
        }
        if position.clip == target, pose.loops {
            let (segment, offset) = layout.locate(position.index)
            let intro = AIDuckClipLayout.introLength
            switch segment {
            case .base:
                return program(run(target, layout.introForward))
            case .introForward:
                return program(run(target, layout.introForward, from: offset + 1))
            case .introBackward:
                return program(run(target, layout.introForward, from: intro - offset))
            case .loopForward:
                return program(run(target, layout.loopForward, from: offset + 1) + run(target, layout.loopBackward))
            case .loopBackward:
                return program(run(target, layout.loopBackward, from: offset + 1))
            case .outro:
                return program(run(target, layout.outro, from: offset + 1) + run(target, layout.introForward))
            }
        }
        if pose.loops {
            return program(exit(position) + run(target, layout.introForward))
        }
        let away = exit(position)
        return program(position.clip == target ? away : away + run(target, 0 ..< 1))
    }
}

package enum AIDuckFacing {
    static let hysteresis: CGFloat = 40
    package static let turnDuration: TimeInterval = 0.25

    package static func mirrored(x: CGFloat, midX: CGFloat, current: Bool, settled: Bool) -> Bool {
        if settled {
            return x < midX
        }
        return current ? x < midX + hysteresis : x < midX - hysteresis
    }
}
