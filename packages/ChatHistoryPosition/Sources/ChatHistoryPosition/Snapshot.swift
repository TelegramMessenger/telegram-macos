import Foundation

public struct Snapshot {
    public var time: PositionTime
    public var frame: Int64
    public var modelOffsetPx: Px
    public var presentedOffsetPx: Px
    public var top: PresentedPoint?
    public var input: InputPhase
    public var overscrollPx: Px
    public var isVisible: Bool

    public init(time: PositionTime, frame: Int64, modelOffsetPx: Px, presentedOffsetPx: Px, top: PresentedPoint?,
                input: InputPhase, overscrollPx: Px, isVisible: Bool) {
        self.time = time
        self.frame = frame
        self.modelOffsetPx = modelOffsetPx
        self.presentedOffsetPx = presentedOffsetPx
        self.top = top
        self.input = input
        self.overscrollPx = overscrollPx
        self.isVisible = isVisible
    }
}
