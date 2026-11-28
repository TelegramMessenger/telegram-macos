import AlertsUI
import AppAnalytics
import Dispatch
import TGUIKit
import Postbox
import TelegramCore
import Localization
import InAppSettings
import InputDataUI
import TelegramUtils
import InputView
import ObjcUtils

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
    alert(for: chatInteraction.interactionContext.window, header: strings().chatSendPaymentConfirmationPriceChanged, info: strings().chatSendPaymentConfirmationPriceChangedInfo)
    return false
}

public func chatPaidMessageTextCount(_ input: ChatTextInputState) -> Int {
    return cut_long_message(input.attributes.isEmpty ? input.inputText.trimmed : input.inputText, 4096).count
}

private func chatPaidMessageStarsState(_ chatInteraction: ChatInteraction) -> StarsContext.State? {
    return chatInteraction.interactionContext.starsContext.currentState ?? chatInteraction.presentation.starsState
}

public func chatPaidMessageNeedsConfirmation(_ chatInteraction: ChatInteraction) -> Bool {
    return !chatInteraction.presentation.alwaysPaidMessage || chatPaidMessageStarsState(chatInteraction) == nil
}

public func chatPaidMessageBalanceCovers(_ chatInteraction: ChatInteraction, _ starsPrice: Int) -> Bool {
    guard let starsState = chatPaidMessageStarsState(chatInteraction) else {
        return true
    }
    return starsState.balance.value >= starsPrice
}

public func chatPaidMessageRememberChoice(_ chatInteraction: ChatInteraction, peerId: PeerId, price: StarsAmount, result: ConfirmResult) {
    guard result == .thrid, !chatInteraction.presentation.alwaysPaidMessage else {
        return
    }
    chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(true) }
    if !FastSettings.needConfirmPaid(peerId, price: Int(price.value)) {
        FastSettings.toggleCofirmPaid(peerId, price: Int(price.value))
    }
}

public func confirmChatPaidMessages(_ chatInteraction: ChatInteraction, count: Int, alwaysAsk: Bool = false, analyticsContext: AnalyticsContext, invoke: @escaping () -> Void, cancelled: @escaping () -> Void = {}) {
    let presentation = chatInteraction.presentation
    guard count > 0, let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer else {
        invoke()
        return
    }
    let context = chatInteraction.interactionContext
    let starsPrice = Int(payStars.value * Int64(count))
    let purchase: () -> Void = {
        cancelled()
        FeatureNavigationHooks.shared.showStarsPurchaseWithContext(context, context.window, .stars, nil, Int64(starsPrice), analyticsContext)
    }
    guard alwaysAsk || chatPaidMessageNeedsConfirmation(chatInteraction) else {
        if chatPaidMessageBalanceCovers(chatInteraction, starsPrice) {
            invoke()
        } else {
            purchase()
        }
        return
    }
    let amount = strings().starListItemCountOther(starsPrice)
    let messageCountText = strings().chatPayStarsConfirmMessagesOther(count)
    verifyChatSendPayment(for: context.window, header: strings().chatPayStarsConfirmTitle, information: strings().chatPayStarsConfirmText(peer.displayTitle, strings().starListItemCountOther(Int(payStars.value)), amount, messageCountText), ok: strings().chatPayStarsConfirmPayOther(count), option: alwaysAsk ? nil : strings().chatPayStarsConfirmCheckbox, analyticsContext: analyticsContext, successHandler: { result in
        guard chatPaidMessagePriceIsCurrent(chatInteraction, payStars) else {
            cancelled()
            return
        }
        if chatPaidMessageBalanceCovers(chatInteraction, starsPrice) {
            chatPaidMessageRememberChoice(chatInteraction, peerId: peer.id, price: payStars, result: result)
            invoke()
        } else {
            purchase()
        }
    }, cancelHandler: cancelled, dismissed: cancelled)
}
