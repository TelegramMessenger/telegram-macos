import AppKit
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import InputDataUI
import InputView
import LocalAnimations
import Postbox
import SwiftSignalKit
import TelegramCore
import TGUIKit

private final class AssistantLabContents: ChatCustomContentsProtocol {
    let kind: ChatCustomContentsKind = .aiAssistant(title: "Gift Satellite", status: "AI assistant")
    let messageLimit: Int? = nil
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void = { _ in }
    let messages: [Message]

    init(messages: [Message]) {
        self.messages = messages
    }

    var historyView: Signal<(MessageHistoryView, ViewUpdateType), NoError> {
        let entries = messages.map {
            MessageHistoryEntry(message: $0, isRead: true, location: nil, monthLocation: nil, attributes: MutableMessageHistoryEntryAttributes(authorIsContact: false))
        }
        return .single((MessageHistoryView(tag: nil, namespaces: .just(Set([Namespaces.Message.Local])), entries: entries, holeEarlier: false, holeLater: false, isLoading: false), .Initial))
    }

    func enqueueMessages(messages: [EnqueueMessage]) -> Signal<[MessageId?], NoError> { .single([]) }
    func deleteMessages(ids: [EngineMessage.Id]) {}
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool) {}
    func messagesAtIds(_ ids: [MessageId], album: Bool) -> Signal<[Message], NoError> {
        let set = Set(ids)
        return .single(messages.filter { set.contains($0.id) })
    }
    func loadMore() {}
}

enum ChatListModeScene {
    private typealias Controller = ChatController<LabAccountContext>

    private static let size = NSSize(width: 640, height: 1000)
    private static let baseTimestamp: Int32 = {
        let day = DateComponents(year: 2025, month: 11, day: 27, hour: 12)
        return Int32(Calendar(identifier: .gregorian).date(from: day)!.timeIntervalSince1970)
    }()

    static let other = ChatHistoryLoomBench.user(7_780_002, "Other", "Participant")
    static let storyAuthor = ChatHistoryLoomBench.user(7_780_003, "Story", "Author")
    static let videoAuthor = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_780_004)), accessHash: nil,
                                          firstName: "Video", lastName: "Avatar", username: nil, phone: nil,
                                          photo: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: LocalFileMediaResource(fileId: 7_780_004),
                                                                                   progressiveSizes: [], immediateThumbnailData: nil, hasVideo: true)],
                                          botInfo: nil, restrictionInfo: nil, flags: [.isPremium], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                          backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    static let source = channel(7_780_005, title: "Telegram for macOS (BETA)", info: .broadcast(.init(flags: [])))
    static let group = ChatBubbleLoomBench.group(7_780_006, title: "List Mode Group")
    static let assistant = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9_990_777_001)), accessHash: nil,
                                        firstName: "AI", lastName: "Assistant", username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil),
                                        restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    static let giftStories = channel(7_780_007, title: "REDO Craft Alerts by Gift Satellite", info: .broadcast(.init(flags: [])))
    static let giftPlain = channel(7_780_008, title: "Gift Previews", info: .broadcast(.init(flags: [])))
    static let uniqueGift = StarGift.UniqueGift(
        id: 7_780_099, giftId: 1, title: "Desk Calendar", number: 42, slug: "DeskCalendar-42", owner: .name("List Lab"),
        attributes: [.model(name: "Calendar", file: LocalAnimatedSticker.gift.file, rarity: .permille(5), crafted: false)],
        availability: .init(issued: 100, total: 1000), giftAddress: nil, resellAmounts: nil,
        resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil,
        valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil,
        hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil
    )

    private static func channel(_ id: Int64, title: String, info: TelegramChannelInfo) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)), accessHash: nil,
                        title: title, username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member,
                        info: info, flags: [], restrictionInfo: nil, adminRights: nil,
                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private struct Line {
        let author: PeerId
        let text: String
        let offset: Int32
        var forwarded = false
        var file = false
        var gift = false
        var service = false
    }

    private struct Chat {
        let name: String
        let peerId: PeerId
        let lines: [Line]
        var contents: AssistantLabContents? = nil
        var draft: (randomId: Int64, author: PeerId, text: String)? = nil

        var draftId: MessageId? {
            guard let draft else { return nil }
            let folded = UInt64(bitPattern: draft.randomId)
            return MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: Int32.max - 50000 - Int32(truncatingIfNeeded: (folded ^ (folded >> 32)) % 65536))
        }

        func id(_ index: Int) -> MessageId {
            MessageId(peerId: peerId, namespace: contents == nil ? Namespaces.Message.Cloud : Namespaces.Message.Local, id: Int32(index + 1))
        }
    }

    private static func assistantChat(me: Peer) -> Chat {
        let lines = [
            Line(author: me.id, text: "Summarize what the channel posted this week", offset: 0),
            Line(author: assistant.id, text: "The channel posted four gift previews and one plain update.", offset: 20),
            Line(author: me.id, text: "Show it as a list", offset: 40),
            Line(author: assistant.id, text: "", offset: 60),
            Line(author: me.id, text: "What comes next?", offset: 80),
            Line(author: assistant.id, text: "Checking the next drop", offset: 100)
        ]
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[assistant.id] = assistant
        peers[me.id] = me
        let page = InstantPage(blocks: [.header(.bold(.plain("This week"))), .list(items: [.text(.plain("Desk Calendar #42 to #45"), nil, nil), .text(.plain("A plain channel update"), nil, nil)], ordered: false),
                                        .paragraph(.plain("All of them are collectible gifts."))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        let messages = lines.enumerated().map { index, line -> Message in
            let outgoing = line.author == me.id
            var attributes: [MessageAttribute] = []
            if index == 3 {
                attributes.append(RichTextMessageAttribute(instantPage: page, fullInstantPage: nil))
            }
            if index == 5 {
                attributes.append(TypingDraftMessageAttribute(randomId: 5, canStop: false, keepOnStop: true, isStopped: false))
            }
            return Message(stableId: UInt32(5_000_000 + index), stableVersion: 0, id: MessageId(peerId: assistant.id, namespace: Namespaces.Message.Local, id: Int32(index + 1)),
                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: baseTimestamp + line.offset, flags: outgoing ? [] : [.Incoming],
                           tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: outgoing ? me : assistant, text: line.text, attributes: attributes,
                           media: [], peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        }
        return Chat(name: "assistant", peerId: assistant.id, lines: lines, contents: AssistantLabContents(messages: messages))
    }

    private static func groupChat(me: PeerId) -> Chat {
        let o = other.id, s = storyAuthor.id, v = videoAuthor.id
        return Chat(name: "group", peerId: group.id, lines: [
            Line(author: o, text: "Привет, тут проблема", offset: 0),
            Line(author: o, text: "", offset: 20, forwarded: true, file: true),
            Line(author: o, text: "я нажимаю, и оно падает", offset: 40),
            Line(author: me, text: "а не", offset: 60),
            Line(author: o, text: "f yt", offset: 80),
            Line(author: me, text: "странно", offset: 100),
            Line(author: s, text: "у меня тоже падает", offset: 120),
            Line(author: s, text: "и после перезапуска", offset: 130),
            Line(author: v, text: "а у меня нет", offset: 140),
            Line(author: v, text: "проверил на двух маках", offset: 150),
            Line(author: s, text: "", offset: 155, file: true),
            Line(author: me, text: "поправлю", offset: 160),
            Line(author: o, text: "да ща", offset: 170),
            Line(author: o, text: "а раньше не падало?", offset: 180),
            Line(author: o, text: "раньше нет)", offset: 190),
            Line(author: o, text: "Forwarded channel post", offset: 200, forwarded: true),
            Line(author: me, text: "ок", offset: 210)
        ])
    }

    private static func privateChat(me: PeerId) -> Chat {
        let o = storyAuthor.id
        return Chat(name: "private", peerId: storyAuthor.id, lines: [
            Line(author: o, text: "hi", offset: 0),
            Line(author: o, text: "second from the other side", offset: 10),
            Line(author: me, text: "mine", offset: 20),
            Line(author: o, text: "after mine", offset: 30),
            Line(author: me, text: "mine again", offset: 40),
            Line(author: me, text: "mine continues", offset: 50),
            Line(author: o, text: "last from the other side", offset: 60)
        ], draft: (randomId: 7_780_300, author: storyAuthor.id, text: "A live draft from the other side that keeps growing while it streams, long enough to wrap onto a second and a third line of the history."))
    }

    private static func giftChannel(_ peer: TelegramChannel, name: String) -> Chat {
        let c = peer.id
        return Chat(name: name, peerId: c, lines: [
            Line(author: c, text: "https://t.me/nft/DeskCalendar-42", offset: 0, gift: true),
            Line(author: c, text: "https://t.me/nft/DeskCalendar-43", offset: 30, gift: true),
            Line(author: c, text: "", offset: 60, service: true),
            Line(author: c, text: "Crafted: https://t.me/nft/DeskCalendar-44", offset: 90, gift: true),
            Line(author: c, text: "Plain channel post between gift previews", offset: 120),
            Line(author: c, text: "https://t.me/nft/DeskCalendar-45", offset: 150, gift: true)
        ])
    }

    private static func giftWebpage(_ index: Int, text: String) -> TelegramMediaWebpage {
        let url = text.components(separatedBy: " ").last ?? text
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 7_780_200 + Int64(index)), content: .Loaded(TelegramMediaWebpageLoadedContent(
            url: url, displayUrl: url.replacingOccurrences(of: "https://", with: ""), hash: Int32(index), type: "telegram_nft", websiteName: "Telegram",
            title: "Desk Calendar #\(42 + index)", text: "A collectible gift.", embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
            isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil,
            attributes: [.starGift(TelegramMediaWebpageStarGiftAttribute(gift: .unique(uniqueGift)))], instantPage: nil)))
    }

    private static func store(_ chat: Chat, me: PeerId, postbox: Postbox) -> Bool {
        let messages = chat.lines.enumerated().map { index, line -> StoreMessage in
            let incoming = line.author != me
            let forward = line.forwarded ? StoreMessageForwardInfo(authorId: source.id, sourceId: source.id,
                                                                   sourceMessageId: MessageId(peerId: source.id, namespace: Namespaces.Message.Cloud, id: Int32(100 + index)),
                                                                   date: baseTimestamp - 3600, authorSignature: nil, psaType: nil, flags: []) : nil
            let broadcast = chat.peerId.namespace == Namespaces.Peer.CloudChannel && chat.peerId != group.id
            if line.service {
                return StoreMessage(id: chat.id(index), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                    timestamp: baseTimestamp + line.offset, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                                    forwardInfo: nil, authorId: line.author, text: "", attributes: [], media: [TelegramMediaAction(action: .pinnedMessageUpdated)])
            }
            if line.gift {
                let entities = [MessageTextEntity(range: (line.text.count - (line.text.components(separatedBy: " ").last ?? "").count) ..< line.text.count, type: .Url)]
                return StoreMessage(id: chat.id(index), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                    timestamp: baseTimestamp + line.offset, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                                    forwardInfo: nil, authorId: line.author, text: line.text,
                                    attributes: [TextEntitiesMessageAttribute(entities: entities), ViewCountMessageAttribute(count: 1200 + index)],
                                    media: [giftWebpage(index, text: line.text)])
            }
            let media: [Media] = line.file ? [TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 7_780_100 + Int64(index)), partialReference: nil,
                                                                resource: LocalFileMediaResource(fileId: 7_780_100 + Int64(index)), previewRepresentations: [], videoThumbnails: [],
                                                                immediateThumbnailData: nil, mimeType: "application/x-apple-diskimage", size: 98_000_000,
                                                                attributes: [.FileName(fileName: "Telegram.dmg")], alternativeRepresentations: [])] : []
            return StoreMessage(id: chat.id(index), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                                timestamp: baseTimestamp + line.offset, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
                                forwardInfo: forward, authorId: line.author, text: line.text, attributes: broadcast ? [ViewCountMessageAttribute(count: 900 + index)] : [], media: media)
        }
        let count = Int32(chat.lines.count)
        var result: Bool?
        let disposable = (postbox.transaction { transaction -> Bool in
            if chat.peerId.namespace == Namespaces.Peer.CloudChannel {
                transaction.setPeerChatState(chat.peerId, state: ChannelState(pts: 1, invalidatedPts: nil, synchronizedUntilMessageId: count))
            }
            transaction.setMessageHistoryAnchor(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, anchor: .id(count))
            _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
            transaction.removeHole(peerId: chat.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max)
            transaction.setMessageHistoryAnchor(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, anchor: .id(count))
            transaction.resetIncomingReadStates([chat.peerId: [
                Namespaces.Message.Cloud: .idBased(maxIncomingReadId: count, maxOutgoingReadId: count, maxKnownId: count, count: 0, markedUnread: false)
            ]])
            transaction.setStoryItemsInexactMaxId(peerId: storyAuthor.id, id: 10, hasLiveItems: false)
            transaction.setStoryItemsInexactMaxId(peerId: giftStories.id, id: 10, hasLiveItems: false)
            transaction.updatePeerChatListInclusion(chat.peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            if let draft = chat.draft {
                transaction.combineTypingDrafts(locations: [PeerAndThreadId(peerId: chat.peerId, threadId: nil)], update: { _, _ in
                    (id: draft.randomId, namespace: Namespaces.Message.Cloud, threadId: nil, authorId: draft.author, timestamp: baseTimestamp + 3600, text: draft.text,
                     attributes: [TypingDraftMessageAttribute(randomId: draft.randomId, canStop: true, keepOnStop: false, isStopped: false)], isStopped: false)
                })
            }
            return transaction.getMessage(chat.id(chat.lines.count - 1)) != nil
        } |> deliverOnMainQueue).start(next: { result = $0 })
        defer { disposable.dispose() }
        return Measure.spin(until: { result != nil }, timeout: 10) && result == true
    }

    private static func waitForHistory(_ controller: Controller, window: NSWindow) -> Bool {
        Measure.spin(until: {
            window.displayIfNeeded()
            guard controller.benchmarkHistoryStatus?.isComplete == true else { return false }
            Measure.finishPass()
            return controller.benchmarkHistoryStatus?.isComplete == true
        }, timeout: 30)
    }

    private static func describe(_ type: ChatItemType?) -> String {
        switch type {
        case .Full?: return "Full"
        case .Short?: return "Short"
        case nil: return "missing"
        }
    }

    private static func check(_ chat: Chat, me: PeerId, controller: Controller, bubbled: Bool) -> Int {
        var failures = 0
        var previousAuthor: PeerId?
        for (index, line) in chat.lines.enumerated() {
            let id = chat.id(index)
            let row = controller.benchmarkDrawnTextRow(id)
            let entry = controller.benchmarkEntry(id)
            let type = describe(entry?.itemType)
            var problems: [String] = []
            if row.hasPrefix("ChatCompactUnsupportedItem") || row == "missing" { problems.append("unsupported") }
            if !bubbled, chat.contents == nil, !line.service, previousAuthor != line.author, type != "Full" { problems.append("new author without a header") }
            failures += problems.isEmpty ? 0 : 1
            print("chatlistmode \(chat.name) id=\(id.id) author=\(line.author.id._internalGetInt64Value()) type=\(type) row=\(row.split(separator: " ").first ?? "") \(problems.isEmpty ? "ok" : "FAIL " + problems.joined(separator: ","))")
            previousAuthor = line.author
        }
        if let draftId = chat.draftId {
            let row = controller.benchmarkDrawnTextRow(draftId)
            let height = controller.benchmarkRowHeight(draftId).map { String(format: "%.0f", $0) } ?? "missing"
            let ok = row.hasPrefix("ChatCompactTextItem")
            failures += ok ? 0 : 1
            print("chatlistmode \(chat.name) draft id=\(draftId.id) height=\(height) row=\(row.split(separator: " ").first ?? "") \(ok ? "ok" : "FAIL draft")")
        }
        return failures
    }

    static func run(shots: String?) -> Bool {
        Bootstrap.install()
        _ = LabLoom.environment
        LabAccount.seed([other, storyAuthor, videoAuthor, source, group, giftStories, giftPlain, assistant])
        LabAccount.open()
        LabChatHooks.install()
        let bubbled = ProcessInfo.processInfo.environment["SCREENLAB_LIST_MODE"] == "0"
        ChatBubbleCorpus.applyTheme(dark: ProcessInfo.processInfo.environment["SCREENLAB_DARK"] != nil, wallpaper: "gradient", bubbled: bubbled)
        ChatInputUIHooks.install(.placeholder)
        if !ChatHistoryModelHooks.isInstalled { ChatHistoryModelHooks.install(.placeholder) }
        guard let context = LabAccount.context else { return false }
        let me = context.peerId
        let only = ProcessInfo.processInfo.environment["SCREENLAB_LIST_CHATS"].map { Set($0.split(separator: ",").map(String.init)) }
        let chats = [groupChat(me: me), privateChat(me: me), giftChannel(giftStories, name: "gift-stories"), giftChannel(giftPlain, name: "gift-plain"), assistantChat(me: LabAccount.me)]
            .filter { only?.contains($0.name) ?? true }
        guard chats.allSatisfy({ $0.contents != nil || store($0, me: me, postbox: context.account.postbox) }) else {
            print("chatlistmode seeding failed")
            return false
        }
        if let shots { try? FileManager.default.createDirectory(atPath: shots, withIntermediateDirectories: true) }

        let window = PerfSide.window(size, index: 0)
        defer { window.close() }
        guard let root = window.contentView else { return false }
        InputDataUIHooks.install(.init(checkSendingAbility: { _ in false }, mainWindow: { [weak window] in window! },
                                       detectExternalURL: { _ in nil }, loomEnvironment: { _ in LabLoom.environment }))
        let rootController = ViewController()
        let navigation = MajorNavigationController(ViewController.self, rootController, window)
        navigation.loadViewIfNeeded(root.bounds)
        navigation.view.frame = root.bounds
        root.addSubview(navigation.view)
        navigation.viewWillAppear(false)
        navigation.viewDidAppear(false)
        Measure.pump(0.5)

        var failures = 0
        let opened = ChatOpenLoomBench.withDrawnChat { () -> Bool in
            for chat in chats {
                let controller = chat.contents.map { ChatController(context: context, chatLocation: .peer(me), mode: .customChatContents(contents: $0)) }
                    ?? ChatController(context: context, chatLocation: .peer(chat.peerId))
                navigation.push(controller, false)
                guard Measure.spin(until: {
                    window.displayIfNeeded()
                    return navigation.controller === controller && controller.benchmarkFirstHistoryFrameReady
                }, timeout: 30), waitForHistory(controller, window: window) else {
                    print("chatlistmode \(chat.name) did not open firstFrame=\(controller.benchmarkFirstHistoryFrameReady) status=\(String(describing: controller.benchmarkHistoryStatus))")
                    return false
                }
                Measure.pump(0.5)
                window.displayIfNeeded()
                if let shots { ChatHistoryScene.render(controller.view, to: "\(shots)/\(chat.name)-\(bubbled ? "bubble" : "list").png") }
                failures += check(chat, me: me, controller: controller, bubbled: bubbled)
                navigation.back(animated: false)
                Measure.pump(0.25)
            }
            return true
        }
        print("chatlistmode mode=\(bubbled ? "bubble" : "list") failures=\(failures)")
        return opened && failures == 0
    }
}
