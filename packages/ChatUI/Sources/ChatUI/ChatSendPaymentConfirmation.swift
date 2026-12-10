import AlertsUI
import AppAnalytics
import Dispatch
import InAppSettings
import FeatureNavigation
import InputDataUI
import InputView
import ObjcUtils
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
import Localization

public func verifyChatSendPayment(for window: Window, header: String, information: String, ok: String, option: String?, analyticsContext: AnalyticsContext, successHandler: @escaping (ConfirmResult) -> Void, cancelHandler: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) {
    let lifetime = analyticsContext.beginPresentation()
    var resolved = false
    verifyAlert(for: window, header: header, information: information, ok: ok, option: option, optionIsSelected: false, successHandler: { result in
        guard !resolved else { return }
        resolved = true
        let delivery = analyticsContext.beginPresentation()
        defer { delivery.end() }
        successHandler(result)
    }, cancelHandler: {
        guard !resolved else { return }
        resolved = true
        let delivery = analyticsContext.beginPresentation()
        defer { delivery.end() }
        cancelHandler()
    }, onDeinit: {
        DispatchQueue.main.async {
            let delivery = analyticsContext.beginPresentation()
            defer {
                lifetime.end()
                delivery.end()
            }
            if !resolved {
                resolved = true
                dismissed()
            }
        }
    })
}

public func chatPaidMessagePriceIsCurrent(_ chatInteraction: ChatInteraction, _ price: StarsAmount) -> Bool {
    if chatInteraction.presentation.sendPaidMessageStars == price {
        return true
    }
    alert(for: chatInteraction.interactionContext.window, header: L.chatSend.paymentConfirmationPriceChanged, info: L.chatSend.paymentConfirmationPriceChangedInfo)
    return false
}

public func chatPaidMessageTextCount(_ input: ChatTextInputState) -> Int {
    cut_long_message(input.attributes.isEmpty ? input.inputText.trimmed : input.inputText, 4096).count
}

public func confirmChatPaidMessages(_ interaction: ChatInteraction, count: Int, alwaysAsk: Bool = false, analyticsContext: AnalyticsContext, invoke: @escaping () -> Void, cancelled: @escaping () -> Void = {}) {
    let presentation = interaction.presentation
    guard count > 0, let price = presentation.sendPaidMessageStars, let peer = presentation.peer else {
        invoke()
        return
    }
    let context = interaction.interactionContext
    let total = Int(price.value * Int64(count))
    let deferred = interaction.captureDeferredSendAction()
    let balance: () -> StarsContext.State? = {
        context.starsContext.currentState ?? interaction.presentation.starsState
    }
    let finish: (ConfirmResult) -> Void = { result in
        guard chatPaidMessagePriceIsCurrent(interaction, price) else {
            cancelled()
            return
        }
        guard deferred.takeIfCurrent(onInvalidated: cancelled) else { return }
        if let balance = balance(), balance.balance.value < total {
            cancelled()
            AppActions.perform(.featureShowStarsPurchase, context, (context.window, .stars, nil, Int64(total), analyticsContext))
            return
        }
        if result == .thrid, !interaction.presentation.alwaysPaidMessage {
            interaction.update { $0.withUpdatedAlwaysPaidMessage(true) }
            if !FastSettings.needConfirmPaid(peer.id, price: Int(price.value)) {
                FastSettings.toggleCofirmPaid(peer.id, price: Int(price.value))
            }
        }
        invoke()
    }
    if alwaysAsk || !presentation.alwaysPaidMessage || balance() == nil {
        let perMessage = L.star.listItemCount(Int(price.value))
        let amount = L.star.listItemCount(total)
        let messages = L.chat.payStarsConfirmMessages(count)
        verifyChatSendPayment(for: context.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, perMessage, amount, messages), ok: L.chat.payStarsConfirmPay(count), option: alwaysAsk ? nil : L.chat.payStarsConfirmCheckbox, analyticsContext: analyticsContext, successHandler: finish, cancelHandler: cancelled, dismissed: cancelled)
    } else {
        finish(.basic)
    }
}

public func confirmLocationSendPayment(
    _ chatInteraction: ChatInteraction,
    presentation: ChatPresentationInterfaceState,
    context: any AccountContextProtocol,
    analyticsContext getAnalyticsContext: @escaping () -> AnalyticsContext,
    showPurchase: @escaping (Int64, AnalyticsContext) -> Void,
    invoke: @escaping () -> Void
) {
    let messagesCount = 1

    guard let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState else {
        invoke()
        return
    }
    let starsPrice = Int(payStars.value * Int64(messagesCount))
    let amount = L.star.listItemCount(starsPrice)

    let buyMore: () -> Void = {
        let presentation = getAnalyticsContext().beginPresentation()
        defer { presentation.end() }
        showPurchase(Int64(starsPrice), getAnalyticsContext())
    }

    if !presentation.alwaysPaidMessage {
        let messageCountText = L.chat.payStarsConfirmMessages(messagesCount)
        let confirmationPresentation = getAnalyticsContext().beginPresentation()
        verifyAlert(for: context.window, header: L.chat.payStarsConfirmTitle, information: L.chat.payStarsConfirmText(peer.displayTitle, amount, amount, messageCountText), ok: L.chat.payStarsConfirmPay(messagesCount), option: L.chat.payStarsConfirmCheckbox, optionIsSelected: false, successHandler: { result in
            let presentation = getAnalyticsContext().beginPresentation()
            defer { presentation.end() }
            if starsState.balance.value >= starsPrice {
                chatInteraction.update({ current in
                    return current
                        .withUpdatedAlwaysPaidMessage(result == .thrid)
                })
                if result == .thrid {
                    FastSettings.toggleCofirmPaid(peer.id, price: starsPrice)
                }
                invoke()
            } else {
                buyMore()
            }
        }, onDeinit: { confirmationPresentation.end() })
    } else {
        if starsState.balance.value >= starsPrice {
            invoke()
        } else {
            buyMore()
        }
    }
}
