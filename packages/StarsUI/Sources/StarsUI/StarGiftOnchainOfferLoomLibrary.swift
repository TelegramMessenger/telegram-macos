import Cocoa
import CurrencyFormat
import InputDataUI
import LoomCore
import LoomTelegram
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public enum StarGiftOnchainOfferLoomLibrary {
    static func state(
        gift: StarGift.UniqueGift,
        initialAmount: String = "",
        initialDuration: Int32 = 172800
    ) -> [String: Value] {
        let minimum = starGiftOnchainOfferMinimum(gift.minOfferNanotons)
        return [
            "giftTitle": .string(gift.title),
            "giftNumber": .int(Int(gift.number)),
            "minText": .string(formatTonAmountText(minimum, maxDecimalPositions: nil)),
            "maxText": .string(formatTonAmountText(starGiftOnchainOfferMaximum, maxDecimalPositions: nil)),
            "amountText": .string(initialAmount),
            "duration": .int(Int(initialDuration)),
        ]
    }

    static func make(
        context: any AccountContextProtocol,
        window: Window,
        gift: StarGift.UniqueGift,
        initialAmount: String,
        initialDuration: Int32,
        submit: @escaping (_ amount: Int64, _ duration: Int32, _ fundingForm: StarGiftOnchainOfferFundingForm?) -> Void
    ) -> LoomLibraries {
        let session = Session(
            context: context,
            window: window,
            gift: gift,
            initialAmount: initialAmount,
            initialDuration: initialDuration,
            submit: submit
        )
        let libraries = LoomLibraries([LoomTelegramLibraries.onchainOffer])
        libraries.implement("onchainOffer.filterInput") { args in
            .string(filterInput(args.first?.asString ?? ""))
        }
        libraries.implement("onchainOffer.quote") { args in
            session.quote(args.first?.asString ?? "")
        }
        libraries.implementSource("onchainOffer.balance") { _, call, update in
            if let screen = (call.origin as? NSView).flatMap({ LoomScreenController.owner(of: $0) }) {
                let previous = screen.onClose
                screen.onClose = {
                    previous?()
                    session.markClosed()
                }
            }
            guard let walletBalance = AppActions.perform(.starsOnchainGiftOfferBalance, context, ()) else {
                update(.null)
                return {}
            }
            let disposable = (walletBalance |> deliverOnMainQueue).start(next: { value in
                update(value.map { .int(Int($0)) } ?? .null)
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("onchainOffer.syncDraft") { args, _ in
            guard args.count >= 2 else { return }
            session.syncDraft(text: args[0].asString ?? "", duration: Int32(args[1].asInt ?? Int(initialDuration)))
        }
        libraries.implementAction("onchainOffer.submit") { args, call in
            guard args.count >= 3 else { return }
            let event = args[0].text
            let text = args[1].asString ?? ""
            let duration = Int32(args[2].asInt ?? Int(initialDuration))
            session.prepare(text: text, duration: duration, event: event, call: call)
        }
        libraries.implementAction("onchainOffer.deposit") { _, _ in
            guard !session.preparing else { return }
            AppActions.perform(.starsDepositForOnchainGiftOffer, context, (context.window, 0))
        }
        libraries.implementAction("onchainOffer.markClosed") { _, _ in
            session.markClosed()
        }
        return libraries
    }

    static func filterInput(_ text: String) -> String {
        String(text.unicodeScalars.filter { scalar in
            scalar.isASCII && ((scalar.value >= 48 && scalar.value <= 57) || scalar.value == 46 || scalar.value == 44)
        })
    }

    private static let quoteShape = LoomShape.builder(["amount", "fiat", "grams", "proceeds"])

    private final class Session {
        let context: any AccountContextProtocol
        weak var window: Window?
        let gift: StarGift.UniqueGift
        let minimum: Int64
        let submit: (_ amount: Int64, _ duration: Int32, _ fundingForm: StarGiftOnchainOfferFundingForm?) -> Void
        var currentText: String
        var selectedDuration: Int32
        var closed = false
        var preparing = false

        init(
            context: any AccountContextProtocol,
            window: Window,
            gift: StarGift.UniqueGift,
            initialAmount: String,
            initialDuration: Int32,
            submit: @escaping (_ amount: Int64, _ duration: Int32, _ fundingForm: StarGiftOnchainOfferFundingForm?) -> Void
        ) {
            self.context = context
            self.window = window
            self.gift = gift
            self.minimum = starGiftOnchainOfferMinimum(gift.minOfferNanotons)
            self.submit = submit
            self.currentText = initialAmount
            self.selectedDuration = initialDuration
        }

        func quote(_ text: String) -> Value {
            guard let amount = starGiftOnchainOfferAmount(text, minimum: minimum) else {
                return StarGiftOnchainOfferLoomLibrary.quoteShape.make([.null, .string(""), .string(""), .string("")])
            }
            let fiat = starGiftOnchainOfferFiatEstimate(amount, context: context) ?? ""
            let grams = formatGramsText(amount, maxDecimalPositions: 9)
            let net = amount - starGiftOnchainPlatformFee(amount, basisPoints: gift.feeBps ?? 200)
            let proceeds = formatTonAmountText(net, maxDecimalPositions: nil)
            return StarGiftOnchainOfferLoomLibrary.quoteShape.make([
                .int(Int(amount)),
                .string(fiat),
                .string(grams),
                .string(proceeds),
            ])
        }

        func syncDraft(text: String, duration: Int32) {
            currentText = text
            selectedDuration = duration
        }

        func markClosed() {
            closed = true
        }

        func prepare(text: String, duration: Int32, event: String, call: LoomCall) {
            currentText = text
            selectedDuration = duration
            guard !closed, !preparing, let amount = starGiftOnchainOfferAmount(text, minimum: minimum) else {
                if !preparing {
                    call.send(event, [])
                }
                return
            }
            let draftAmount = text
            let draftDuration = duration
            preparing = true
            var handedOff = false
            let originView = call.origin as? NSView
            let context = self.context
            let gift = self.gift
            let submit = self.submit
            let minimum = self.minimum
            let form = StarGiftOnchainOfferFundingForm(
                close: { [weak originView] in
                    guard !handedOff else { return }
                    handedOff = true
                    guard let view = originView, let screen = LoomScreenController.owner(of: view) else { return }
                    if let modal = screen.hostModal?.modal {
                        modal.close(animationType: .noneDelayed(duration: 0))
                    } else {
                        screen.finish(.null)
                    }
                },
                reopen: { [weak window = self.window] in
                    guard handedOff, let window, window.isVisible else { return }
                    handedOff = false
                    if let controller = LoomScreens.modal(
                        "stars.onchain_offer",
                        context: context,
                        state: StarGiftOnchainOfferLoomLibrary.state(gift: gift, initialAmount: draftAmount, initialDuration: draftDuration),
                        native: [
                            "window": window,
                            "gift": gift,
                            "initialAmount": draftAmount,
                            "initialDuration": draftDuration,
                            "submit": submit,
                        ]
                    ) {
                        showModal(with: controller, for: window)
                    }
                },
                isCurrent: { [weak self] in
                    if handedOff { return true }
                    guard let self, !self.closed else { return false }
                    return starGiftOnchainOfferAmount(self.currentText, minimum: minimum) == amount && self.selectedDuration == draftDuration
                },
                finishPreparation: { [weak self] in
                    self?.preparing = false
                    call.send(event, [])
                }
            )
            submit(amount, draftDuration, form)
        }
    }
}
