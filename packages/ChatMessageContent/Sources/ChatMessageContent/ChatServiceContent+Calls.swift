import Cocoa
import LoomAppKit
import TelegramCore
import Postbox
import LoomCore
import Strings
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func callText(_ action: TelegramMediaActionType) {
        let font = NSFont.normal(theme.fontSize)
        switch action {
        case let .phoneCall(callId: _, discardReason: reason, duration: duration, _):
            let kind: String
            switch reason {
            case .busy?: kind = "busy"
            case .disconnect?: kind = "disconnect"
            case .missed?: kind = "missed"
            case .hangup?, nil: kind = "duration"
            }
            let callAuthor = reason == nil ? authorId : message.author?.id
            if let text = ChatServicePresentation.text("phoneCall", [
                "reason": .string(kind), "seconds": duration.map { .int(Int($0)) } ?? .null,
                "outgoing": .bool(callAuthor == context.peerId)
            ]) {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        case let .groupPhoneCall(callId, accessHash, scheduleDate, duration):
            let values = LoomMarkdownTemplate()
            let plan = ChatServicePresentation.record("groupCall", [
                "seconds": duration.map { .int(Int($0)) } ?? .null,
                "date": scheduleDate.map { .string(stringForMediumDate(timestamp: $0)) } ?? .null,
                "author": .string(authorName), "authorToken": .string(values.insert(authorName)),
                "byAccount": .bool(authorId == context.peerId), "channel": .bool(peer.isChannel)
            ])
            guard let text = plan?["text"]?.asString else { return }
            if plan?["join"]?.isTruthy == true {
                appendGroupCallMarkdown(text, values: values) { [weak chatInteraction] in
                    guard let chatInteraction else { return }
                    let call = chatInteraction.presentation.groupCall?.activeCall ?? CachedChannelData.ActiveCall(
                        id: callId, accessHash: accessHash, title: nil, scheduleTimestamp: scheduleDate, subscribedToScheduled: false, isStream: false
                    )
                    chatInteraction.joinGroupCall(call, nil)
                }
            } else {
                composer.append(string: text, color: grayTextColor, font: font)
            }
            linkAuthorName()
        case let .inviteToGroupPhoneCall(callId, accessHash, peerIds):
            let values = LoomMarkdownTemplate()
            let plan = ChatServicePresentation.record("inviteToCall", [
                "authorToken": .string(values.insert(authorName)),
                "byAccount": .bool(message.author?.id == context.peerId), "accountFirst": .bool(peerIds.first == context.peerId),
                "invitees": servicePeerFacts(peerIds)
            ])
            guard let text = plan?["text"]?.asString else { return }
            appendGroupCallMarkdown(text, values: values) { [weak chatInteraction] in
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

    private func appendGroupCallMarkdown(_ text: String, values: LoomMarkdownTemplate, join: @escaping () -> Void) {
        composer.appendMarkdown(text, values: values, body: (.normal(theme.fontSize), grayTextColor), link: (.medium(theme.fontSize), linkColor)) {
            LinkHooks.shared.callbackLink("", { _ in join() })
        }
    }
}
