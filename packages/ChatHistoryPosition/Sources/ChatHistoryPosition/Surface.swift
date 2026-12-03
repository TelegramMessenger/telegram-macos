import Foundation

public struct PresentedRowRect: Hashable, Codable {
    public var key: RowKey
    public var screenTopPx: Px
    public var heightPx: Px

    public init(key: RowKey, screenTopPx: Px, heightPx: Px) {
        self.key = key
        self.screenTopPx = screenTopPx
        self.heightPx = heightPx
    }

    public var screenBottomPx: Px { screenTopPx + heightPx }
}

public protocol PositionEventSink: AnyObject {
    func surface(_ surface: PositionSurface, emitted event: PositionEvent)
}

public protocol PositionSurface: AnyObject {
    var eventSink: PositionEventSink? { get set }
    func apply(_ decision: Decision, publish transaction: PositionTransaction?)
    func snapshot(at time: PositionTime) -> Snapshot
    func presentedRect(of key: RowKey) -> PresentedRowRect?
}
