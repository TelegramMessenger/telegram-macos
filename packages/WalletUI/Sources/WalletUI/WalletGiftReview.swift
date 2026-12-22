import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

public struct WalletGiftReviewHeaderRegion {
    public var state: [String: Value]
    public var images: LoomImageSource?
    public var layers: LoomHostedLayerFactory?
    public var onEvent: ((String, [Value]) -> Void)?

    public init(state: [String: Value], images: LoomImageSource?, layers: LoomHostedLayerFactory?, onEvent: ((String, [Value]) -> Void)?) {
        self.state = state
        self.images = images
        self.layers = layers
        self.onEvent = onEvent
    }
}

final class WalletGiftReviewHeader: LoomScreenLibrary {
    private let make: (@escaping () -> Void) -> WalletGiftReviewHeaderRegion
    private var region: WalletGiftReviewHeaderRegion?
    private weak var modal: LoomScreenModal?

    init(_ make: @escaping (@escaping () -> Void) -> WalletGiftReviewHeaderRegion) { self.make = make }

    func bind(_ screen: inout LoomScreenConfiguration) {
        let compact = LoomMenuHost.evaluate("wallet.giftReview", bundle: .module, handler: "resolve", arguments: [screen.state["review"] ?? .null])?.isTruthy == true
        region = compact ? nil : make { [weak self] in self?.modal?.close() }
        screen.state.merge(["compact": .bool(compact), "giftHeader": region?.state["header"] ?? .null]) { $1 }
        (screen.layers, screen.images) = (region?.layers, region?.images)
    }

    func attach(_ screen: LoomScreenController) {
        modal = screen.hostModal
        if let event = region?.onEvent { screen.onEvent = event }
    }
}
