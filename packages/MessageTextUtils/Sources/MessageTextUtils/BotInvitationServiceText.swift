import Localization
import Foundation
import Postbox
import TelegramCore
import TelegramUtils

public func botInvitationServiceText(message: Message, inviterId: PeerId) -> (text: String, inviterRange: NSRange?) {
    let inviter = message.peers[inviterId]?.compactDisplayTitle
    let isRecipient = (message.peers[message.id.peerId] as? TelegramUser)?.botInfo != nil
    guard let inviter, !inviter.isEmpty else {
        let text = isRecipient ? strings().botInvitationServiceTextYouInvited : strings().botInvitationServiceTextUserInvited
        return (text, nil)
    }
    let text = isRecipient ? strings().botInvitationServiceTextInvitedYou(inviter) : strings().botInvitationServiceTextInvitedUser(inviter)
    return (text, NSRange(location: 0, length: inviter.utf16.count))
}
