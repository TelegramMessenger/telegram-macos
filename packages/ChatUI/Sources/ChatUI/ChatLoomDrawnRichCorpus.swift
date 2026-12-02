#if DEBUG || LOOM_BENCH
import Cocoa
import Postbox
import TelegramCore

enum ChatLoomDrawnRichCorpus {
    static let channel: Peer = ChatBubbleLoomBench.group(7_770_300, title: "Bubble Giveaways")
    static let contactPeer: Peer = ChatBubbleLoomBench.user(7_770_202, "Alice", "Bubble")
    static let giveawayChannels: [Peer] = ["Lab News", "Bubble Giveaways Weekly Digest", "Pixels", "A Very Long Channel Title For Wrapping"].enumerated().map {
        ChatBubbleLoomBench.group(7_770_310 + Int64($0.offset), title: $0.element)
    }
    static let wideGiveaways = ProcessInfo.processInfo.environment["SCREENLAB_GIVEAWAY_CORPUS"] == "wide"
    static let peers: [Peer] = (ProcessInfo.processInfo.environment["SCREENLAB_CONTACT_CAPTIONS"] != "1" ? [channel, contactPeer] : [channel])
        + (wideGiveaways ? giveawayChannels : [])
    static let chatPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_200))
    static let contactPeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_770_202))

    static let families: [ChatBubbleCorpus.Family: ChatLoomBubbleFamilies] = ([
        .markup: [.markup], .webpage: [.webpage], .contact: [.contact, .captions], .poll: [.poll],
        .todo: [.todo], .invoice: [.invoice, .markup], .giveaway: [.giveaway], .richdoc: [.richDocument]
    ] as [ChatBubbleCorpus.Family: ChatLoomBubbleFamilies]).mapValues { $0.union([.links, .entities]) }

    static func markupRows(_ i: Int32) -> [ReplyMarkupRow]? {
        switch ChatBubbleCorpus.position(i) {
        case 1:
            return [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Open \(i)", titleWhenForwarded: nil, action: .url("https://telegram.org"), style: nil)])]
        case 4:
            return [
                ReplyMarkupRow(buttons: [
                    ReplyMarkupButton(title: "Yes", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([1]))), style: nil),
                    ReplyMarkupButton(title: "No", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([2]))), style: nil)
                ]),
                ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Share \(i)", titleWhenForwarded: nil, action: .switchInline(samePeer: false, query: "lab", peerTypes: []), style: nil)])
            ]
        case 7:
            return [
                ReplyMarkupRow(buttons: [
                    ReplyMarkupButton(title: "Approve", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([3]))), style: .init(color: .success, iconFileId: nil)),
                    ReplyMarkupButton(title: "Reject", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([4]))), style: .init(color: .danger, iconFileId: nil)),
                    ReplyMarkupButton(title: "Copy", titleWhenForwarded: nil, action: .copyText(payload: "lab \(i)"), style: nil)
                ])
            ]
        case 10:
            return [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Open app", titleWhenForwarded: nil, action: .openWebApp, style: .init(color: .primary, iconFileId: nil))])]
        default:
            return nil
        }
    }

    static func text(_ i: Int32, family: ChatBubbleCorpus.Family) -> String? {
        switch family {
        case .markup: return "Bot message \(i) with buttons"
        case .webpage where webpageVideo: return i % 4 == 1 ? "Stream recording, part two. Spoiler here and 🔥" : "Stream \(i) recording https://www.youtube.com/watch?v=loom\(i)"
        case .webpage: return "Preview \(i) https://telegram.org/blog"
        case .poll, .todo, .invoice, .giveaway: return media(i, family: family, chat: chatPeerId).isEmpty ? nil : ""
        case .contact where ProcessInfo.processInfo.environment["SCREENLAB_CONTACT_CAPTIONS"] != "1":
            return media(i, family: family, chat: chatPeerId).isEmpty ? nil : ""
        case .richdoc: return ChatLoomDrawnRichText.corpusText(i).text
        default: return nil
        }
    }

    static let webpageRest = ProcessInfo.processInfo.environment["SCREENLAB_WEBPAGE_CORPUS"] == "rest"
    static let webpageVideo = ProcessInfo.processInfo.environment["SCREENLAB_WEBPAGE_CORPUS"] == "video"

    static func attributes(_ i: Int32, family: ChatBubbleCorpus.Family) -> [MessageAttribute] {
        if family == .richdoc { return ChatLoomDrawnRichText.corpusText(i).attributes }
        if family == .webpage, webpageVideo {
            var result: [MessageAttribute] = [ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [MessageReaction(value: .stars, count: 12, chosenOrder: nil), MessageReaction(value: .builtin("👍"), count: 40, chosenOrder: nil), MessageReaction(value: .builtin("🔥"), count: 7, chosenOrder: 0)], recentPeers: [], topPeers: [])]
            if i % 4 == 1 {
                result.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 28 ..< 35, type: .Spoiler), MessageTextEntity(range: 45 ..< 47, type: .CustomEmoji(stickerPack: nil, fileId: 5_000_000_001))]))
            }
            if i % 8 == 7 {
                result.append(WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true))
            }
            return result
        }
        if family == .webpage, webpageRest, ChatBubbleCorpus.position(i) % 4 == 0 {
            return [WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true)]
        }
        guard family == .markup || family == .invoice, ChatBubbleCorpus.isOutgoing(i) == false || family == .invoice,
              let rows = markupRows(i) else { return [] }
        return [ReplyMarkupMessageAttribute(rows: rows, flags: [.inline], placeholder: nil)]
    }

    static func media(_ i: Int32, family: ChatBubbleCorpus.Family, chat: PeerId) -> [Media] {
        let all: [Media]
        switch family {
        case .webpage: all = ChatLoomDrawnWebpage.corpusMedia(i, chat: chat)
        case .contact: all = contacts(i)
        case .poll: all = ChatLoomDrawnPoll.corpusMedia(i, chat: chat)
        case .todo: all = ChatLoomDrawnTodo.corpusMedia(i, chat: chat)
        case .invoice: all = ChatLoomDrawnInvoice.corpusMedia(i, chat: chat)
        case .giveaway: all = ChatLoomDrawnGiveaway.corpusMedia(i, chat: chat)
        default: return []
        }
        guard !all.isEmpty else { return [] }
        let position = Int(ChatBubbleCorpus.position(i))
        guard position % 2 == 0 else { return [] }
        return [all[(position / 2) % all.count]]
    }

    static func contacts(_ i: Int32) -> [Media] {
        [
            TelegramMediaContact(firstName: "Contact", lastName: "\(i)", phoneNumber: "+15550100\(i % 10)", peerId: nil, vCardData: nil),
            TelegramMediaContact(firstName: "Alice", lastName: "Bubble", phoneNumber: "+15550111", peerId: contactPeerId, vCardData: nil),
            TelegramMediaContact(firstName: "Card", lastName: "Only", phoneNumber: "+15550122", peerId: nil, vCardData: "BEGIN:VCARD\nVERSION:3.0\nFN:Card Only\nTEL:+15550122\nEND:VCARD")
        ]
    }
}
#endif
