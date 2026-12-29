import ChatPollRules
import FeatureNavigation
import InputDataUI
import LoomCore
import Foundation
import TelegramCore

enum ChatPollActions {
    static func isPending(scheduled: Bool, flags: EngineMessage.Flags) -> Bool {
        scheduled || !flags.isDisjoint(with: [.Failed, .Sending, .Unsent])
    }

    static func canAddOption(poll: TelegramMediaPoll, isClosed: Bool, appConfiguration: AppConfiguration) -> Bool {
        !isClosed && ChatPollRules(poll).takesOptions(limit: Int(appConfiguration.getGeneralValue("poll_answers_max", orElse: 10)))
    }

    static func perform(_ tap: ChatPollRules.Tap, messageId: EngineMessage.Id, interaction chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        switch tap {
        case .none: break
        case let .pick(identifiers): chatInteraction.vote(messageId, identifiers, false)
        case let .send(identifiers): chatInteraction.vote(messageId, identifiers, true)
        case .wait: LoomAppUI.toast(L.chatPoll.resultsAfterEnd, for: context.window)
        case let .results(option):
            LoomScreens.present("poll.results", context: context, state: ["peerId": .string(String(messageId.peerId.toInt64())), "messageId": .int(Int(messageId.id)), "focus": option.map { .string($0.base64EncodedString()) } ?? .null, "dateSettings": LoomDateSettings.value], window: context.window, onResult: { value in
                if let id = value.asString.flatMap(Int64.init) { context.openProfile(EnginePeer.Id(id)) }
            })
        }
    }
}
