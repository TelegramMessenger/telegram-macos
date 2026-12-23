import Foundation
import LoomCore
import LoomUI
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramContext
import InputDataUI

public struct AffiliateCoinSceneHost {
    public let view: PlatformHost
    public let playAgain: () -> Void

    public init(view: PlatformHost, playAgain: @escaping () -> Void) {
        self.view = view
        self.playAgain = playAgain
    }
}

public enum AffiliateUIHooks {
    public static var makeCoinScene: (CGSize) -> AffiliateCoinSceneHost? = { _ in nil }
}

final class AffiliateCoinMedia: LoomHostProvider {
    private let slot = LoomLayerSlot(interactive: true)
    var nativeHost: LoomHost { slot.view }
    private var scene: AffiliateCoinSceneHost?
    private var replay: SwiftSignalKit.Timer?

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    func frame(for rect: CGRect) -> CGRect {
        let frame = CGRect(x: rect.minX, y: rect.minY - 30, width: rect.width, height: 150)
        if let scene {
            scene.view.frame.origin = NSPoint(x: round((frame.width - scene.view.frame.width) / 2), y: 0)
        } else if frame.width > 0, let scene = AffiliateUIHooks.makeCoinScene(frame.size) {
            slot.view.attachSlot(scene.view, below: nil)
            self.scene = scene
            let playAgain = scene.playAgain
            let replay = SwiftSignalKit.Timer(timeout: 5, repeat: true, completion: {
                playAgain()
            }, queue: .mainQueue())
            self.replay = replay
            replay.start()
        }
        return frame
    }

    deinit {
        replay?.invalidate()
    }
}
