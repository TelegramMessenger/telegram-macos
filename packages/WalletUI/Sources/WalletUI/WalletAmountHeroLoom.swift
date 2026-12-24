import Foundation
import PlatformServices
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
        libraries.bind.app.diamondTap { [self] _, _ in diamond?.hero.replay() }
        return { element in element.style.image.hasPrefix("walletStakingOk:") ? WalletLottieLayer() : nil }
    }

    var media: LoomNativeControlFactory {
        return { [self] element, _ in
            guard element.style.image == "walletAmount.diamond" || element.style.image.hasPrefix("walletDiamond:") else { return nil }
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
private final class WalletAmountDiamondControl: LoomNativePlaybackControl, LoomHostProvider {
    let hero = WalletDiamondHeroView()
    private var element: Element?

    var nativeHost: LoomHost {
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
