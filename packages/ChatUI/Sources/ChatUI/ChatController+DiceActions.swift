import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import FeatureNavigation
import InputDataUI
import TelegramContext
import InputView

extension ChatController {
    func installDiceActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        let peerId: PeerId = self.chatInteraction.peerId
        chatInteraction.sendGift = { morphSource in
            if let gifting = AppActions.perform(.featureMakeGiftingModal, context, (peerId, false)) ?? nil {
                showModal(with: gifting, for: context.window, morphSource: morphSource)
            }
        }

        chatInteraction.diceRoll = { [weak self] in
            if let chatInteraction = self?.chatInteraction {
                LoomScreens.open("chat.dice.stake", context: context, native: ["chatInteraction": chatInteraction], presentation: .modal)
            }
        }

        chatInteraction.sendDiceWithStake = { [weak self] stake in
            _ = (context.tonContext.state |> deliverOnMainQueue |> take(1)).startStandalone(next: { tonState in
                if let balance = tonState?.balance.value, balance >= stake {
                    guard let interaction = self?.chatInteraction else { return }
                    confirmChatPaidMessages(interaction, count: 1, analyticsContext: interaction.captureAnalyticsContext(), invoke: {
                        interaction.sendMedias([TelegramMediaDice(emoji: "🎲", tonAmount: stake)], ChatTextInputState(), false, nil, false, nil, false, nil, false)
                    })
                } else {
                    let needed = stake - (tonState?.balance.value ?? 0)
                    LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(needed))], presentation: .modal)
                }
            })
        }
    }
}
