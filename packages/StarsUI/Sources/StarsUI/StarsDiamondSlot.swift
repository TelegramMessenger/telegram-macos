import Foundation
import LoomCore
import LoomUI
import SceneEffects
import TelegramCore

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
