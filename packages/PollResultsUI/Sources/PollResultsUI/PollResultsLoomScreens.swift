import Foundation
import InputDataUI
import TelegramContext
import TelegramCore
import TelegramUtils
import LoomCore
import Postbox

public enum PollResultsLoomScreens {
    public static func register() {
        LoomScreenRegistry.registerScreen("poll.new", bundle: .module, requiresAccount: true, make: composer)
        LoomScreenRegistry.registerScreen("poll.results", bundle: .module, requiresAccount: true) { _, args in
            guard let context = args.context else { return nil }
            return LoomScreenConfiguration(state: ["dateSettings": LoomDateSettings.value], onResult: { value in
                guard let id = value.asString.flatMap(Int64.init) else { return }
                AppActions.perform(.pollResultsOpenPeerInfo, context, PeerId(id))
            })
        }
        LoomScreenRegistry.registerScreen("message.pollstats", bundle: .module, requiresAccount: true) { _, arguments in
            if let message = arguments.native("messageId", as: MessageId.self) {
                return LoomScreenConfiguration(state: ["peerId": .string(String(message.peerId.toInt64())), "id": .int(Int(message.id))])
            }
            return LoomScreenConfiguration()
        }
        LoomScreenRegistry.registerScreen("poll.newtodo", bundle: .module, requiresAccount: true) { _, arguments in
            guard let chatInteraction = arguments.native("chatInteraction", as: (any NewPollChatInteraction).self) else {
                return nil
            }
            let source = arguments.native("source", as: NewTodoSourceType.self) ?? .create
            return source.configuration(chatInteraction)
        }
    }
}
