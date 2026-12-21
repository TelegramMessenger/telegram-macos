import Cocoa
import LoomAppKit
import WalletContext
import SceneEffects
import LoomCore
import LoomUI

@available(macOS 10.15, *)
final class WalletAmountHeroLoom {
    private weak var diamond: WalletAmountDiamondControl?

    func implement(_ libraries: LoomLibraries) {
        libraries.bindAction("walletAmount.replayDiamond") { [weak self] _ in
            self?.diamond?.hero.replay()
        }
        libraries.bindAction("walletAmount.spinDiamond") { [weak self] (velocity: Double, decay: Double, _: LoomCall) in
            self?.diamond?.hero.spin(velocity, decay: decay)
        }
    }

    func layers(_ libraries: LoomLibraries) -> LoomHostedLayerFactory {
        weak var scene: InteractiveDiamondHostedLayer?
        libraries.bind.app.diamondTap { [self] x, _ in
            #if arch(arm64)
            scene?.tap(x: x)
            #else
            diamond?.hero.replay()
            #endif
        }
        libraries.bind.app.diamondDrag { dx, dy, vx, vy, began, ended, _ in
            scene?.drag(dx: dx, dy: dy, vx: vx, vy: vy, began: began, ended: ended)
        }
        return { element in
            #if arch(arm64)
            if element.style.image.hasPrefix("walletDiamond:") {
                let canvas = WalletDiamondCanvas()
                scene = canvas.scene
                return canvas
            }
            #endif
            return element.style.image.hasPrefix("walletStakingOk:") ? WalletLottieLayer() : nil
        }
    }

    var media: LoomNativeControlFactory {
        return { [self] element, _ in
            #if arch(arm64)
            guard element.style.image == "walletAmount.diamond" else { return nil }
            #else
            guard element.style.image == "walletAmount.diamond" || element.style.image.hasPrefix("walletDiamond:") else { return nil }
            #endif
            let control = WalletAmountDiamondControl()
            diamond = control
            return control
        }
    }

    #if arch(arm64)
    func takeTransferDiamond(beforeRelease: () -> Void = {}) -> WalletSendTransferAnimationSource? {
        return diamond?.takeTransferDiamond(beforeRelease: beforeRelease)
    }
    #endif
}

@available(macOS 10.15, *)
private final class WalletAmountDiamondControl: LoomNativePlaybackControl {
    let hero = WalletDiamondHeroView()
    private var element: Element?

    var view: NSView {
        #if arch(arm64)
        return hero.diamondView.slot.view
        #else
        return hero.animationView
        #endif
    }

    var hitPolicy: LoomNativeHitPolicy { .none }
    var followsAncestorOpacity: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        self.element = element
        hero.isDark = theme.isDark
        if case let .record(playback) = element.style.playback { hero.diamondWidth = CGFloat(playback["width"]?.asDouble ?? 0) }
    }

    func frame(for rect: CGRect) -> CGRect {
        hero.layout(rect.size)
        return rect
    }

    func setPlayable(_ playable: Bool) {
        hero.setPlayable(playable)
    }

    #if arch(arm64)
    func takeTransferDiamond(beforeRelease: () -> Void = {}) -> WalletSendTransferAnimationSource? {
        let loomView = sequence(first: view.superview, next: { $0?.superview }).compactMap { $0 as? LoomView }.first
        guard let source = hero.takeTransferDiamond() else { return nil }
        beforeRelease()
        if let element, let loomView {
            loomView.releaseNative(for: element)
        }
        return source
    }
    #endif
}

#if arch(arm64)
private final class WalletDiamondCanvas: LoomHostedLayer {
    let layer = CALayer()
    let scene = InteractiveDiamondHostedLayer()
    var playsMedia: Bool { true }

    init() { layer.addSublayer(scene.layer) }

    func setPlayable(_ playable: Bool) { scene.setPlayable(playable) }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard case let .record(playback) = element.style.playback, let height = playback["canvas"]?.asDouble else { return }
        let frame = CGRect(x: 0, y: (size.height - height) / 2, width: size.width, height: height)
        if scene.layer.frame != frame {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scene.layer.frame = frame
            CATransaction.commit()
        }
        scene.update(element, size: frame.size, scale: scale, space: space, theme: theme)
    }
}
#endif
