import Colors
import Foundation
import LoomCore
import LoomUI
import SceneEffects
import TelegramCore

public enum StarsMedia {
    public static func make(_ element: Element) -> LoomNativeControl? { element.style.image == "affiliate:coin" ? AffiliateCoinMedia() : StarsSceneView.media(element) }
}

final class StarsSceneView: LoomHostedControl {
    let scene: PremiumRotatingSceneView
    private let interactive: Bool
    private var appliedStar: Bool?
    private var appliedBackground: CGColor?

    override var hitPolicy: LoomNativeHitPolicy { interactive ? .view : .none }

    static func media(_ element: Element) -> LoomNativeControl? {
        guard element.kind == .media, let scene = mountScene(element.style.image, size: element.frame.size) else { return nil }
        guard case let .record(options) = element.style.playback else { return StarsSceneView(scene: scene, interactive: false) }
        if let scale = options["canvasScale"]?.asDouble, scale > 0 {
            scene.setCanvasSize(CGSize(width: element.frame.width * scale, height: element.frame.height * scale))
        }
        return StarsSceneView(scene: scene, interactive: options["interactive"]?.isTruthy == true)
    }

    private init(scene: PremiumRotatingSceneView, interactive: Bool) {
        self.scene = scene
        self.interactive = interactive
        super.init(scene.sceneView)
        view.layer?.isOpaque = false
    }

    override func update(_ element: Element, theme loomTheme: LoomTheme, animated: Bool) {
        view.isHidden = element.style.opacity == 0
        let shown = element.style.value > 0
        if shown != appliedStar {
            appliedStar = shown
            if shown {
                scene.showStar()
            } else {
                scene.hideStar()
            }
        }
        if let color = loomTheme.colorOrNil(element.style.tint), color != appliedBackground {
            appliedBackground = color
            scene.sceneBackground = PlatformColor(color)
        }
    }

    private static func mountScene(_ name: String, size: CGSize) -> PremiumRotatingSceneView? {
        let origin = CGRect(origin: .zero, size: size)
        let mounted: PremiumRotatingSceneView
        switch name {
        case "scene:goldenStar":
            mounted = GoldenStarSceneView(frame: origin)
        case "scene:premiumStar":
            mounted = PremiumStarSceneView(frame: origin)
        default:
            return nil
        }
        return mounted
    }
}

final class StarsDiamondSlot {
    private weak var diamond: InteractiveDiamondHostedLayer?

    func layer(_ element: Element, account: Account) -> LoomHostedLayer? {
        switch element.style.image {
        case "scene:diamond":
            let layer = InteractiveDiamondHostedLayer()
            diamond = layer
            return layer
        case "scene:diamondSticker":
            return GiftStickerHost(account: account, file: starsBundleStickerFile("diamond"), playPolicy: .loop)
        default:
            return nil
        }
    }

    func implement(_ libraries: LoomLibraries) {
        libraries.bind.app.diamondTap { [weak self] x, _ in self?.diamond?.tap(x: x) }
        libraries.bind.app.diamondDrag { [weak self] dx, dy, vx, vy, began, ended, _ in
            self?.diamond?.drag(dx: dx, dy: dy, vx: vx, vy: vy, began: began, ended: ended)
        }
    }
}
