import Foundation
import PlatformServices
import WalletContext
import SceneEffects
import LoomCore
import LoomUI
import InputDataUI

extension LoomScreenArguments {
    var diamondScene: (Element) -> PremiumScene? {
        let environment = environment
        weak var account = account
        return { element in
            guard let environment, let account else { return nil }
            return PremiumScene("diamond", document: "diamond", element: element, environment: environment, account: account)
        }
    }
}

#if arch(arm64)
let walletDrawsDiamond = true
#else
let walletDrawsDiamond = false
#endif

@available(macOS 10.15, *)
final class WalletAmountHeroLoom {
    private let scene: (Element) -> PremiumScene?
    #if arch(arm64)
    private weak var diamond: PremiumScene?
    private var element: Element?
    #else
    private weak var diamond: WalletAmountDiamondControl?
    #endif

    var onHold: () -> Void = {}

    init(_ arguments: LoomScreenArguments) {
        scene = arguments.diamondScene
    }

    func implement(_ libraries: LoomLibraries) {
        libraries.bindAction("walletAmount.replayDiamond") { [weak self] _ in
            self?.replay()
        }
        libraries.bindAction("walletAmount.spinDiamond") { [weak self] (velocity: Double, decay: Double, _: LoomCall) in
            #if arch(arm64)
            self?.diamond?.handle(event: "spin", arguments: [.double(velocity), .double(decay)])
            #endif
        }
    }

    private func replay() {
        #if arch(arm64)
        diamond?.handle(event: "replay", arguments: [])
        #else
        diamond?.hero.replay()
        #endif
    }

    func layers(_ libraries: LoomLibraries) -> LoomHostedLayerFactory {
        libraries.bind.app.diamondTap { [self] _, _ in replay() }
        return { element in element.style.image.hasPrefix("walletStakingOk:") ? WalletLottieLayer() : nil }
    }

    var media: LoomNativeControlFactory {
        return { [self] element, _ in
            #if arch(arm64)
            guard element.style.image == "walletAmount.diamond", let control = scene(element) else { return nil }
            self.element = element
            control.onEvent = { [weak self] in if $0 == "held" { self?.onHold() } }
            #else
            guard element.style.image == "walletAmount.diamond" || element.style.image.hasPrefix("walletDiamond:") else { return nil }
            let control = WalletAmountDiamondControl()
            #endif
            diamond = control
            return control
        }
    }

    #if arch(arm64)
    func takeTransferDiamond(beforeRelease: () -> Void = {}) -> DiamondFlight? {
        guard let diamond, let element, let flight = DiamondFlight(diamond) else { return nil }
        beforeRelease()
        let loomView = sequence(first: flight.view.parentHost, next: { $0?.parentHost }).compactMap { $0 as? LoomView }.first
        _ = loomView?.releaseNativeControl(for: loomView?.element(id: element.style.id) ?? element)
        return flight
    }
    #endif
}

#if !arch(arm64)
@available(macOS 10.15, *)
private final class WalletAmountDiamondControl: LoomNativePlaybackControl, LoomHostProvider {
    let hero = WalletDiamondHeroView()

    var nativeHost: LoomHost { hero.animationView }
    var hitPolicy: LoomNativeHitPolicy { .none }
    var followsAncestorOpacity: Bool { true }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func frame(for rect: CGRect) -> CGRect {
        hero.layout(rect.size)
        return rect
    }

    func setPlayable(_ playable: Bool) {
        hero.setPlayable(playable)
    }
}
#endif
