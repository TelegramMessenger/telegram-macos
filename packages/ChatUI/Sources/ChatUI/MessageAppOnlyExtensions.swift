import TelegramCore
import Postbox
import TelegramTheme
import TelegramUtils

extension Message {
    public func newReactions(with reaction: UpdateMessageReaction, isTags: Bool) -> [UpdateMessageReaction] {
        var updated:[UpdateMessageReaction] = []
        if let reactions = self.effectiveReactions(isTags: isTags) {
            updated = ChatReactionsLayout.ordered(reactions).compactMap { value in
                if value.isSelected {
                    switch value.value {
                    case let .builtin(emoji):
                        return .builtin(emoji)
                    case let .custom(fileId):
                        let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: fileId)
                        let file = self.associatedMedia[mediaId] as? TelegramMediaFile
                        return .custom(fileId: fileId, file: file)
                    case .stars:
                        return .stars
                    }
                }
                return nil
            }
            if let index = updated.firstIndex(where: { $0.reaction == reaction.reaction }) {
                updated.remove(at: index)
            } else {
                updated.append(reaction)
            }
        } else {
            updated.append(reaction)
        }
        return updated.filter { value in
            switch value {
            case .stars:
                return false
            default:
                return true
            }
        }
    }
}
