import Foundation; import LoomCore
import LoomUI

public struct LockdownDialogsHooks {
    public var startRadialDust: (LoomHost, LoomHost, LoomHost, CGPoint, LoomHost, @escaping () -> Void, @escaping () -> Void) -> (() -> Void)
    public var renderLockFrames: (Int) -> [LoomPixelImage?]

    public init(
        startRadialDust: @escaping (LoomHost, LoomHost, LoomHost, CGPoint, LoomHost, @escaping () -> Void, @escaping () -> Void) -> (() -> Void) = { _, _, _, _, _, _, done in
            done()
            return {}
        },
        renderLockFrames: @escaping (Int) -> [LoomPixelImage?] = { _ in [] }
    ) {
        self.startRadialDust = startRadialDust
        self.renderLockFrames = renderLockFrames
    }

    public private(set) static var shared = LockdownDialogsHooks()

    public static func install(_ hooks: LockdownDialogsHooks) {
        shared = hooks
    }
}
