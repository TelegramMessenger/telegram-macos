import Foundation
import ChatHistoryPosition

enum RowRef: Hashable {
    case r(Int)
    case key(Int64)
    case newest
}

enum OpeningSpec: Hashable {
    case newest
    case unread(row: Int)
    case saved(row: Int, distancePt: Double)
    case focus(row: Int, rect: FocusRect?)
    case anchorOnly(row: Int)
    case oldest
}

struct JumpSpec: Hashable {
    var placement: JumpPlacement = .center
    var rect: FocusRect?
    var animated = true
    var highlight: HighlightKind? = .message
    var skipsWhenFullyVisible = true
}

enum InsertSpec: Hashable { case before(RowRef), after(RowRef) }

extension InsertPoint {
    func referenceIndex(in range: Range<Int>, indexOf: (RowKey) -> Int?) -> Int {
        switch self {
        case .start: range.lowerBound
        case .end: range.upperBound
        case .index(let i): min(max(range.lowerBound + i, range.lowerBound), range.upperBound)
        case .after(let key): indexOf(key).map { $0 + 1 } ?? range.upperBound
        case .before(let key): indexOf(key) ?? range.lowerBound
        }
    }
}

enum LocationSpec: Hashable { case end, start, at(Double), whole }
enum RowSelection: Hashable { case all, rows([RowRef]) }

enum ScenarioStart: Hashable {
    case open(OpeningSpec)
    case reading(row: Int, offsetPt: Double)
    case pinned
    case held(row: Int, placement: JumpPlacement)
}

enum ScenarioEvent: Hashable {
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
    case goDown, toNewest, toOldest, reselect, hide, show, reSetLocation
    case keepInPlace(RowRef)
    case promptHold(RowRef, gapPt: Double)
    case input(SimInput)
    case insets(topPt: Double?, bottomPt: Double?, curve: MotionCurve?)
    case viewport(heightPt: Double)
    case scale(Int64)
}

struct Scenario: Hashable {
    var name: String
    var world: World = .w300()
    var start: ScenarioStart
    var events: [Int: [ScenarioEvent]] = [:]
    var frames = 60
    var coalescesPerFrame = true

    func at(_ frame: Int, _ events: ScenarioEvent...) -> Scenario {
        var copy = self
        copy.events[frame, default: []].append(contentsOf: events)
        copy.frames = max(copy.frames, frame + 1)
        return copy
    }

    func run(frames: Int) -> Scenario {
        var copy = self
        copy.frames = frames
        return copy
    }
}
