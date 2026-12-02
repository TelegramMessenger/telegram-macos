import Foundation
import ChatHistoryPosition

public enum RowRef: Hashable {
    case r(Int)
    case key(Int64)
    case newest
    case oldest
    case anchor
    case target
}

public enum OpeningSpec: Hashable {
    case newest
    case unread(row: Int)
    case saved(row: Int, distancePt: Double)
    case focus(row: Int, rect: FocusRect?)
    case anchorOnly(row: Int)
    case oldest
}

public struct JumpSpec: Hashable {
    public var placement: JumpPlacement
    public var rect: FocusRect?
    public var animated: Bool
    public var highlight: HighlightKind?
    public var source: JumpSource
    public var skipsWhenFullyVisible: Bool

    public init(placement: JumpPlacement = .center, rect: FocusRect? = nil, animated: Bool = true, highlight: HighlightKind? = .message,
                source: JumpSource = .other, skipsWhenFullyVisible: Bool = true) {
        self.placement = placement
        self.rect = rect
        self.animated = animated
        self.highlight = highlight
        self.source = source
        self.skipsWhenFullyVisible = skipsWhenFullyVisible
    }
}

public enum InsertSpec: Hashable {
    case before(RowRef)
    case after(RowRef)
    case oldestEnd
    case newestEnd
}

public enum LocationSpec: Hashable {
    case end
    case start
    case at(Double)
    case whole
    case reflow
}

public enum RowSelection: Hashable {
    case all
    case rows([RowRef])
}

public enum ScenarioStart: Hashable {
    case open(OpeningSpec)
    case reading(row: Int, offsetPt: Double)
    case pinned
    case held(row: Int, placement: JumpPlacement)
}

public indirect enum ScenarioEvent: Hashable {
    case insert(count: Int, heightPt: Double, at: InsertSpec)
    case incoming(heightPt: Double)
    case delete([RowRef])
    case grow(RowRef, byPt: Double, at: LocationSpec, byUser: Bool)
    case setHeight(RowRef, pt: Double, at: LocationSpec)
    case rename(RowRef, toKey: Int64)
    case regroup([RowRef], intoKey: Int64, heightPt: Double)
    case move(RowRef, to: InsertSpec)
    case replaceWindow(rows: Range<Int>)
    case reflow(rows: RowSelection, factor: Double)
    case jump(RowRef, JumpSpec)
    case jumpUnloaded(historyIndex: Int, JumpSpec)
    case goDown
    case toNewest
    case toOldest
    case reselect
    case keepInPlace(RowRef)
    case reveal(RowRef, animated: Bool)
    case promptHold(RowRef, gapPt: Double)
    case ownSend(heightPt: Double)
    case input(SimInput)
    case lock(RowRef, pointPt: Double, LockKind)
    case unlock
    case insets(topPt: Double?, bottomPt: Double?, curve: MotionCurve?)
    case viewport(heightPt: Double)
    case scale(Int64)
    case hide
    case show
    case reSetLocation
    case separately([ScenarioEvent])
}

public struct Scenario: Hashable {
    public var name: String
    public var world: World
    public var start: ScenarioStart
    public var events: [Int: [ScenarioEvent]]
    public var frames: Int
    public var options: PositionSim.Options

    public init(name: String, world: World = .w300(), start: ScenarioStart, events: [Int: [ScenarioEvent]] = [:], frames: Int = 60,
                options: PositionSim.Options = PositionSim.Options()) {
        self.name = name
        self.world = world
        self.start = start
        self.events = events
        self.frames = frames
        self.options = options
    }

    public func at(_ frame: Int, _ events: ScenarioEvent...) -> Scenario {
        var copy = self
        copy.events[frame, default: []].append(contentsOf: events)
        copy.frames = max(copy.frames, frame + 1)
        return copy
    }

    public func run(frames: Int) -> Scenario {
        var copy = self
        copy.frames = frames
        return copy
    }
}
