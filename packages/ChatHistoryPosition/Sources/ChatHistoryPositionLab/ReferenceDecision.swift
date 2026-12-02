import Foundation
import ChatHistoryPosition

public struct ReferenceAnchor: Hashable {
    public var keyBefore: RowKey
    public var pointBeforePx: Px
    public var key: RowKey
    public var pointPx: Px
    public var screenYPx: Px

    public init(keyBefore: RowKey, pointBeforePx: Px, key: RowKey, pointPx: Px, screenYPx: Px) {
        self.keyBefore = keyBefore
        self.pointBeforePx = pointBeforePx
        self.key = key
        self.pointPx = pointPx
        self.screenYPx = screenYPx
    }
}

public struct ReferenceDecision: Hashable {
    public var offsetPx: Px
    public var documentPx: Px
    public var keys: [RowKey]
    public var mode: ModeSummary
    public var governing: String
    public var allowedDiscontinuity: Discontinuity?
    public var exemptions: Set<RecordFlag>
    public var anchor: ReferenceAnchor?

    public init(offsetPx: Px, documentPx: Px, keys: [RowKey], mode: ModeSummary, governing: String, allowedDiscontinuity: Discontinuity? = nil,
                exemptions: Set<RecordFlag> = [], anchor: ReferenceAnchor? = nil) {
        self.offsetPx = offsetPx
        self.documentPx = documentPx
        self.keys = keys
        self.mode = mode
        self.governing = governing
        self.allowedDiscontinuity = allowedDiscontinuity
        self.exemptions = exemptions
        self.anchor = anchor
    }

    public var exemptsAnchor: Bool {
        !exemptions.isDisjoint(with: RecordFlag.anchorExemptions)
    }
}
