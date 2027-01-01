import Foundation; import PlatformServices
import LoomUI
import TelegramCore
import SwiftSignalKit
import TelegramContext
import InputDataUI
import LoomCore
import InputView
import SceneEffects
import TelegramEngineBackend

enum GiftResalePurchase {
    static func start(context: any AccountContextProtocol, gift: StarGift.UniqueGift, toPeerId: EnginePeer.Id, window: PlatformWindow, morphSource: (() -> PlatformHost?)? = nil, morphRegion: (() -> ModalMorphRegion?)? = nil, giftsContext: ProfileGiftsContext?, resaleContext: ResaleGiftsContext?, disposables: DisposableSet, call: LoomCall, onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?, onFinish: @escaping () -> Void) {
        let payments = context.engine.payments, key = PendingPurchases.Key(context.account, .slug("resale/\(gift.slug)"))
        if PendingPurchases.shared.waits(key) { return call.send("resaleState", ["pending", .null]) }
        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: toPeerId)) |> deliverOnMainQueue
        func form(ton: Bool) -> Signal<BotPaymentForm?, BotPaymentFormRequestError> {
            payments.fetchBotPaymentForm(source: .starGiftResale(slug: gift.slug, toPeerId: toPeerId, ton: ton, hideName: true, text: nil, entities: nil), themeParams: nil) |> map(Optional.init)
        }
        let starsFormSignal: Signal<BotPaymentForm?, BotPaymentFormRequestError> = gift.resellForTonOnly ? .single(nil) : form(ton: false)
        let tonFormSignal: Signal<BotPaymentForm?, BotPaymentFormRequestError> = StarGift.UniqueGift.resaleOnlyForStars ? .single(nil) : form(ton: true)
        call.send("resaleState", ["lookup", .null])
        let forms = combineLatest(peerSignal |> castError(BotPaymentFormRequestError.self), starsFormSignal, tonFormSignal) |> take(1) |> deliverOnMainQueue
        disposables.add(forms.start(next: { [weak window] peer, starsForm, tonForm in
            call.send("resaleState", ["idle", .null])
            guard let peer, let window, let form = starsForm ?? tonForm else { return }
            LoomModalMorphContext.withSource(morphSource) { LoomModalMorphContext.withRegion(morphRegion ?? LoomModalMorphContext.currentRegion) {
                confirm(context: context, gift: gift, peer: peer, toPeerId: toPeerId, starsForm: form, tonForm: tonForm ?? form, window: window, giftsContext: giftsContext, resaleContext: resaleContext, disposables: disposables, call: call, onPurchase: onPurchase, onFinish: onFinish)
            } }
        }, error: { _ in
            call.send("resaleState", ["failed", .null])
        }))
    }

    private static func confirm(context: any AccountContextProtocol, gift: StarGift.UniqueGift, peer: EnginePeer, toPeerId: EnginePeer.Id, starsForm: BotPaymentForm, tonForm: BotPaymentForm, window: PlatformWindow, giftsContext: ProfileGiftsContext?, resaleContext: ResaleGiftsContext?, disposables: DisposableSet, call: LoomCall, onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?, onFinish: @escaping () -> Void) {
        var buyForSelected: CurrencyAmount.Currency = gift.resellForTonOnly ? .ton : .stars
        var question: LoomQuestion?
        func formatted(_ value: Int64) -> String {
            CurrencyAmount(amount: StarsAmount(value: value, nanos: 0), currency: buyForSelected).fullyFormatted
        }

        func getData() -> Value {
            let form = buyForSelected == .stars ? starsForm : tonForm
            let resellStars = formatted(form.invoice.prices.first?.amount ?? 0)
            let infoText = peer.id == context.peerId
                ? L.star.nftGiftBuyConfirmSelf(gift.title, resellStars)
                : L.star.nftGiftBuyConfirm(gift.title, resellStars, peer._asPeer().displayTitle)

            return ["title": .string(L.star.nftGiftConfirmTitle), "text": .string(infoText), "ok": .string(L.star.nftGiftConfirmOk(resellStars)), "table": giftAttributeRows(gift)]
        }
        func header() -> LoomAskRegion {
            TransferUniqueGiftHeader.region(gift: gift, toPeer: peer, context: context, transferType: .buy(onlyTon: gift.resellForTonOnly), buyForSelected: buyForSelected, onBuyChanged: { updated in
                buyForSelected = updated
                question?.header = header()
                question?.update(getData())
            })
        }
        func ask(_ window: PlatformWindow, confirmed: @escaping () -> Void) {
            let asked = LoomQuestion(header: header())
            question = asked
            LoomAppUI.ask(spec: getData(), question: asked, for: window) { answer in
                question = nil
                if answer.ok { confirmed() }
            }
        }

        let topUpDisposable = MetaDisposable()
        disposables.add(topUpDisposable)

        var paying = false
        var purchased = false
        func payStep(_ message: Updated_ChatTextInputState?, _ isMessagePublic: Bool) {
            guard !paying, !purchased else { return }
            paying = true
            call.send("resaleState", ["paying", .null])
            func releasePayment() {
                paying = false
                call.send("resaleState", ["idle", .null])
            }
            let (text, entities) = giftPurchaseMessage(message)
            let hideName = !isMessagePublic
            let form = buyForSelected == .stars ? starsForm : tonForm
            let fullAmount = form.invoice.prices.first?.amount ?? 0

            func requestTopUp(required: Int64, balance: Int64) {
                if buyForSelected == .ton {
                    LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(required - balance))], presentation: .modal)
                    return
                }
                context.showStars(.buy(amount: required), in: window)
                topUpDisposable.set((context.starsContext.state
                |> filter { ($0?.balance.value ?? 0) >= required }
                |> take(1)
                |> deliverOnMainQueue).startStrict(next: { [weak window] _ in
                    guard let window else { return }
                    ask(window) { payStep(message, isMessagePublic) }
                }))
            }

            let balance = LoomAppDataAccountHooks.balance(buyForSelected == .ton ? context.tonContext : context.starsContext) |> take(1) |> map { $0?.balance ?? .zero }
            _ = (balance |> deliverOnMainQueue).startStandalone(next: { myBalance in
                if fullAmount > myBalance.value {
                    releasePayment()
                    requestTopUp(required: fullAmount, balance: myBalance.value)
                    return
                }
                let source: BotPaymentInvoiceSource = .starGiftResale(slug: gift.slug, toPeerId: toPeerId, ton: buyForSelected == .ton, hideName: hideName, text: text, entities: entities)

                func performPayment(_ formId: Int64, _ paidAmount: Int64) {
                    let resellAmount = formatted(paidAmount)
                    let key = PendingPurchases.Key(context.account, .slug("resale/\(gift.slug)"))
                    if PendingPurchases.shared.waits(key) { releasePayment(); return call.send("resaleState", ["pending", .null]) }
                    let payment = PendingPurchases.shared.payment(key, blocked: .fail(.generic)) { context.engine.payments.sendStarsPaymentForm(formId: formId, source: source) }
                    _ = payment.startStandalone(next: { result in
                        releasePayment()
                        switch result {
                        case let .done(_, _, purchasedGift):
                            _ = (LoomAppDataAccountHooks.balance(context.starsContext, force: true) |> take(1)).startStandalone()
                            context.tonContext.load(force: true)
                            context.starsSubscriptionsContext.load(force: true)
                            giftsContext?.removeStarGift(gift: .unique(gift))
                            resaleContext?.removeStarGift(gift: .unique(gift))
                            if peer.id == context.peerId {
                                PlayConfetti(for: window, stars: true)
                                LoomAppUI.toast(L.star.nftGiftBuySuccessSelf(gift.title, resellAmount), for: window)
                            } else {
                                LoomAppUI.toast(L.star.nftGiftBuySuccess(gift.title, resellAmount, peer._asPeer().displayTitle), for: window)
                                context.pushChat(peer.id)
                            }

                            let savedGift = purchasedGift.flatMap { $0.gift.id == gift.id ? $0 : nil }
                            onPurchase?(savedGift ?? .placeholder(gift: gift, reference: peer.id == context.peerId ? .slug(slug: gift.slug) : nil))
                            onFinish()
                            topUpDisposable.set(nil)
                            purchased = true
                        default:
                            break
                        }
                    }, error: { error in
                        paying = false
                        call.send("resaleState", ["failed", .string(StarsPaymentFormFailure(error).localizedText)])
                        topUpDisposable.set(nil)
                    })
                }

                let lookup = context.engine.payments.fetchBotPaymentForm(source: source, themeParams: nil) |> take(1) |> deliverOnMainQueue
                _ = lookup.startStandalone(next: { freshForm in
                    let freshAmount = freshForm.invoice.prices.first?.amount ?? 0
                    if freshAmount > fullAmount {
                        releasePayment()
                        let previousAmount = formatted(fullAmount)
                        let updatedAmount = formatted(freshAmount)
                        LoomAppUI.ask(L.star.nftGiftPriceChangedInfo(previousAmount, updatedAmount), title: L.star.nftGiftPriceChangedTitle, ok: L.star.nftGiftPriceChangedOK(updatedAmount), for: window) { answer in
                            guard answer.ok else { return }
                            if freshAmount > myBalance.value {
                                requestTopUp(required: freshAmount, balance: myBalance.value)
                            } else {
                                guard !paying, !purchased else { return }
                                paying = true
                                call.send("resaleState", ["paying", .null])
                                performPayment(freshForm.id, freshAmount)
                            }
                        }
                    } else {
                        performPayment(freshForm.id, freshAmount)
                    }
                }, error: { _ in
                    paying = false
                    call.send("resaleState", ["failed", .null])
                })
            })
        }

        ask(window) { [weak window] in
            if peer.id == context.peerId {
                payStep(nil, false)
            } else if let window, let controller = giftMessageComposer(gift, context: context, send: payStep) {
                LoomScreens.present(controller, for: window)
            }
        }
    }
}
