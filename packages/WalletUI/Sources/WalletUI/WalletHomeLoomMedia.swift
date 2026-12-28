import Foundation
import TelegramContext
import WalletContext
import LoomCore
import LoomUI
import InputDataUI

@available(macOS 10.15, *)
final class WalletHomeLoomMedia {
    static let transferPrefix = "wallet.transfer:"

    private let context: any AccountContextProtocol
    let grid: WalletCollectablesGrid
    let cardSession: WalletCardSession
    private let transferControl: (String, any LoomMediaSlot) -> LoomNativeControl?

    init(context: any AccountContextProtocol, stage: WalletCollectablesStage, host: @escaping () -> LoomView?, transferControl: @escaping (String, any LoomMediaSlot) -> LoomNativeControl?, receive: @escaping (LoomModalSource) -> Void, openCollectible: @escaping (WalletContext.Collectible, String) -> Void) {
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
            return transferControl(String(element.style.image.dropFirst(Self.transferPrefix.count)), element)
        }
    }

    var layers: LoomHostedLayerFactory {
        { [weak self] element in
            self.flatMap { media in WalletCollectibleImages.lottie(element, context: media.context, synchronous: false, item: { media.grid.items[$0] }) }
        }
    }
}
