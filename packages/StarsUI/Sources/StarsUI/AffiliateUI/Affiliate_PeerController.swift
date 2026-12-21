import Cocoa
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import InputDataUI

public func Affiliate_PeerController(context: any AccountContextProtocol, peerId: PeerId, onlyDemo: Bool = false) -> LoomScreenHost? {
    LoomScreens.controller("affiliate.programs", context: context, state: ["peerId": .string(String(peerId.toInt64())), "onlyDemo": .bool(onlyDemo)]) as? LoomScreenController
}

public struct AffiliateCoinSceneHost {
    public let view: NSView
    public let playAgain: () -> Void

    public init(view: NSView, playAgain: @escaping () -> Void) {
        self.view = view
        self.playAgain = playAgain
    }
}

public enum AffiliateUIHooks {
    public static var makeCoinScene: (CGSize) -> AffiliateCoinSceneHost? = { _ in nil }
}

enum AffiliateCoin {
    static let media: LoomNativeControlFactory = { element, _ in
        element.style.image == "affiliate:coin" ? AffiliateCoinMedia() : nil
    }
}

private final class AffiliateCoinMedia: LoomNativeControl {
    let view = NSView(frame: .zero)
    private var scene: AffiliateCoinSceneHost?
    private var replay: SwiftSignalKit.Timer?

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    func frame(for rect: CGRect) -> CGRect {
        let frame = CGRect(x: rect.minX, y: rect.minY - 30, width: rect.width, height: 150)
        if let scene {
            scene.view.setFrameOrigin(NSPoint(x: round((frame.width - scene.view.frame.width) / 2), y: 0))
        } else if frame.width > 0, let scene = AffiliateUIHooks.makeCoinScene(frame.size) {
            view.addSubview(scene.view)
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
