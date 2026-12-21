import Foundation
import ChatHistoryPosition

struct FrameSample: Hashable {
    enum Phase { case frame, beforeUpdate, afterUpdate }

    var frame: Int
    var time: Double
    var phase: Phase
    var isVisible = true
    var topPt: Double
    var bottomPt: Double
    var pinPt: Double
    var heightPt: Double
    var modelOffsetPt: Double
    var presentedOffsetPt: Double
    var bottomSlackPt = 0.0
    var rows: [RowSample]
    var departing: [DepartingSample] = []
    var mode: ModeSummary = .empty
    var anchor: AnchorSample?
    var hasInput = false
    var isNavigating = false
    var motions = 0
    var blankPt = 0.0
    var scale: Int64
    var rowCount: Int
    var window: WindowEdges = .whole
    var pagesOutstanding: [PageDirection] = []

    var isAtRest: Bool { motions == 0 && !hasInput && !isNavigating }
    func row(_ key: Int64) -> RowSample? { rows.first { $0.key == key } }
    func isVisible(_ row: RowSample) -> Bool { row.visiblePt(top: topPt, bottom: bottomPt) >= 1.0 / Double(max(1, scale)) }
}

struct RowSample: Hashable {
    var key: Int64
    var index: Int
    var flags: RowFlags = []
    var layer: Int64
    var modelTopPt: Double
    var presentedTopPt: Double
    var modelHeightPt: Double
    var presentedHeightPt: Double
    var realised = true
    var rowResidualPt = 0.0
    var morphing = false
    var opacity = 1.0

    var presentedBottomPt: Double { presentedTopPt + presentedHeightPt }
    var modelBottomPt: Double { modelTopPt + modelHeightPt }
    var isMoving: Bool { morphing || rowResidualPt != 0 || presentedHeightPt != modelHeightPt }
    func visiblePt(top: Double, bottom: Double) -> Double { max(0, min(presentedBottomPt, bottom) - max(presentedTopPt, top)) }
}

struct AnchorSample: Hashable {
    var key: Int64
    var pointPt: Double
    var presentedYPt: Double?
    var modelYPt: Double?
    var rowResidualPt: Double?
    var morphing: Bool
}

struct DepartingSample: Hashable {
    var key: Int64
    var layer: Int64
    var opacity: Double
}

enum Discontinuity {
    case instant
    case hidden
    case teleport

    var removesRowsWithoutGhost: Bool { self != .hidden }
}

struct ChangeRecord: Hashable {
    var key: Int64
    var deltaPt: Double
    var location: String
}

struct RenameRecord: Hashable {
    var from: Int64
    var to: Int64
}

struct TransactionRecord: Hashable {
    var frame: Int
    var changes: [ChangeRecord] = []
    var deleted: [Int64] = []
    var inserted: [Int64] = []
    var renamed: [RenameRecord] = []
    var animated = true
    var motionDuration = 0.2
}
