import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func loomQuickReaction() -> Signal<MessageReaction.Reaction, NoError> {
        account.postbox.preferencesView(keys: [PreferencesKeys.reactionSettings])
        |> map { view in
            view.values[PreferencesKeys.reactionSettings]?.get(ReactionSettings.self)?.quickReaction ?? ReactionSettings.default.quickReaction
        }
    }
}
