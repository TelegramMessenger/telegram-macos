import ChatCore
import ChatUI
import EntertainmentUI
import FeatureScreensUI
import InputDataUI
import StatisticsUI

public extension AppHooks {
    internal static func connectHistory() {
        ChatHistoryUIHooks.pushReactionPeerInfo = { pushProfile($0, $1, reaction: $2, origin: $3) }
        ChatHistoryUIHooks.pushEditPeerInfo = { pushProfile($0, $1, editing: true) }
        ChatHistoryUIHooks.showFragmentAdsInfo = { context, message, interactions, source in
            let menu = message.flatMap { message in interactions.map { SponsoredAdMenu(context: context, message: message, interactions: $0) } }
            LoomScreens.present("monetization.fragment_ads_info", context: context, native: ["hasAdMenu": menu != nil, "adMenu": menu as Any], source: source)
        }
        ChatHistoryUIHooks.makeForwardMessagesObject = { ForwardMessagesObject($0, messages: $1, album: $2, getMessages: $3, analyticsContext: $4) }
        ChatHistoryUIHooks.makeReactionsWindow = { context, peerId, selectedItems, picker, react, reactLarge in
            let selected = selectedItems.map { EmojiesSectionRowItem.SelectedItem(source: $0.source, style: $0.type) }
            let window: ReactionsWindowController
            switch picker {
            case let .reactions(tags):
                window = ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: react, reactLarge: reactLarge, orderedTags: tags)
            case .messageEffects:
                window = ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: react, moveTop: true, mode: .messageEffects)
            }
            return { slot in
                if let source = ChatReactionSlot.source(for: slot) { window.show(source) }
            }
        }
        ChatHistoryUIHooks.messageNewReactions = { $0.newReactions(with: $1, isTags: $2) }
    }
}
