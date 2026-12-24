import Foundation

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

    public var stripWidth: CGFloat {
        return max(1, width)
    }

    package func thumbnailRequest(displaySize: CGSize, scale: CGFloat) -> (size: CGSize, pixels: CGSize, count: Int)? {
        let width = stripWidth
        let limit: CGFloat = 64
        guard width.isFinite, width > 1, displaySize.width.isFinite, displaySize.height.isFinite,
              displaySize.width > 0, displaySize.height > 0 else { return nil }
        let aspect = max(0.5, displaySize.width / displaySize.height)
        let size = CGSize(width: ceil(max(Self.stripHeight * aspect, width / limit)), height: Self.stripHeight)
        let pixels = CGSize(width: size.width * scale, height: size.height * scale)
        guard pixels.width > 0, pixels.width <= 4096, pixels.height > 0, pixels.height <= 4096,
              let count = Int(exactly: ceil(width / size.width)), count > 0, count <= Int(limit) else { return nil }
        return (size, pixels, count)
    }

    public var stripRect: CGRect {
        let stripHeight = isCollapsedTrack ? max(0, height - VideoTrimModel.collapsedInset) : VideoTrimModel.stripHeight
        return NSMakeRect(0, floor((height - stripHeight) / 2), stripWidth, stripHeight)
    }

    public var timelineRect: CGRect {
        let strip = stripRect
        let handle = VideoTrimModel.handleWidth
        return NSMakeRect(handle, NSMinY(strip), max(0, NSWidth(strip) - handle * 2), NSHeight(strip))
    }

    public var leftHandleRect: CGRect {
        return NSMakeRect(x(for: trimStart) - VideoTrimModel.handleWidth, NSMinY(stripRect), VideoTrimModel.handleWidth, NSHeight(stripRect))
    }

    public var rightHandleRect: CGRect {
        return NSMakeRect(x(for: trimEnd), NSMinY(stripRect), VideoTrimModel.handleWidth, NSHeight(stripRect))
    }

    public func x(for value: Double) -> CGFloat {
        let rect = timelineRect
        guard duration > 0 else {
            return NSMinX(rect)
        }
        return NSMinX(rect) + NSWidth(rect) * CGFloat(min(1, max(0, value / duration)))
    }

    public func value(for x: CGFloat) -> Double {
        let rect = timelineRect
        guard NSWidth(rect) > 0 else {
            return 0
        }
        return Double(min(1, max(0, (x - NSMinX(rect)) / NSWidth(rect)))) * duration
    }

    public var isTrimmed: Bool {
        return duration > 0 && (trimStart > 0.01 || trimEnd < duration - 0.01)
    }

    public var color: String {
        let active = drag?.isTrimming == true
        if usesStoryTrimming {
            return active ? VideoTrimModel.storyTrimmingColor : VideoTrimModel.defaultColor
        }
        return (active || isTrimmed) ? VideoTrimModel.trimmingColor : VideoTrimModel.defaultColor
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

    public func playhead(adjoining: CGRect? = nil) -> Playhead {
        return playhead(at: position, adjoining: adjoining)
    }

    public func playhead(at time: Double, adjoining: CGRect? = nil) -> Playhead {
        let rect = timelineRect
        let clamped = min(trimEnd, max(trimStart, time))
        let px = min(x(for: trimEnd), max(x(for: trimStart), x(for: clamped)))
        var top: CGFloat = 0, bottom = height
        if let adjoining, px >= NSMinX(adjoining), px <= NSMaxX(adjoining) {
            (top, bottom) = (min(top, NSMinY(adjoining)), max(bottom, NSMaxY(adjoining)))
        }
        let hidden = isCollapsedTrack || drag?.isTrimming == true || NSWidth(rect) <= 1
        return Playhead(frame: NSMakeRect(floor(px - 1), top, 2, bottom - top), isHidden: hidden)
    }

    public var layout: Layout {
        let strip = stripRect
        let startX = x(for: trimStart)
        let endX = x(for: trimEnd)
        let handle = VideoTrimModel.handleWidth
        let frame = NSMakeRect(startX - handle, NSMinY(strip), endX - startX + handle * 2, NSHeight(strip))
        let gripX = (handle - 1 - VideoTrimModel.gripSize.width) / 2
        return Layout(
            strip: strip,
            frame: frame,
            showsFrame: !isCollapsedTrack && isTrimmingEnabled,
            curtainLeftWidth: max(0, startX - 1),
            curtainRightX: endX + 1,
            curtainRightWidth: max(0, NSWidth(strip) - endX - 1),
            leftGripX: gripX,
            rightGripX: NSWidth(frame) - gripX - VideoTrimModel.gripSize.width,
            gripY: floor((NSHeight(strip) - VideoTrimModel.gripSize.height) / 2),
            framePath: VideoTrimModel.framePath(width: NSWidth(frame), height: NSHeight(frame)),
            color: color,
            leftHandle: NSInsetRect(leftHandleRect, -VideoTrimModel.hitSlop / 2, 0),
            rightHandle: NSInsetRect(rightHandleRect, -VideoTrimModel.hitSlop / 2, 0)
        )
    }

    public struct MappedRun: Equatable {
        public let start: Double
        public let end: Double
        public let delay: Double
    }

    public static func mappedRun(at time: Double, until end: Double, offset: Double, trim: ClosedRange<Double>) -> MappedRun {
        let start = min(trim.upperBound, max(trim.lowerBound, time - offset + trim.lowerBound))
        let finish = min(trim.upperBound, max(trim.lowerBound, end - offset + trim.lowerBound))
        return MappedRun(start: start, end: finish, delay: max(0, offset - time))
    }

    public static func framePath(width: CGFloat, height: CGFloat) -> String {
        let radius = VideoTrimModel.radius
        guard width.isFinite, height.isFinite, width >= radius * 2, height >= radius * 2 else {
            return ""
        }
        var path = roundedRectPath(NSMakeRect(0, 0, width, height), radius: radius)
        let sideInset = VideoTrimModel.handleWidth - 1
        let innerWidth = width - sideInset * 2
        let innerHeight = height - VideoTrimModel.frameLineWidth * 2
        if innerWidth >= 4, innerHeight >= 4 {
            path += " " + roundedRectPath(NSMakeRect(sideInset, VideoTrimModel.frameLineWidth, innerWidth, innerHeight), radius: 2)
        }
        return path
    }

    private static func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> String {
        let r = min(radius, NSWidth(rect) / 2, NSHeight(rect) / 2)
        let k = r * 0.5522847498
        let minX = NSMinX(rect)
        let minY = NSMinY(rect)
        let maxX = NSMaxX(rect)
        let maxY = NSMaxY(rect)
        var parts: [String] = []
        parts.append("M\(number(minX + r)) \(number(minY))")
        parts.append("H\(number(maxX - r))")
        parts.append("C\(number(maxX - r + k)) \(number(minY)) \(number(maxX)) \(number(minY + r - k)) \(number(maxX)) \(number(minY + r))")
        parts.append("V\(number(maxY - r))")
        parts.append("C\(number(maxX)) \(number(maxY - r + k)) \(number(maxX - r + k)) \(number(maxY)) \(number(maxX - r)) \(number(maxY))")
        parts.append("H\(number(minX + r))")
        parts.append("C\(number(minX + r - k)) \(number(maxY)) \(number(minX)) \(number(maxY - r + k)) \(number(minX)) \(number(maxY - r))")
        parts.append("V\(number(minY + r))")
        parts.append("C\(number(minX)) \(number(minY + r - k)) \(number(minX + r - k)) \(number(minY)) \(number(minX + r)) \(number(minY))")
        parts.append("Z")
        return parts.joined(separator: " ")
    }

    private static func number(_ value: CGFloat) -> String {
        var text = String(format: "%.3f", Double(value))
        while text.contains("."), text.hasSuffix("0") {
            text.removeLast()
        }
        if text.hasSuffix(".") {
            text.removeLast()
        }
        return text == "-0" ? "0" : text
    }

    public mutating func press(x pointX: CGFloat) -> [Effect] {
        if isCollapsedTrack {
            guard isEnabled else {
                return []
            }
            if canMoveCollapsedTrack {
                drag = .pendingTrack
                return []
            }
            return [.selectTrack]
        }
        guard isEnabled, duration > 0, NSWidth(timelineRect) > 0 else {
            return []
        }
        let slop = VideoTrimModel.hitSlop
        let left = leftHandleRect
        let right = rightHandleRect
        let startX = x(for: trimStart)
        let endX = x(for: trimEnd)
        let inRange = pointX >= startX - 2 && pointX <= endX + 2
        let onPlayhead = usesStoryTrimming && inRange && abs(pointX - x(for: position)) <= 3
        let inLeft = isTrimmingEnabled && !onPlayhead && pointX >= NSMinX(left) - slop && pointX < NSMaxX(left) + slop
        let inRight = isTrimmingEnabled && !onPlayhead && pointX >= NSMinX(right) - slop && pointX < NSMaxX(right) + slop
        if inLeft && (!inRight || abs(pointX - NSMidX(left)) <= abs(pointX - NSMidX(right))) {
            drag = .left(value: trimStart)
            return [.beginTrimming]
        } else if inRight {
            drag = .right(value: trimEnd)
            return [.beginTrimming]
        } else if inRange {
            if usesStoryTrimming, isTrimmingEnabled, abs(pointX - x(for: position)) > VideoTrimModel.playheadHitWidth {
                drag = .pendingRange(start: trimStart, end: trimEnd)
                return []
            }
            drag = .seek(originX: pointX)
            return [.beginSeeking] + seek(at: pointX)
        }
        return []
    }

    public mutating func move(dx: CGFloat) -> [Effect] {
        guard isEnabled, let drag else {
            return []
        }
        let width = NSWidth(timelineRect)
        guard isCollapsedTrack || (duration > 0 && width > 0) else {
            return []
        }
        let perPoint = width > 0 ? duration / Double(width) : 0
        let minimum = min(duration, minimumDuration)
        let maximum = min(duration, max(minimum, maximumDuration ?? duration))
        let shift = Double(dx) * perPoint
        switch drag {
        case let .left(value):
            let earliest = usesStoryTrimming ? 0 : max(0, trimEnd - maximum)
            trimStart = min(max(0, trimEnd - minimum), max(earliest, value + shift))
            if usesStoryTrimming {
                trimEnd = min(trimEnd, trimStart + maximum)
            }
            return [.trim(start: trimStart, end: trimEnd, isRight: false)]
        case let .right(value):
            let latest = usesStoryTrimming ? duration : min(duration, trimStart + maximum)
            trimEnd = max(min(duration, trimStart + minimum), min(latest, value + shift))
            if usesStoryTrimming {
                trimStart = max(trimStart, trimEnd - maximum)
            }
            return [.trim(start: trimStart, end: trimEnd, isRight: true)]
        case let .pendingRange(start, end):
            guard abs(dx) >= VideoTrimModel.rangeDragThreshold else {
                return []
            }
            self.drag = .range(start: start, end: end)
            return [.beginTrimming] + moveRange(start: start, end: end, by: shift)
        case let .range(start, end):
            return moveRange(start: start, end: end, by: shift)
        case let .seek(originX):
            return seek(at: originX + dx)
        case .pendingTrack:
            guard abs(dx) >= VideoTrimModel.rangeDragThreshold else {
                return []
            }
            self.drag = .track(lastDx: dx)
            return [.beginTrimming, .moveCollapsedTrack(dx)]
        case let .track(lastDx):
            self.drag = .track(lastDx: dx)
            return [.moveCollapsedTrack(dx - lastDx)]
        }
    }

    public mutating func release(x pointX: CGFloat) -> [Effect] {
        guard let drag else {
            return []
        }
        self.drag = nil
        switch drag {
        case .left:
            var effects: [Effect] = []
            if trimEnd <= maximumDuration ?? duration, x(for: trimStart) - NSMinX(timelineRect) <= VideoTrimModel.snapDistance {
                trimStart = 0
                effects.append(.trim(start: trimStart, end: trimEnd, isRight: false))
            }
            effects.append(.endTrimming)
            return effects
        case .right:
            var effects: [Effect] = []
            if duration - trimStart <= maximumDuration ?? duration, NSMaxX(timelineRect) - x(for: trimEnd) <= VideoTrimModel.snapDistance {
                trimEnd = duration
                effects.append(.trim(start: trimStart, end: trimEnd, isRight: true))
            }
            effects.append(.endTrimming)
            return effects
        case .range, .track:
            return [.endTrimming]
        case .pendingTrack:
            return [.selectTrack]
        case .pendingRange:
            return [.beginSeeking] + seek(at: pointX) + [.endSeeking]
        case .seek:
            return [.endSeeking]
        }
    }

    public mutating func step(forward: Bool) -> [Effect] {
        guard isEnabled, !isCollapsedTrack, duration > 0 else {
            return []
        }
        let delta = forward ? VideoTrimModel.keyboardStep : -VideoTrimModel.keyboardStep
        return [.beginSeeking] + seek(to: position + delta) + [.endSeeking]
    }

    public func activation() -> [Effect] {
        guard isEnabled, isCollapsedTrack else {
            return []
        }
        return [.selectTrack]
    }

    private mutating func moveRange(start: Double, end: Double, by delta: Double) -> [Effect] {
        let length = end - start
        trimStart = min(max(0, duration - length), max(0, start + delta))
        trimEnd = min(duration, trimStart + length)
        return [.trim(start: trimStart, end: trimEnd, isRight: false)]
    }

    private mutating func seek(at pointX: CGFloat) -> [Effect] {
        return seek(to: value(for: pointX))
    }

    private mutating func seek(to time: Double) -> [Effect] {
        position = min(trimEnd, max(trimStart, time))
        return [.seek(position)]
    }
}
