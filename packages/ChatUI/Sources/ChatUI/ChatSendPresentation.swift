import TelegramContext
import ChatCore
import AppAnalytics
import Dispatch
import InAppSettings
import InputDataUI
import LoomApp
import Foundation; import PlatformServices
import TelegramUtils

enum ChatSendPresentation {
    private static let document = ChatPresentationDocument("chat.send.presentation", bundle: .module)

    static func output(_ kind: String, fields: [String: Value] = [:]) -> Value? {
        var input = fields
        input["kind"] = .string(kind)
        return document.format(.record(input))
    }

    static func present(_ spec: Value?, in context: any AccountContextProtocol, closed: (() -> Void)? = nil, reply: @escaping (LoomAskAnswer) -> Void = { _ in }) {
        guard let spec, case .record = spec else {
            closed?()
            return
        }
        LoomAppUI.ask(spec: spec, for: context.window, closed: closed, reply: reply)
    }

    static func confirmSingleMessagePayment(
        _ interaction: ChatInteraction,
        analyticsContext: AnalyticsContext,
        saveAfterSending: Bool = false,
        opened: () -> Void,
        accept: @escaping (ChatInteraction, () -> Void) -> Void = { _, send in send() },
        cancel: @escaping () -> Void,
        dismissed: (() -> Void)? = nil,
        purchase: @escaping (Int64) -> Void,
        send: @escaping () -> Void
    ) {
        let state = interaction.presentation
        guard let price = state.sendPaidMessageStars, let peer = state.peer else {
            send()
            return
        }

        let context = interaction.interactionContext
        let canAfford = { (interaction: ChatInteraction) in interaction.presentation.starsState.map { $0.balance.value >= price.value } ?? true }
        let skipConfirmation = state.alwaysPaidMessage
        func plan(_ answer: Bool?, priceIsCurrent: Bool, _ interaction: ChatInteraction) -> LoomRecord? {
            let fields: [String: Value] = [
                "answer": answer.map(Value.bool) ?? .null, "peer": .string(peer.displayTitle), "price": .int(Int(price.value)),
                "skipConfirmation": .bool(skipConfirmation), "priceIsCurrent": .bool(priceIsCurrent), "canAfford": .bool(canAfford(interaction)),
            ]
            guard case let .record(plan)? = output("payment", fields: fields) else { return nil }
            return plan
        }

        func apply(_ plan: LoomRecord?, interaction: ChatInteraction, answer: Bool?) {
            switch plan?["action"]?.asString {
            case "priceChanged":
                present(plan?["spec"], in: context)
            case "purchase":
                purchase(price.value)
            case "send":
                guard canAfford(interaction), answer != nil || skipConfirmation, interaction.presentation.sendPaidMessageStars == price else {
                    dismissed?()
                    return
                }
                let remember = answer.flatMap { plan?["remember"] == .bool($0) ? $0 : nil }
                if let remember { interaction.update { $0.withUpdatedAlwaysPaidMessage(remember) } }
                if remember == true, !saveAfterSending { AccountPreferences(context.account.id.int64).togglePaidConfirmation(peer.id, price: Int(price.value)) }
                send()
                if remember == true, saveAfterSending { AccountPreferences(context.account.id.int64).togglePaidConfirmation(peer.id, price: Int(price.value)) }
            default:
                dismissed?()
            }
        }

        let request = plan(nil, priceIsCurrent: true, interaction)
        guard request?["action"] == .string("ask") else {
            apply(request, interaction: interaction, answer: nil)
            return
        }

        let presentation = analyticsContext.beginPresentation()
        opened()
        var resolved = false
        present(request?["spec"], in: context, closed: {
            if let dismissed {
                DispatchQueue.main.async {
                    if !resolved { dismissed() }
                    presentation.end()
                }
            } else {
                presentation.end()
            }
        }) { [weak interaction] answer in
            guard !answer.dismissed else { return }
            guard answer.ok else {
                resolved = true
                return cancel()
            }
            guard let interaction else { return }
            resolved = true
            accept(interaction) {
                apply(plan(answer.checked, priceIsCurrent: interaction.presentation.sendPaidMessageStars == price, interaction), interaction: interaction, answer: answer.checked)
            }
        }
    }
}
