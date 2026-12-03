import Cocoa

public struct VideoScrubberValues : Equatable {
    public let movePos: CGFloat
    public let leftTrim: CGFloat
    public let rightTrim: CGFloat
    public let minDist: CGFloat
    public let maxDist: CGFloat
    public let paused: Bool
    public let keyFrame: CGFloat?
    public let suspended: Bool
    public init(movePos: CGFloat, keyFrame: CGFloat?, leftTrim: CGFloat, rightTrim: CGFloat, minDist: CGFloat, maxDist: CGFloat, paused: Bool, suspended: Bool) {
        self.movePos = movePos
        self.keyFrame = keyFrame
        self.leftTrim = leftTrim
        self.rightTrim = rightTrim
        self.minDist = minDist
        self.paused = paused
        self.maxDist = maxDist
        self.suspended = suspended
    }
    
    public func withUpdatedMove(_ movePos: CGFloat) -> VideoScrubberValues {
        return VideoScrubberValues(movePos: min(max(0, movePos), 1), keyFrame: keyFrame, leftTrim: leftTrim, rightTrim: rightTrim, minDist: minDist, maxDist: maxDist, paused: paused, suspended: suspended)
    }
}
