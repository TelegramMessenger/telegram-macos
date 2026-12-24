import AppAnalytics
import Dispatch
import InAppSettings
import InputDataUI
import ChatInputText
import FoundationUtils
import Foundation; import LoomUI; import PlatformServices; import TelegramTheme
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomCore

public func verifyChatSendPayment(for window: PlatformWindow, header: String, information: String, ok: String, option: String?, analyticsContext: AnalyticsContext, successHandler: @escaping (ConfirmResult) -> Void, cancelHandler: @escaping () -> Void = {}, dismissed: @escaping () -> Void = {}) {
    let lifetime = analyticsContext.beginPresentation()
    var resolved = false
    LoomAppUI.ask(information, title: header, ok: ok, option: option, for: window, closed: {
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
    }) { answer in
        guard !answer.dismissed, !resolved else { return }
        resolved = true
        let delivery = analyticsContext.beginPresentation()
        defer { delivery.end() }
        if answer.ok {
            successHandler(answer.checked ? .thrid : .basic)
        } else {
            cancelHandler()
        }
    }
}

private let sendPresentation = ChatPresentationDocument("chat.send.presentation")

private func sendPresentationSpec(_ kind: String, _ facts: [String: Value] = [:]) -> LoomRecord? {
    var input = facts
    input["kind"] = .string(kind)
    return sendPresentation.record("format", input, slot: "output")
}

public func chatPaidMessagePriceIsCurrent(_ chatInteraction: ChatInteraction, _ price: StarsAmount) -> Bool {
    if chatInteraction.presentation.sendPaidMessageStars == price {
        return true
    }
    let spec = sendPresentationSpec("priceChanged")
    LoomAppUI.info(spec?["text"]?.asString ?? "", title: spec?["title"]?.asString, for: chatInteraction.interactionContext.window)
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
        let spec = sendPresentationSpec("paidConfirm", ["peer": .string(peer.displayTitle), "price": .int(Int(price.value)), "count": .int(count), "alwaysAsk": .bool(alwaysAsk)])
        verifyChatSendPayment(for: context.window, header: spec?["title"]?.asString ?? "", information: spec?["text"]?.asString ?? "", ok: spec?["ok"]?.asString ?? "", option: spec?["option"]?.asString, analyticsContext: analyticsContext, successHandler: finish, cancelHandler: cancelled, dismissed: cancelled)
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

    guard let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer, let starsState = presentation.starsState else {
        invoke()
        return
    }
    let starsPrice = Int(payStars.value)

    let buyMore: () -> Void = {
        let presentation = getAnalyticsContext().beginPresentation()
        defer { presentation.end() }
        showPurchase(Int64(starsPrice), getAnalyticsContext())
    }

    if !presentation.alwaysPaidMessage {
        let spec = sendPresentationSpec("paidConfirm", ["peer": .string(peer.displayTitle), "price": .int(starsPrice)])
        let confirmationPresentation = getAnalyticsContext().beginPresentation()
        LoomAppUI.ask(spec?["text"]?.asString ?? "", title: spec?["title"]?.asString, ok: spec?["ok"]?.asString, option: spec?["option"]?.asString, for: context.window) { answer in
            defer { confirmationPresentation.end() }
            guard answer.ok else { return }
            let presentation = getAnalyticsContext().beginPresentation()
            defer { presentation.end() }
            if starsState.balance.value >= starsPrice {
                chatInteraction.update { $0.withUpdatedAlwaysPaidMessage(answer.checked) }
                if answer.checked {
                    FastSettings.toggleCofirmPaid(peer.id, price: starsPrice)
                }
                invoke()
            } else {
                buyMore()
            }
        }

    } else if starsState.balance.value >= starsPrice {
        invoke()
    } else {
        buyMore()
    }
}
