import InputDataUI
import LoomCore
import PlatformServices
import TelegramContext
import TelegramCore

public struct StarGiftOnchainOfferFundingForm {
    public let close: () -> Void
    public let reopen: () -> Void
    public let isCurrent: () -> Bool
    public let finishPreparation: () -> Void

    public init(close: @escaping () -> Void = {}, reopen: @escaping () -> Void = {}, isCurrent: @escaping () -> Bool = { false }, finishPreparation: @escaping () -> Void) {
        self.close = close
        self.reopen = reopen
        self.isCurrent = isCurrent
        self.finishPreparation = finishPreparation
    }

    static func present(_ context: any AccountContextProtocol, _ window: PlatformWindow, _ gift: StarGift.UniqueGift, text: String = "", duration: Int32 = 172800) {
        guard let modal = LoomScreens.modal("stars.onchain_offer", context: context, state: [
            "giftTitle": .string(gift.title), "giftNumber": .int(Int(gift.number)),
            "giftMinimum": gift.minOfferNanotons.map { .int(Int($0)) } ?? .null,
            "giftFeeBasisPoints": gift.feeBps.map { .int(Int($0)) } ?? .null,
            "amountText": .string(text), "duration": .int(Int(duration)),
        ]) else { return }
        let screen = modal.screen
        screen.onPublish = { [weak screen, weak window] value in
            guard let screen, let window else { return }
            if value == "deposit" {
                AppActions.perform(.starsDepositForOnchainGiftOffer, context, (context.hostWindow, 0))
                return
            }
            guard let fields = value.asList, fields.count == 3, let amount = fields[0].asInt, amount > 0,
                  let duration = fields[1].asInt.flatMap(Int32.init(exactly:)), let text = fields[2].asString else { return }
            let draft: Value = .list([fields[0], fields[1]])
            var handedOff = false
            let form = StarGiftOnchainOfferFundingForm(
                close: { [weak screen] in
                    guard !handedOff, let screen else { return }
                    handedOff = true
                    if let modal = screen.hostModal?.modal { modal.close(animationType: .noneDelayed(duration: 0)) }
                    else { screen.finish(.null) }
                },
                reopen: { [weak window] in
                    guard handedOff, let window, Platform.current.application.windowState(window).isOrderedIn else { return }
                    handedOff = false
                    present(context, window, gift, text: text, duration: duration)
                },
                isCurrent: { [weak screen] in
                    if handedOff { return true }
                    guard let view = screen?.loomView, view.window != nil else { return false }
                    return view.runtime.value(of: "draft") == draft
                },
                finishPreparation: { [weak screen] in _ = screen?.handle("offerSettled") }
            )
            if AppActions.perform(.starsSendOnchainGiftOffer, context, (window, gift, Int64(amount), duration, form)) == nil {
                form.finishPreparation()
            }
        }
        LoomScreens.present(modal, for: window)
    }
}
