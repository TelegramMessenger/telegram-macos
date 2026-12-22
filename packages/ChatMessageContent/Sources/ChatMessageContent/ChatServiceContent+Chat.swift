import ChatCore
import Cocoa
import LoomUI; import PlatformServices
import TelegramCore
import Postbox
import LoomCore
import ChatModeTypes
import Strings
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils

extension ChatServiceContent {
    mutating func chatText(_ action: TelegramMediaActionType) {
        let author = Value.string(authorName)
        let channel = Value.bool(peer.isChannel)
        let byAccount = Value.bool(authorId == context.peerId)
        let font = LoomFont.normal(theme.fontSize)
        switch action {
        case let .groupCreated(title):
            let plan = ChatServicePresentation.record("groupCreated", ["title": .string(title), "author": author, "channel": channel])
            guard let text = plan?["text"]?.asString else { return }
            if plan?["linkAuthor"]?.isTruthy == true {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
            } else {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        case let .photoUpdated(image):
            guard let text = ChatServicePresentation.text("photo", [
                "author": author, "channel": channel,
                "hasImage": .bool(image != nil), "hasVideo": .bool(image?.videoRepresentations.isEmpty == false)
            ]) else { return }
            composer.append(string: text, color: grayTextColor, font: font)
            if image != nil {
                let size = ChatServicePayloads.photoSize
                imageArguments = TransformImageArguments(corners: LoomImageOptions(radius: 10), imageSize: size, boundingSize: size)
            }
            linkAuthorName()
        case let .titleUpdated(title):
            if let text = ChatServicePresentation.text("title", ["title": .string(title), "author": author, "channel": channel]) {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
            }
        case let .customText(text, _, additionalAttributes):
            if ChatServicePresentation.resolve("customText", ["text": .string(text)])?.isTruthy == true {
                let monoforum = (peer as? TelegramChannel)?.linkedMonoforumId.flatMap { message.peers[$0] }
                suggestPostHeader = SuggestpostHeader(text: text, peer: monoforum ?? peer, isIncoming: isIncoming)
            } else {
                composer.append(string: text, color: grayTextColor, font: font)
                for (range, key, value) in additionalAttributes?.attributes ?? [] {
                    switch (key, value) {
                    case (.link, _): composer.add(link: value, for: range, color: nil)
                    case let (.font, font as NSFont): composer.setFont(font, range: range)
                    case let (.foregroundColor, color as NSColor): composer.setColor(PlatformColor(color), range: range)
                    default: break
                    }
                }
            }
        case .pinnedMessageUpdated:
            let reply = message.attributes.reversed().lazy.compactMap { [message] attribute -> (id: MessageId, message: Message)? in
                guard let attribute = attribute as? ReplyMessageAttribute,
                      let reply = message.associatedMessages[attribute.messageId] else { return nil }
                return (attribute.messageId, reply)
            }.first
            let replyText = reply.map { pullText(from: $0.message).string as String } ?? ""
            let restricted = reply?.message.restrictedText(context.contentSettings)
            let plan = ChatServicePresentation.record("pinned", [
                "author": author, "text": .string(replyText), "restricted": restricted.map(Value.string) ?? .null
            ])
            guard let text = plan?["text"]?.asString, let snippet = plan?["snippet"]?.asString else { return }
            composer.append(string: text, color: grayTextColor, font: font)
            let range = composer.string.nsstring.range(of: snippet)
            if range.location != NSNotFound {
                let pinnedId = reply?.id
                composer.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                    if let pinnedId {
                        chatInteraction?.focusMessageId(nil, .init(messageId: pinnedId, string: nil), .CenterEmpty)
                    }
                }), for: range, color: grayTextColor)
                composer.setFont(LoomFont.medium(theme.fontSize), range: range)
            }
            linkAuthorName()
        case .channelMigratedFromGroup, .groupMigratedToChannel:
            if let text = ChatServicePresentation.text("migrated") {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        case let .messageAutoremoveTimeoutUpdated(seconds, autoSourcePeerId):
            let plan = ChatServicePresentation.record("timer", [
                "author": author, "byAccount": byAccount, "hasAuthor": .bool(authorId != nil),
                "group": .bool(peer.isGroup || peer.isSupergroup), "channel": channel,
                "seconds": .int(Int(seconds)), "global": .bool(autoSourcePeerId == authorId)
            ])
            if let text = plan?["text"]?.asString {
                composer.append(string: text, color: grayTextColor, font: font)
                if plan?["linkAuthor"]?.isTruthy == true { linkAuthorName() }
            }
        case .historyScreenshot:
            if let text = ChatServicePresentation.text("screenshot", ["author": author]) {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
            }
        case let .geoProximityReached(fromId, toId, distance):
            let from = message.peers[fromId]?.displayTitle ?? ""
            let to = message.peers[toId]?.displayTitle ?? ""
            guard let text = ChatServicePresentation.text("proximity", [
                "from": .string(from), "to": .string(to),
                "fromAccount": .bool(fromId == context.peerId), "toAccount": .bool(toId == context.peerId),
                "distance": .string(stringForDistance(distance: Double(distance)))
            ]) else { return }
            appendLinkingAuthor(text, color: grayTextColor, font: font)
            if !to.isEmpty { linkPeer(toId, range: composer.string.nsstring.range(of: to)) }
            if !from.isEmpty { linkPeer(fromId, range: composer.string.nsstring.range(of: from)) }
        case let .setChatTheme(chatTheme):
            switch chatTheme {
            case let .gift(gift, _):
                if let unique = gift.unique, let caption = ChatServicePresentation.text("giftTheme", [
                    "author": author, "incoming": .bool(isIncoming),
                    "title": .string(unique.title), "number": .int(Int(unique.number))
                ]) {
                    setThemeData = .init(text: caption, gift: unique)
                }
            case let .emoticon(emoji):
                let values = LoomMarkdownTemplate()
                let plan = ChatServicePresentation.record("theme", [
                    "byAccount": byAccount, "emoji": .string(emoji),
                    "authorToken": .string(values.insert(authorName)), "emojiToken": .string(values.insert(emoji))
                ])
                guard let text = plan?["text"]?.asString else { return }
                composer.appendMarkdown(text, values: values, body: (font, grayTextColor), link: (.medium(theme.fontSize), linkColor)) {
                    LinkHooks.shared.callbackLink("", { _ in })
                }
                linkAuthorName()
                if plan?["linkEmoji"]?.isTruthy == true {
                    let range = composer.string.nsstring.range(of: emoji)
                    if range.location != NSNotFound {
                        composer.add(link: LinkHooks.shared.callbackLink("", { [weak chatInteraction] _ in
                            chatInteraction?.setupChatThemes()
                        }), for: range, color: linkColor)
                    }
                }
            }
        case let .suggestedProfilePhoto(image):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            guard let text = ChatServicePresentation.text("suggestedPhoto", [
                "author": author, "byAccount": byAccount, "peer": .string(peerName), "hasImage": .bool(image != nil)
            ]) else { return }
            if let image {
                suggestPhotoData = .init(from: authorId ?? message.id.peerId, to: message.id.peerId, text: text, isIncoming: !byAccount.isTruthy, image: image)
            } else {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
            }
        case let .setChatWallpaper(wallpaper, forBoth):
            let peerName = message.peers[message.id.peerId]?.compactDisplayTitle ?? ""
            if let text = ChatServicePresentation.text("wallpaper", [
                "author": author, "byAccount": byAccount, "same": .bool(false), "forBoth": .bool(forBoth), "peer": .string(peerName)
            ]) {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
            }
            wallpaperData = .init(wallpaper: wallpaper.uiWallpaper(nil), peerId: message.id.peerId, isIncoming: !byAccount.isTruthy, forBoth: forBoth, installed: entry.additionalData.cachedData?.wallpaper)
        case .setSameChatWallpaper:
            if let text = ChatServicePresentation.text("wallpaper", [
                "author": author, "byAccount": byAccount, "same": .bool(true), "forBoth": .bool(false)
            ]) {
                appendLinkingAuthor(text, color: grayTextColor, font: font)
            }
        case let .copyProtectionToggle(_, newValue):
            let plan = ChatServicePresentation.record("copyProtection", ["author": author, "byAccount": byAccount, "disabled": .bool(newValue)])
            guard let text = plan?["text"]?.asString, let name = plan?["name"]?.asString else { return }
            composer.append(string: text, color: grayTextColor, font: font)
            if let authorId { linkPeer(authorId, range: composer.string.nsstring.range(of: name)) }
        case let .copyProtectionRequest(hasExpired, _, _):
            let expirePeriod = context.appConfiguration.getGeneralValue("no_forwards_request_expire_period", orElse: 86400)
            if let text = ChatServicePresentation.text("copyRequest", [
                "expired": .bool(hasExpired), "period": .int(Int(expirePeriod)),
                "timestamp": .int(Int(message.timestamp)), "now": .int(Int(context.timestamp))
            ]) {
                composer.append(string: text, color: grayTextColor, font: font)
            }
        default:
            break
        }
    }
}
