import Foundation
import Postbox
import TelegramCore

enum ChatRichTextEditorLink {
    case mention(PeerId)
    case date(Int32)
    case url(String)
}

func chatRichTextEditorLink(_ link: String) -> ChatRichTextEditorLink {
    let mentionPrefix = "tg://user?id="
    if link.hasPrefix(mentionPrefix), let userId = Int64(link.dropFirst(mentionPrefix.count)), userId > 0, userId < (1 << 52) {
        return .mention(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(userId)))
    }
    let datePrefix = "tg://timestamp?t="
    if link.hasPrefix(datePrefix), let date = Int32(link.dropFirst(datePrefix.count)) {
        return .date(date)
    }
    return .url(link)
}
