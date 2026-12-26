public struct Snapshot {
    public var time: PositionTime
    public var modelOffsetPx: Px
    public var presentedOffsetPx: Px
    public var top: PresentedPoint?
    public var isVisible: Bool

    public init(time: PositionTime, modelOffsetPx: Px, presentedOffsetPx: Px, top: PresentedPoint?, isVisible: Bool) {
        self.time = time
        self.modelOffsetPx = modelOffsetPx
        self.presentedOffsetPx = presentedOffsetPx
        self.top = top
        self.isVisible = isVisible
    }
}
