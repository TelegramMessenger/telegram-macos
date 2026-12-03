import Foundation

public struct PositionCounters: Hashable {
    public var inputs = 0
    public var nodeVisits = 0
    public var lastInputNodeVisits = 0
    public var maxInputNodeVisits = 0
    public var fullWalks = 0
    public var storageGrowths = 0
    public var storageCopies = 0
    public var decisionArrays = 0
    public var offsetDrifts = 0

    public init() {}

    public var allocationEstimate: Int {
        storageGrowths + storageCopies + decisionArrays
    }
}
