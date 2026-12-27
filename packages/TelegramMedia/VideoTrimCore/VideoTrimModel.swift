import Foundation
import TelegramRust

public struct VideoTrimModel: Equatable {
    public static let height: CGFloat = 48
    public static let stripHeight: CGFloat = 40
    public static let radius: CGFloat = 9
    public static let handleWidth: CGFloat = 12
    public static let hitSlop: CGFloat = 12
    public static let rangeDragThreshold: CGFloat = 3
    public static let playheadHitWidth: CGFloat = 8
    public static let snapDistance: CGFloat = 3
    public static let keyboardStep: Double = 0.25
    public static let gripSize = CGSize(width: 2, height: 11)
    public static let frameLineWidth: CGFloat = 1.5
    public static let collapsedInset: CGFloat = 4
    public static let defaultColor = "#ffffff"
    public static let trimmingColor = "#f8d74a"
    public static let storyTrimmingColor = "#ffd300"

    public enum Drag: Equatable {
        case left(value: Double)
        case right(value: Double)
        case seek(originX: CGFloat)
        case pendingRange(start: Double, end: Double)
        case range(start: Double, end: Double)
        case pendingTrack
        case track(lastDx: CGFloat)

        public var isTrimming: Bool {
            switch self {
            case .left, .right, .range: return true
            case .seek, .pendingRange, .pendingTrack, .track: return false
            }
        }
    }

    public enum Effect: Equatable {
        case beginTrimming
        case trim(start: Double, end: Double, isRight: Bool)
        case endTrimming
        case beginSeeking
        case seek(Double)
        case endSeeking
        case selectTrack
        case moveCollapsedTrack(CGFloat)
    }

    public struct Playhead: Equatable {
        public let frame: CGRect
        public let isHidden: Bool

        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.isHidden == rhs.isHidden && NSEqualRects(lhs.frame, rhs.frame)
        }
    }

    public struct Layout: Equatable {
        public let strip: CGRect
        public let frame: CGRect
        public let showsFrame: Bool
        public let curtainLeftWidth: CGFloat
        public let curtainRightX: CGFloat
        public let curtainRightWidth: CGFloat
        public let leftGripX: CGFloat
        public let rightGripX: CGFloat
        public let gripY: CGFloat
        public let framePath: String
        public let color: String
        public let leftHandle: CGRect
        public let rightHandle: CGRect

        public static func == (lhs: Self, rhs: Self) -> Bool {
            NSEqualRects(lhs.strip, rhs.strip) && NSEqualRects(lhs.frame, rhs.frame)
                && lhs.showsFrame == rhs.showsFrame && lhs.curtainLeftWidth == rhs.curtainLeftWidth
                && lhs.curtainRightX == rhs.curtainRightX && lhs.curtainRightWidth == rhs.curtainRightWidth
                && lhs.leftGripX == rhs.leftGripX && lhs.rightGripX == rhs.rightGripX && lhs.gripY == rhs.gripY
                && lhs.framePath == rhs.framePath && lhs.color == rhs.color
                && NSEqualRects(lhs.leftHandle, rhs.leftHandle) && NSEqualRects(lhs.rightHandle, rhs.rightHandle)
        }
    }

    public struct MappedRun: Equatable {
        public let start: Double
        public let end: Double
        public let delay: Double
    }

    public var width: CGFloat = 1
    public var height: CGFloat = VideoTrimModel.height
    public private(set) var duration: Double = 0
    public private(set) var trimStart: Double = 0
    public private(set) var trimEnd: Double = 0
    public private(set) var position: Double = 0
    public private(set) var drag: Drag?
    public var isCollapsedTrack = false
    public var usesStoryTrimming = false
    public var minimumDuration: Double = 1.0
    public var maximumDuration: Double?
    public var isTrimmingEnabled = true
    public var canMoveCollapsedTrack = false
    public var isEnabled = true {
        didSet {
            if !isEnabled {
                drag = nil
            }
        }
    }

    public init() {}

    public var stripWidth: CGFloat { max(1, width) }

    public var stripRect: CGRect {
        let stripHeight = isCollapsedTrack ? max(0, height - Self.collapsedInset) : Self.stripHeight
        return NSMakeRect(0, floor((height - stripHeight) / 2), stripWidth, stripHeight)
    }

    public var timelineRect: CGRect {
        let strip = stripRect
        return NSMakeRect(Self.handleWidth, NSMinY(strip), max(0, NSWidth(strip) - Self.handleWidth * 2), NSHeight(strip))
    }

    public var leftHandleRect: CGRect {
        NSMakeRect(x(for: trimStart) - Self.handleWidth, NSMinY(stripRect), Self.handleWidth, NSHeight(stripRect))
    }

    public var rightHandleRect: CGRect {
        NSMakeRect(x(for: trimEnd), NSMinY(stripRect), Self.handleWidth, NSHeight(stripRect))
    }

    public var isTrimmed: Bool {
        duration > 0 && (trimStart > 0.01 || trimEnd < duration - 0.01)
    }

    public var color: String {
        let active = drag?.isTrimming == true
        if usesStoryTrimming { return active ? Self.storyTrimmingColor : Self.defaultColor }
        return (active || isTrimmed) ? Self.trimmingColor : Self.defaultColor
    }

    public mutating func update(duration: Double, trimStart: Double, trimEnd: Double, position: Double) {
        self.duration = duration
        if drag == nil {
            self.trimStart = trimStart
            self.trimEnd = trimEnd
        }
        self.position = position
    }

    public mutating func setPosition(_ position: Double) {
        self.position = position
    }

    package func thumbnailRequest(displaySize: CGSize, scale: CGFloat) -> (size: CGSize, pixels: CGSize, count: Int)? {
        let input = stateWords + [Double(displaySize.width).bitPattern, Double(displaySize.height).bitPattern, Double(scale).bitPattern]
        var out = [UInt64](repeating: 0, count: 5)
        guard telegram_video_trim_query(2, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return nil }
        return (
            CGSize(width: Double(bitPattern: out[0]), height: Double(bitPattern: out[1])),
            CGSize(width: Double(bitPattern: out[2]), height: Double(bitPattern: out[3])),
            Int(out[4])
        )
    }

    public func x(for value: Double) -> CGFloat {
        let input = stateWords + [value.bitPattern]
        var out: [UInt64] = [0]
        _ = telegram_video_trim_query(0, input, input.count * 8, &out, 8)
        return CGFloat(Double(bitPattern: out[0]))
    }

    public func value(for x: CGFloat) -> Double {
        let input = stateWords + [Double(x).bitPattern]
        var out: [UInt64] = [0]
        _ = telegram_video_trim_query(1, input, input.count * 8, &out, 8)
        return Double(bitPattern: out[0])
    }

    public func playhead(adjoining: CGRect? = nil) -> Playhead {
        playhead(at: position, adjoining: adjoining)
    }

    public func playhead(at time: Double, adjoining: CGRect? = nil) -> Playhead {
        let input = stateWords + [
            time.bitPattern,
            adjoining == nil ? 0 : 1,
            Double(adjoining?.origin.x ?? 0).bitPattern,
            Double(adjoining?.origin.y ?? 0).bitPattern,
            Double(adjoining?.size.width ?? 0).bitPattern,
            Double(adjoining?.size.height ?? 0).bitPattern,
        ]
        var out = [UInt64](repeating: 0, count: 5)
        _ = telegram_video_trim_query(3, input, input.count * 8, &out, out.count * 8)
        return Playhead(
            frame: NSMakeRect(Double(bitPattern: out[0]), Double(bitPattern: out[1]), Double(bitPattern: out[2]), Double(bitPattern: out[3])),
            isHidden: out[4] != 0
        )
    }

    public var layout: Layout {
        let input = stateWords
        guard let bytes = telegram_video_trim_layout(0, input, input.count * 8).bytes, bytes.count >= 23 * 8 else {
            return Layout(strip: NSZeroRect, frame: NSZeroRect, showsFrame: false, curtainLeftWidth: 0, curtainRightX: 0, curtainRightWidth: 0, leftGripX: 0, rightGripX: 0, gripY: 0, framePath: "", color: Self.defaultColor, leftHandle: NSZeroRect, rightHandle: NSZeroRect)
        }
        func word(_ index: Int) -> UInt64 {
            let base = index * 8
            var result: UInt64 = 0
            for shift in 0 ..< 8 { result |= UInt64(bytes[base + shift]) << (shift * 8) }
            return result
        }
        func dbl(_ index: Int) -> CGFloat { CGFloat(Double(bitPattern: word(index))) }
        func rect(_ index: Int) -> CGRect { NSMakeRect(dbl(index), dbl(index + 1), dbl(index + 2), dbl(index + 3)) }
        let flags = word(22)
        let color = (flags >> 1) == 2 ? Self.storyTrimmingColor : ((flags >> 1) == 1 ? Self.trimmingColor : Self.defaultColor)
        return Layout(
            strip: rect(0),
            frame: rect(4),
            showsFrame: flags & 1 != 0,
            curtainLeftWidth: dbl(16),
            curtainRightX: dbl(17),
            curtainRightWidth: dbl(18),
            leftGripX: dbl(19),
            rightGripX: dbl(20),
            gripY: dbl(21),
            framePath: String(decoding: bytes[(23 * 8)...], as: UTF8.self),
            color: color,
            leftHandle: rect(8),
            rightHandle: rect(12)
        )
    }

    public static func mappedRun(at time: Double, until end: Double, offset: Double, trim: ClosedRange<Double>) -> MappedRun {
        let input = [time.bitPattern, end.bitPattern, offset.bitPattern, trim.lowerBound.bitPattern, trim.upperBound.bitPattern]
        var out: [UInt64] = [0, 0, 0]
        _ = telegram_video_trim_query(4, input, input.count * 8, &out, out.count * 8)
        return MappedRun(start: Double(bitPattern: out[0]), end: Double(bitPattern: out[1]), delay: Double(bitPattern: out[2]))
    }

    public static func framePath(width: CGFloat, height: CGFloat) -> String {
        let input = [Double(width).bitPattern, Double(height).bitPattern]
        guard let bytes = telegram_video_trim_frame_path(0, input, input.count * 8).bytes else { return "" }
        return String(decoding: bytes, as: UTF8.self)
    }

    public mutating func press(x pointX: CGFloat) -> [Effect] {
        runStep(0, Double(pointX).bitPattern)
    }

    public mutating func move(dx: CGFloat) -> [Effect] {
        runStep(1, Double(dx).bitPattern)
    }

    public mutating func release(x pointX: CGFloat) -> [Effect] {
        runStep(2, Double(pointX).bitPattern)
    }

    public mutating func step(forward: Bool) -> [Effect] {
        runStep(3, forward ? 1 : 0)
    }

    public func activation() -> [Effect] {
        var copy = self
        return copy.runStep(4, 0)
    }

    private var stateWords: [UInt64] {
        let encodedDrag: (UInt64, UInt64, UInt64)
        switch drag {
        case nil: encodedDrag = (0, 0, 0)
        case let .left(value)?: encodedDrag = (1, value.bitPattern, 0)
        case let .right(value)?: encodedDrag = (2, value.bitPattern, 0)
        case let .seek(originX)?: encodedDrag = (3, Double(originX).bitPattern, 0)
        case let .pendingRange(start, end)?: encodedDrag = (4, start.bitPattern, end.bitPattern)
        case let .range(start, end)?: encodedDrag = (5, start.bitPattern, end.bitPattern)
        case .pendingTrack?: encodedDrag = (6, 0, 0)
        case let .track(lastDx)?: encodedDrag = (7, Double(lastDx).bitPattern, 0)
        }
        let flags: UInt64 = (isCollapsedTrack ? 1 : 0)
            | (usesStoryTrimming ? 2 : 0)
            | (isTrimmingEnabled ? 4 : 0)
            | (canMoveCollapsedTrack ? 8 : 0)
            | (isEnabled ? 16 : 0)
            | (maximumDuration != nil ? 32 : 0)
            | (encodedDrag.0 << 8)
        return [
            Double(width).bitPattern,
            Double(height).bitPattern,
            duration.bitPattern,
            trimStart.bitPattern,
            trimEnd.bitPattern,
            position.bitPattern,
            minimumDuration.bitPattern,
            (maximumDuration ?? 0).bitPattern,
            flags,
            encodedDrag.1,
            encodedDrag.2,
        ]
    }

    private mutating func runStep(_ op: UInt64, _ arg: UInt64) -> [Effect] {
        let input = stateWords + [op, arg]
        var out = [UInt64](repeating: 0, count: 16)
        guard telegram_video_trim_step(0, input, input.count * 8, &out, out.count * 8) == TELEGRAM_RUST_DONE else { return [] }
        trimStart = Double(bitPattern: out[0])
        trimEnd = Double(bitPattern: out[1])
        position = Double(bitPattern: out[2])
        switch out[3] {
        case 1: drag = .left(value: Double(bitPattern: out[4]))
        case 2: drag = .right(value: Double(bitPattern: out[4]))
        case 3: drag = .seek(originX: CGFloat(Double(bitPattern: out[4])))
        case 4: drag = .pendingRange(start: Double(bitPattern: out[4]), end: Double(bitPattern: out[5]))
        case 5: drag = .range(start: Double(bitPattern: out[4]), end: Double(bitPattern: out[5]))
        case 6: drag = .pendingTrack
        case 7: drag = .track(lastDx: CGFloat(Double(bitPattern: out[4])))
        default: drag = nil
        }
        let count = min(3, Int(out[6]))
        var effects: [Effect] = []
        effects.reserveCapacity(count)
        for index in 0 ..< count {
            let base = 7 + index * 3
            switch out[base] {
            case 0: effects.append(.beginTrimming)
            case 1: effects.append(.trim(start: Double(bitPattern: out[base + 1]), end: Double(bitPattern: out[base + 2]), isRight: false))
            case 2: effects.append(.trim(start: Double(bitPattern: out[base + 1]), end: Double(bitPattern: out[base + 2]), isRight: true))
            case 3: effects.append(.endTrimming)
            case 4: effects.append(.beginSeeking)
            case 5: effects.append(.seek(Double(bitPattern: out[base + 1])))
            case 6: effects.append(.endSeeking)
            case 7: effects.append(.selectTrack)
            case 8: effects.append(.moveCollapsedTrack(CGFloat(Double(bitPattern: out[base + 1]))))
            default: break
            }
        }
        return effects
    }
}
