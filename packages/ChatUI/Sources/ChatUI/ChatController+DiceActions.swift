import TelegramCore
import SwiftSignalKit
import InputDataUI
import TelegramContext
import InputView
import LoomUI

extension ChatController {
    func installDiceActions() {
        let context = self.context, chatInteraction = self.chatInteraction, peerId = chatInteraction.peerId
        chatInteraction.sendGift = { morphRegion in
            if let gifting = LoomScreens.modal("stars.gifting", context: context, state: ["recipient": .string(String(peerId.toInt64()))]) {
                LoomScreens.present(gifting, for: context.window, source: morphRegion.map { .region($0) } ?? .automatic)
            }
        }

        chatInteraction.diceRoll = { [weak self] in
            guard let chatInteraction = self?.chatInteraction else { return }
            LoomScreens.open("chat.dice.stake", context: context, native: ["chatInteraction": chatInteraction], presentation: .modal)
        }

        chatInteraction.sendDiceWithStake = { [weak self] stake in
            _ = withLoomSpinner(context.tonContext.knownBalance, progress: LoomSpinnerBinding.current, window: context.window).start(next: { balance in
                if balance.value >= stake {
                    self?.chatInteraction.sendPaidMedias([TelegramMediaDice(emoji: "🎲", tonAmount: stake)])
                } else {
                    LoomScreens.open("ton.add_funds", context: context, state: ["tonAmount": .int(Int(stake - balance.value))], presentation: .modal)
                }
            })
        }
    }
}
