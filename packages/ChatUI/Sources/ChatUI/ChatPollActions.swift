import ChatPollRules
import InputDataUI
import Foundation
import TelegramCore
import Postbox

enum ChatPollActions {
    static func isPending(_ message: Message) -> Bool {
        !message.flags.isDisjoint(with: [.Failed, .Sending, .Unsent])
    }

    static func canAddOption(poll: TelegramMediaPoll, isClosed: Bool, appConfiguration: AppConfiguration) -> Bool {
        !isClosed && ChatPollRules(poll).takesOptions(limit: Int(appConfiguration.getGeneralValue("poll_answers_max", orElse: 10)))
    }

    static func perform(_ tap: ChatPollRules.Tap, message: Message, interaction chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        switch tap {
        case .none: break
        case let .pick(identifiers): chatInteraction.vote(message.id, identifiers, false)
        case let .send(identifiers): chatInteraction.vote(message.id, identifiers, true)
        case .wait: LoomAppUI.toast(L.chatPoll.resultsAfterEnd, for: context.window)
        case let .results(option): ChatNavigationHooks.shared.showPollResult(context, message, option)
        }
    }
}
