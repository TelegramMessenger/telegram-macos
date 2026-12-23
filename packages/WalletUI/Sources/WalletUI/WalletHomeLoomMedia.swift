import Foundation
import TelegramContext
import WalletContext
import LoomCore
import LoomUI
import SceneEffects
import TelegramTheme
import InputDataUI

@available(macOS 10.15, *)
final class WalletHomeLoomMedia {
    static let transferPrefix = "wallet.transfer:"

    private let context: any AccountContextProtocol
    let grid: WalletCollectablesGrid
    let cardSession: WalletCardSession
    private let transferControl: (String) -> TransferControl?

    init(context: any AccountContextProtocol, stage: WalletCollectablesStage, host: @escaping () -> LoomView?, transferControl: @escaping (String) -> TransferControl?, receive: @escaping (LoomModalSource) -> Void, openCollectible: @escaping (WalletContext.Collectible, String) -> Void) {
        self.context = context
        self.transferControl = transferControl
        cardSession = WalletCardSession(account: context.account)
        grid = WalletCollectablesGrid(context: context, stage: stage, host: host, open: openCollectible)
        cardSession.receive = { [weak cardSession] in
            receive(.region { [weak cardSession] in cardSession?.view.map { .init(view: $0, rect: $0.bounds) } })
        }
        cardSession.show(balance: nil, fiatRates: .null, name: "", address: "")
        stage.attach(card: cardSession)
        stage.attach(grid: grid)
    }

    var media: LoomNativeControlFactory {
        { [transferControl] element, _ in
            guard element.kind == .media, element.style.image.hasPrefix(Self.transferPrefix) else { return nil }
            return transferControl(String(element.style.image.dropFirst(Self.transferPrefix.count)))
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            self.flatMap { media in WalletCollectibleImages.lottie(element, context: media.context, synchronous: false, item: { media.grid.items[$0] }) }
        }
    }
}

@available(macOS 10.15, *)
final class TransferControl: LoomNativeAnimatedControl, LoomHostProvider {
    let diamond: InteractiveDiamondView
    var landed: (() -> Void)?
    private var values = ["width": 34.0, "speed": 2.0 * .pi / 26.0, "done": 0.0]
    private var isDark = theme.colors.isDark

    init(diamond: InteractiveDiamondView) {
        self.diamond = diamond
    }

    private(set) lazy var nativeHost: LoomHost = diamond.slot.view
    var followsAncestorMotion: Bool { true }
    var followsAncestorOpacity: Bool { true }
    var hitPolicy: LoomNativeHitPolicy { .none }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        isDark = theme.isDark
        draw()
    }

    func apply(_ values: [String: Double]) {
        self.values.merge(values) { $1 }
        draw()
    }

    func handle(event name: String, arguments: [Value]) {
        switch name {
        case "spin":
            diamond.spin(Float(arguments.first?.asDouble ?? 0), decay: Float(arguments.last?.asDouble ?? 0))
        case "landed":
            landed?()
        case "rest":
            diamond.isRenderingEnabled = false
        default:
            break
        }
    }

    private func draw() {
        diamond.updateWalletTransfer(width: CGFloat(values["width"] ?? 34), rotationSpeed: Float(values["speed"] ?? 0), completion: values["done"] == 1, isDark: isDark)
    }
}
