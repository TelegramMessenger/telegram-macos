public struct SlotMachineValue: Hashable {
    public enum ReelValue: Int32 {
        case rolling
        case bar
        case berries
        case lemon
        case seven
        case sevenWin

        fileprivate var firstReelIndex: Int {
            switch self {
            case .sevenWin: return 3
            case .seven: return 4
            case .bar: return 5
            case .berries: return 6
            case .lemon: return 7
            case .rolling: return 8
            }
        }
    }

    public let left: ReelValue
    public let center: ReelValue
    public let right: ReelValue

    public init(rawValue: Int32?) {
        guard let rawValue, rawValue > 0 else {
            (left, center, right) = (.rolling, .rolling, .rolling)
            return
        }
        func reel(_ bits: Int32) -> ReelValue {
            switch bits {
            case 0: return .bar
            case 1: return .berries
            case 2: return .lemon
            case 3: return .seven
            default: return .rolling
            }
        }
        let value = rawValue - 1
        let reels = (reel(value & 3), reel((value >> 2) & 3), reel(value >> 4))
        (left, center, right) = reels == (.seven, .seven, .seven) ? (.sevenWin, .sevenWin, .sevenWin) : reels
    }

    public var is777: Bool {
        left == .sevenWin && center == .sevenWin && right == .sevenWin
    }

    public var jackpot: Bool {
        left == center && center == right && left != .rolling && left != .seven
    }

    public var packIndex: [Int] {
        [left.firstReelIndex, center.firstReelIndex + 6, right.firstReelIndex + 12]
    }
}

public let slotsEmoji: String = "🎰"
