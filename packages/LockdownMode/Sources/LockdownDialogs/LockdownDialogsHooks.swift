import Foundation; import LoomCore
import LoomUI

public enum LockdownDialogsHooks {
    public static var startRadialDust: (LoomHost, LoomHost, LoomHost, CGPoint, LoomHost, @escaping () -> Void, @escaping () -> Void) -> (() -> Void) = { _, _, _, _, _, _, done in
        done()
        return {}
    }
    public static var renderLockFrames: (Int) -> [LoomPixelImage?] = { _ in [] }
}
