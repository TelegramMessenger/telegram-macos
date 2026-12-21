import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit

@available(macOS 10.15, *)
final class WalletSendVisuals {
    private weak var diamond: WalletSendDiamondControl?
    private var refraction: Value = .null
    private weak var screen: LoomScreenController?

    func bind(_ screen: LoomScreenController) {
        self.screen = screen
    }

    func spinDiamond(_ velocity: Double, decay: Double) { diamond?.spin(velocity: velocity, decay: decay) }

    func refractDiamond(_ value: Value) {
        refraction = value
        #if arch(arm64)
        diamond?.refract(value)
        #endif
    }

    #if arch(arm64)
    func takeTransferDiamond() -> WalletSendTransferAnimationSource? {
        guard let source = diamond?.takeTransferDiamond() else { return nil }
        screen?.loomView?.releaseNative(id: "amount_diamond")
        return source
    }
    #endif

    func makeControl(_ element: Element) -> LoomNativeControl? {
        switch element.style.image {
        case "walletSend:diamond":
            let control = WalletSendDiamondControl()
            diamond = control
            #if arch(arm64)
            control.refract(refraction)
            #endif
            control.onExpanded = { [weak self] in _ = self?.screen?.handle("openingInterrupted") }
            return control
        default:
            return nil
        }
    }
}
