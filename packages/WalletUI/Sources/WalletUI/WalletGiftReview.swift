import InputDataUI
import LoomCore
import LoomUI
import TelegramContext
import TelegramTheme

final class WalletGiftReviewHeader: LoomScreenLibrary {
    private let make: (@escaping () -> Void) -> ModalAlertData.LoomRegion?
    private var region: ModalAlertData.LoomRegion?
    private weak var modal: LoomScreenModal?

    init(_ make: @escaping (@escaping () -> Void) -> ModalAlertData.LoomRegion?) { self.make = make }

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
