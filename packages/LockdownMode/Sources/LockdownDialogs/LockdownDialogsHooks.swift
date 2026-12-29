import Foundation; import LoomCore
import LoomUI
import SwiftSignalKit
import TelegramCore

public enum LockdownDialogsHooks {
    public static var peerAndContact: ((TelegramEngine, EnginePeer.Id) -> Signal<(EnginePeer?, Bool), NoError>)?
    public static var startRadialDust: (LoomHost, LoomHost, LoomHost, CGPoint, LoomHost, @escaping () -> Void, @escaping () -> Void) -> (() -> Void) = { _, _, _, _, _, _, done in
        done()
        return {}
    }
    public static var renderLockFrames: (Int) -> [LoomPixelImage?] = { _ in [] }
}
