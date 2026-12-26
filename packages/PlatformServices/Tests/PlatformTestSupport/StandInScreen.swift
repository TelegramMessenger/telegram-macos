import Foundation
import PlatformServices

public final class StandInScreen: PlatformVideoSurface {
    public private(set) var frame: PlatformVideoFrame?, shown: [PlatformVideoFrame] = [], clears = 0, fills: Bool?
    public var willShow: (PlatformVideoFrame) -> Void = { _ in }, didShow: (PlatformVideoFrame) -> Void = { _ in }

    public init() {}

    public func show(_ frame: PlatformVideoFrame) {
        willShow(frame)
        self.frame = frame
        shown.append(frame)
        didShow(frame)
    }

    public func clear() { (frame, clears) = (nil, clears + 1) }
    public func setAspectFill(_ fill: Bool) { fills = fill }
}
