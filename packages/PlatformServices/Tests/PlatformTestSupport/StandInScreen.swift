import Foundation
import PlatformServices

public final class StandInScreen: PlatformVideoSurface {
    private let lock = NSLock()
    private var state = (frame: PlatformVideoFrame?.none, shown: [PlatformVideoFrame](), clears: 0)
    public var frame: PlatformVideoFrame? { lock.withLock { state.frame } }
    public var shown: [PlatformVideoFrame] { lock.withLock { state.shown } }
    public var clears: Int { lock.withLock { state.clears } }
    public private(set) var fills: Bool?
    public var willShow: (PlatformVideoFrame) -> Void = { _ in }, didShow: (PlatformVideoFrame) -> Void = { _ in }

    public init() {}

    public func show(_ frame: PlatformVideoFrame) {
        willShow(frame)
        lock.withLock {
            state.frame = frame
            state.shown.append(frame)
        }
        didShow(frame)
    }

    public func clear() { lock.withLock { (state.frame, state.clears) = (nil, state.clears + 1) } }
    public func setAspectFill(_ fill: Bool) { fills = fill }
}
