import ChatCore; import Foundation
import TelegramCore
import LoomApp
import Strings
import TelegramTheme
import TelegramUtils
import ChatModeTypes

extension ChatServiceContent {
    mutating func callText(_ action: TelegramMediaActionType) {
        switch action {
        case let .groupPhoneCall(callId, accessHash, scheduleDate, duration):
            let plan = ChatServicePresentation.record("groupCall", [
                "seconds": duration.map { .int(Int($0)) } ?? .null,
                "date": scheduleDate.map { .string(stringForMediumDate(timestamp: $0)) } ?? .null,
                "author": .string(authorName),
                "byAccount": .bool(authorId == context.peerId), "channel": .bool(peer.isChannel)
            ])
            appendGroupCall(plan?["runs"]) { [weak chatInteraction] in
                guard let chatInteraction else { return }
                let call = chatInteraction.presentation.groupCall?.activeCall ?? CachedChannelData.ActiveCall(
                    id: callId, accessHash: accessHash, title: nil, scheduleTimestamp: scheduleDate, subscribedToScheduled: false, isStream: false
                )
                chatInteraction.joinGroupCall(call, nil)
            }
            linkAuthorName()
        case let .inviteToGroupPhoneCall(callId, accessHash, peerIds):
            let plan = ChatServicePresentation.record("inviteToCall", [
                "author": .string(authorName),
                "byAccount": .bool(message.author?.id == context.peerId), "accountFirst": .bool(peerIds.first == context.peerId),
                "invitees": ChatServicePresentation.peers(peerIds, in: message)
            ])
            appendGroupCall(plan?["runs"]) { [weak chatInteraction] in
                chatInteraction?.joinGroupCall(CachedChannelData.ActiveCall(id: callId, accessHash: accessHash, title: nil, scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false), nil)
            }
            let range = composer.string.nsstring.range(of: "%mark%")
            if range.location != NSNotFound {
                composer.replaceCharacters(in: range, with: serviceMemberLinks(plan?["members"]?.asList ?? [], peerIds: peerIds))
            }
            linkAuthorName()
        default:
            break
        }
    }

    private func appendGroupCall(_ runs: Value?, join: @escaping () -> Void) {
        composer.append(runs: runs, body: (.normal(theme.fontSize), grayTextColor), link: (.medium(theme.fontSize), linkColor)) {
            inAppLink.callback("", { _ in join() })
        }
    }
}
