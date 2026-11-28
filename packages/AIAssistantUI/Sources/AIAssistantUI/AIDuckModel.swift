import Localization
import Foundation
import CoreGraphics
import QuartzCore

enum AIDuckStyle: String {
    case blue
    case clear
    case yellow
}

enum AIDuckSkin: String, CaseIterable {
    case classic
    case ghost

    static let key = "ai.floating.duckSkin"

    static var current: AIDuckSkin {
        get {
            return UserDefaults.standard.string(forKey: key).flatMap(AIDuckSkin.init) ?? .ghost
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
        }
    }

    var title: String {
        switch self {
        case .classic:
            return strings().aiDuckModelClassic
        case .ghost:
            return strings().aiDuckModelGhost
        }
    }

    func style(online: Bool) -> (style: AIDuckStyle, dimmed: Bool) {
        switch self {
        case .ghost:
            return (online ? .blue : .clear, false)
        case .classic:
            return (.yellow, !online)
        }
    }
}

enum AIDuckPose: String {
    case rest
    case chat
    case laptop
    case detective

    var clip: String {
        switch self {
        case .rest, .chat:
            return "chat"
        case .laptop:
            return "laptop"
        case .detective:
            return "detective"
        }
    }

    var loops: Bool {
        return self != .rest
    }

    func key(_ style: AIDuckStyle) -> String {
        return "\(style.rawValue)-\(clip)"
    }
}

struct AIDuckClipLayout: Equatable {
    static let introLength = 60
    let loopLength: Int
    let outroLength: Int

    static func of(_ key: String) -> AIDuckClipLayout {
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

    var count: Int {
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

    func sample(_ index: Int) -> Int {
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

struct AIDuckRun: Equatable {
    let clip: String
    let range: Range<Int>
    let rate: Double
}

struct AIDuckProgram: Equatable {
    var runs: [AIDuckRun]
    var loop: [AIDuckRun]

    var frameCount: Int {
        return runs.reduce(0) { $0 + $1.range.count }
    }
}

struct AIDuckPosition: Equatable {
    let clip: String
    let index: Int
}

enum AIDuckPlanner {
    static let exitRate: Double = 1.5

    private static func run(_ clip: String, _ range: Range<Int>, from offset: Int = 0, rate: Double = 1) -> [AIDuckRun] {
        let start = range.lowerBound + offset
        guard start < range.upperBound else {
            return []
        }
        return [AIDuckRun(clip: clip, range: start ..< range.upperBound, rate: rate)]
    }

    static func loop(_ clip: String) -> [AIDuckRun] {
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
        case .loopForward:
            let forward = run(clip, layout.loopForward, from: offset + 1, rate: rate) + run(clip, layout.outro, rate: rate)
            guard offset < n - 1 else {
                return forward
            }
            let backward = offset == 0 ? run(clip, layout.introBackward, rate: rate) : run(clip, layout.loopBackward, from: n - 1 - offset, rate: rate) + run(clip, layout.introBackward, rate: rate)
            return cost(forward) <= cost(backward) ? forward : backward
        case .loopBackward:
            let index = n - 2 - offset
            let backward = run(clip, layout.loopBackward, from: offset + 1, rate: rate) + run(clip, layout.introBackward, rate: rate)
            let forward = run(clip, layout.loopForward, from: index + 1, rate: rate) + run(clip, layout.outro, rate: rate)
            return cost(forward) < cost(backward) ? forward : backward
        }
    }

    private static func cost(_ runs: [AIDuckRun]) -> Int {
        return runs.reduce(0) { $0 + $1.range.count }
    }

    static func program(from position: AIDuckPosition?, style: AIDuckStyle, pose: AIDuckPose) -> AIDuckProgram {
        let target = pose.key(style)
        let layout = AIDuckClipLayout.of(target)
        guard let position else {
            if pose.loops {
                return AIDuckProgram(runs: run(target, 0 ..< 1) + run(target, layout.introForward), loop: loop(target))
            }
            return AIDuckProgram(runs: run(target, 0 ..< 1), loop: [])
        }
        if position.clip == target, pose.loops {
            let (segment, offset) = layout.locate(position.index)
            let intro = AIDuckClipLayout.introLength
            switch segment {
            case .base:
                return AIDuckProgram(runs: run(target, layout.introForward), loop: loop(target))
            case .introForward:
                return AIDuckProgram(runs: run(target, layout.introForward, from: offset + 1), loop: loop(target))
            case .introBackward:
                return AIDuckProgram(runs: run(target, layout.introForward, from: intro - offset), loop: loop(target))
            case .loopForward:
                return AIDuckProgram(runs: run(target, layout.loopForward, from: offset + 1) + run(target, layout.loopBackward), loop: loop(target))
            case .loopBackward:
                return AIDuckProgram(runs: run(target, layout.loopBackward, from: offset + 1), loop: loop(target))
            case .outro:
                return AIDuckProgram(runs: run(target, layout.outro, from: offset + 1) + run(target, layout.introForward), loop: loop(target))
            }
        }
        let away = exit(position)
        if pose.loops {
            return AIDuckProgram(runs: away + run(target, layout.introForward), loop: loop(target))
        }
        if position.clip == target {
            return AIDuckProgram(runs: away, loop: [])
        }
        return AIDuckProgram(runs: away + run(target, 0 ..< 1), loop: [])
    }

    static func ping(style: AIDuckStyle) -> AIDuckProgram {
        let clip = AIDuckPose.chat.key(style)
        let layout = AIDuckClipLayout.of(clip)
        return AIDuckProgram(runs: run(clip, layout.introForward) + run(clip, layout.loopForward) + run(clip, layout.outro), loop: [])
    }
}

enum AIDuckFacing {
    static let hysteresis: CGFloat = 40
    static let turnDuration: CFTimeInterval = 0.25

    static func mirrored(x: CGFloat, midX: CGFloat, current: Bool, settled: Bool) -> Bool {
        if settled {
            return x < midX
        }
        return current ? x < midX + hysteresis : x < midX - hysteresis
    }
}
