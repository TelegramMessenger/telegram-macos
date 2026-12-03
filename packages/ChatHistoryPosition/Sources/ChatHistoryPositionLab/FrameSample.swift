import Foundation
import ChatHistoryPosition

public struct FrameSample: Codable, Hashable {
    public enum Phase: String, Codable {
        case frame
        case beforeUpdate
        case afterUpdate
    }

    public var frame: Int
    public var time: Double
    public var phase: Phase
    public var isVisible: Bool
    public var topPt: Double
    public var bottomPt: Double
    public var pinPt: Double
    public var heightPt: Double
    public var modelOffsetPt: Double
    public var presentedOffsetPt: Double
    public var bottomSlackPt: Double
    public var rows: [RowSample]
    public var departing: [DepartingSample]
    public var mode: ModeSummary
    public var anchor: AnchorSample?
    public var input: InputSample?
    public var navigation: NavigationSample?
    public var highlights: [HighlightSample]
    public var commits: Int
    public var motions: Int
    public var blankPt: Double
    public var geometry: GeometrySample
    public var window: WindowEdges
    public var pagesOutstanding: [PageDirection]

    public init(frame: Int, time: Double, phase: Phase, isVisible: Bool = true, topPt: Double, bottomPt: Double, pinPt: Double,
                heightPt: Double, modelOffsetPt: Double, presentedOffsetPt: Double, bottomSlackPt: Double = 0, rows: [RowSample],
                departing: [DepartingSample] = [], mode: ModeSummary = .empty, anchor: AnchorSample? = nil, input: InputSample? = nil,
                navigation: NavigationSample? = nil, highlights: [HighlightSample] = [], commits: Int = 0, motions: Int = 0,
                blankPt: Double = 0, geometry: GeometrySample, window: WindowEdges = .whole, pagesOutstanding: [PageDirection] = []) {
        self.frame = frame
        self.time = time
        self.phase = phase
        self.isVisible = isVisible
        self.topPt = topPt
        self.bottomPt = bottomPt
        self.pinPt = pinPt
        self.heightPt = heightPt
        self.modelOffsetPt = modelOffsetPt
        self.presentedOffsetPt = presentedOffsetPt
        self.bottomSlackPt = bottomSlackPt
        self.rows = rows
        self.departing = departing
        self.mode = mode
        self.anchor = anchor
        self.input = input
        self.navigation = navigation
        self.highlights = highlights
        self.commits = commits
        self.motions = motions
        self.blankPt = blankPt
        self.geometry = geometry
        self.window = window
        self.pagesOutstanding = pagesOutstanding
    }

    public var isAtRest: Bool {
        motions == 0 && input == nil && navigation == nil
    }

    public func row(_ key: Int64) -> RowSample? {
        rows.first { $0.key == key }
    }

    public func isVisible(_ row: RowSample) -> Bool {
        row.visiblePt(top: topPt, bottom: bottomPt) >= 1.0 / Double(max(1, geometry.scale))
    }
}

public struct RowSample: Codable, Hashable {
    public var key: Int64
    public var index: Int
    public var flags: RowFlags
    public var layer: Int64
    public var modelTopPt: Double
    public var presentedTopPt: Double
    public var modelHeightPt: Double
    public var presentedHeightPt: Double
    public var realised: Bool
    public var contentTopPt: Double
    public var contentBottomPt: Double
    public var rowResidualPt: Double
    public var morphing: Bool
    public var opacity: Double
    public var recreated: Bool

    public init(key: Int64, index: Int, flags: RowFlags = [], layer: Int64, modelTopPt: Double, presentedTopPt: Double,
                modelHeightPt: Double, presentedHeightPt: Double, realised: Bool = true, contentTopPt: Double, contentBottomPt: Double,
                rowResidualPt: Double = 0, morphing: Bool = false, opacity: Double = 1, recreated: Bool = false) {
        self.key = key
        self.index = index
        self.flags = flags
        self.layer = layer
        self.modelTopPt = modelTopPt
        self.presentedTopPt = presentedTopPt
        self.modelHeightPt = modelHeightPt
        self.presentedHeightPt = presentedHeightPt
        self.realised = realised
        self.contentTopPt = contentTopPt
        self.contentBottomPt = contentBottomPt
        self.rowResidualPt = rowResidualPt
        self.morphing = morphing
        self.opacity = opacity
        self.recreated = recreated
    }

    public var presentedBottomPt: Double { presentedTopPt + presentedHeightPt }
    public var modelBottomPt: Double { modelTopPt + modelHeightPt }

    public func visiblePt(top: Double, bottom: Double) -> Double {
        max(0, min(presentedBottomPt, bottom) - max(presentedTopPt, top))
    }

    public var isMoving: Bool {
        morphing || rowResidualPt != 0 || presentedHeightPt != modelHeightPt
    }
}

public struct AnchorSample: Codable, Hashable {
    public var key: Int64
    public var pointPt: Double
    public var screenYPt: Double?
    public var presentedYPt: Double?
    public var modelYPt: Double?
    public var rowResidualPt: Double?
    public var morphing: Bool

    public init(key: Int64, pointPt: Double, screenYPt: Double?, presentedYPt: Double?, modelYPt: Double?, rowResidualPt: Double?, morphing: Bool) {
        self.key = key
        self.pointPt = pointPt
        self.screenYPt = screenYPt
        self.presentedYPt = presentedYPt
        self.modelYPt = modelYPt
        self.rowResidualPt = rowResidualPt
        self.morphing = morphing
    }
}

public struct DepartingSample: Codable, Hashable {
    public var key: Int64
    public var layer: Int64
    public var screenTopPt: Double
    public var heightPt: Double
    public var opacity: Double

    public init(key: Int64, layer: Int64, screenTopPt: Double, heightPt: Double, opacity: Double) {
        self.key = key
        self.layer = layer
        self.screenTopPt = screenTopPt
        self.heightPt = heightPt
        self.opacity = opacity
    }
}

public struct HighlightSample: Codable, Hashable {
    public var key: Int64
    public var id: UInt64
    public var startedAt: Double
    public var opacity: Double
    public var fading: Bool

    public init(key: Int64, id: UInt64, startedAt: Double, opacity: Double, fading: Bool) {
        self.key = key
        self.id = id
        self.startedAt = startedAt
        self.opacity = opacity
        self.fading = fading
    }
}

public struct InputSample: Codable, Hashable {
    public var kind: UserInputKind
    public var appliedDeltaPt: Double

    public init(kind: UserInputKind, appliedDeltaPt: Double) {
        self.kind = kind
        self.appliedDeltaPt = appliedDeltaPt
    }
}

public struct NavigationSample: Codable, Hashable {
    public var id: UInt64
    public var targetPt: Double
    public var style: String
    public var endsAt: Double

    public init(id: UInt64, targetPt: Double, style: String, endsAt: Double) {
        self.id = id
        self.targetPt = targetPt
        self.style = style
        self.endsAt = endsAt
    }
}

public struct GeometrySample: Codable, Hashable {
    public var scale: Int64
    public var offsetPx: Px
    public var documentPx: Px
    public var bottomSlackPx: Px
    public var rowCount: Int
    public var firstKey: Int64?
    public var lastKey: Int64?

    public init(scale: Int64, offsetPx: Px, documentPx: Px, bottomSlackPx: Px = 0, rowCount: Int, firstKey: Int64?, lastKey: Int64?) {
        self.scale = scale
        self.offsetPx = offsetPx
        self.documentPx = documentPx
        self.bottomSlackPx = bottomSlackPx
        self.rowCount = rowCount
        self.firstKey = firstKey
        self.lastKey = lastKey
    }
}

public enum Discontinuity: String, Codable {
    case openingFrameZero
    case instantPlacement
    case reflow
    case viewportHeight
    case scale
    case hidden
    case reducedMotion
    case carouselStart
    case teleportStart

    public var removesRowsWithoutGhost: Bool {
        switch self {
        case .carouselStart, .teleportStart, .instantPlacement, .openingFrameZero, .reducedMotion, .reflow, .viewportHeight, .scale: return true
        case .hidden: return false
        }
    }
}

public enum RecordFlag: String, Codable {
    case edgeClamped
    case handover
    case holdCoveredByHeader
    case holdCoveredByComposer
    case intentPlacement
    case navigating
    case tracking
    case settle
    case viewportResized
    case lockPlacement

    public static let anchorExemptions: Set<RecordFlag> = [.edgeClamped, .handover, .holdCoveredByHeader, .holdCoveredByComposer,
                                                           .intentPlacement, .navigating, .tracking, .viewportResized]
}

public struct ChangeRecord: Codable, Hashable {
    public var key: Int64
    public var deltaPt: Double
    public var location: String

    public init(key: Int64, deltaPt: Double, location: String) {
        self.key = key
        self.deltaPt = deltaPt
        self.location = location
    }
}

public struct RenameRecord: Codable, Hashable {
    public var from: Int64
    public var to: Int64

    public init(from: Int64, to: Int64) {
        self.from = from
        self.to = to
    }
}

public struct TransactionRecord: Codable, Hashable {
    public var sequence: UInt64
    public var frame: Int
    public var time: Double
    public var governing: String
    public var changes: [ChangeRecord]
    public var deleted: [Int64]
    public var inserted: [Int64]
    public var renamed: [RenameRecord]
    public var allowedDiscontinuity: Discontinuity?
    public var flags: Set<RecordFlag>
    public var animated: Bool
    public var motionDuration: Double

    public init(sequence: UInt64, frame: Int, time: Double, governing: String = "", changes: [ChangeRecord] = [], deleted: [Int64] = [],
                inserted: [Int64] = [], renamed: [RenameRecord] = [], allowedDiscontinuity: Discontinuity? = nil, flags: Set<RecordFlag> = [],
                animated: Bool = true, motionDuration: Double = 0.2) {
        self.sequence = sequence
        self.frame = frame
        self.time = time
        self.governing = governing
        self.changes = changes
        self.deleted = deleted
        self.inserted = inserted
        self.renamed = renamed
        self.allowedDiscontinuity = allowedDiscontinuity
        self.flags = flags
        self.animated = animated
        self.motionDuration = motionDuration
    }

    enum CodingKeys: String, CodingKey {
        case sequence
        case frame
        case time
        case governing
        case changes
        case deleted
        case inserted
        case renamed
        case allowedDiscontinuity
        case flags
        case animated
        case motionDuration
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(sequence, forKey: .sequence)
        try container.encode(frame, forKey: .frame)
        try container.encode(time, forKey: .time)
        try container.encode(governing, forKey: .governing)
        try container.encode(changes, forKey: .changes)
        try container.encode(deleted, forKey: .deleted)
        try container.encode(inserted, forKey: .inserted)
        try container.encode(renamed, forKey: .renamed)
        try container.encodeIfPresent(allowedDiscontinuity, forKey: .allowedDiscontinuity)
        try container.encode(flags.map { $0.rawValue }.sorted(), forKey: .flags)
        try container.encode(animated, forKey: .animated)
        try container.encode(motionDuration, forKey: .motionDuration)
    }
}

public struct DecisionRecord: Codable, Hashable {
    public var sequence: UInt64
    public var frame: Int
    public var offsetPx: Px
    public var mode: ModeSummary
    public var anchor: String
    public var motion: String
    public var navigation: String
    public var ended: [String]
    public var highlights: [String]
    public var requests: [String]
    public var appliedIntents: [UInt64]
    public var holdRelease: HoldRelease?
    public var instantReason: InstantReason?
    public var expected: ExpectedGeometry
    public var goDown: GoDownState

    public init(sequence: UInt64, frame: Int, offsetPx: Px, mode: ModeSummary = .empty, anchor: String = "", motion: String = "",
                navigation: String = "", ended: [String] = [], highlights: [String] = [], requests: [String] = [],
                appliedIntents: [UInt64] = [], holdRelease: HoldRelease? = nil, instantReason: InstantReason? = nil,
                expected: ExpectedGeometry = .empty, goDown: GoDownState = .hidden) {
        self.sequence = sequence
        self.frame = frame
        self.offsetPx = offsetPx
        self.mode = mode
        self.anchor = anchor
        self.motion = motion
        self.navigation = navigation
        self.ended = ended
        self.highlights = highlights
        self.requests = requests
        self.appliedIntents = appliedIntents
        self.holdRelease = holdRelease
        self.instantReason = instantReason
        self.expected = expected
        self.goDown = goDown
    }

    public init(_ decision: Decision, frame: Int) {
        self.init(sequence: decision.sequence, frame: frame, offsetPx: decision.offsetPx, mode: decision.mode,
                  anchor: String(describing: decision.anchor), motion: String(describing: decision.motion),
                  navigation: String(describing: decision.navigation), ended: decision.ended.map { String(describing: $0) },
                  highlights: decision.highlights.map { String(describing: $0) }, requests: decision.requests.map { String(describing: $0) },
                  appliedIntents: decision.appliedIntents.map { $0.raw }, holdRelease: decision.holdRelease,
                  instantReason: decision.instantReason, expected: decision.expected, goDown: decision.goDown)
    }
}

public struct EventRecord: Codable, Hashable {
    public var frame: Int
    public var kind: String
    public var detail: String

    public init(frame: Int, kind: String, detail: String) {
        self.frame = frame
        self.kind = kind
        self.detail = detail
    }
}
