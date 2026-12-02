import Foundation

public enum MotionPolicy: UInt8, Hashable, Codable {
    case standard
    case reduced
}

public struct PositionConfiguration: Hashable {
    public var navigationCurve = MotionCurve.navigation
    public var rowCurve = MotionCurve.rows
    public var settleCurve = MotionCurve.easeOut(duration: 0.2)
    public var motion = MotionPolicy.standard
    public var resumeMinimum: Double = 0.15
    public var highlightDuration: Double = 1.0
    public var supersedeFade: Double = 0.15
    public var interruptedVisiblePoints: Double = 10
    public var goDownThresholdPoints: Double = 40
    public var pageAheadViewports: Int64 = 2
    public var progressDelay: Double = 0.05
    public var expansionLockTimeout: Double = 2.0
    public var expansionStreamIdle: Double = 10.0
    public var inputIdle: Double = 0.1
    public var keyStepSettle: Double = 0.35
    public var returnStackLimit: Int = 64
    public var hiddenArrivalLimit: Int = 999
    public var anchorScanLimit: Int = 64
    public var logCapacity: Int = 400
    public var recordsFirstKey = true

    public init() {}
}
