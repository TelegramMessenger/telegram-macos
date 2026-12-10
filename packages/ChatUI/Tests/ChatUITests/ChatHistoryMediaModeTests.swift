import AppKit
import BuildConfig
import CaptureExclusion
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import DiceCache
import FetchManager
import HostedRows
import InAppSettings
import InlineStickerLayer
import InlineStickers
import InputDataUI
import LoomCore
import LoomUI
import MtProtoKit
import OpenSSLEncryption
import Postbox
import Reactions
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatHistoryMediaModeTests: XCTestCase {
    struct MentionLink {
        let username: String
    }

    static let initializeAccountEnvironment: Void = {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        let logger = Logger(rootPath: root, basePath: root + "/logs")
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        initializeAccountManagement()
    }()

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        LinkHooks.install(.init(callbackLink: { text, _ in text }, globalLinkExecutor: { TextViewInteractions() },
                                openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, text in text },
                                linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
        ChatHistoryUIHooks.install(.init(
            peerInfoLink: { _, _, _, _, _, _ in "" },
            followResolvedNameLink: { _, username, _, _, _, _, _ in MentionLink(username: username) },
            botCommandLink: { command, _ in command },
            codeLink: { code, _ in code },
            hashtagLink: { hashtag, _ in hashtag },
            externalLink: { _, _ in fatalError() },
            giftLink: { _, _, _ in fatalError() },
            inAppLink: { _, _, _, _, _, _, _, _, _ in PreviewInAppLink() },
            executeLink: { _ in },
            detectLinks: { _, _, _, _, _, _, _, _, _, _ in },
            copyContextText: { _ in "" },
            applyCodeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in },
            generateSyntaxThemeParams: { _, _, _ in [:] },
            makeShareMessageModal: { _, _ in nil },
            makeShareGroupedMessagesModal: { _, _, _ in nil },
            pushReactionPeerInfo: { _, _, _, _ in },
            pushEditPeerInfo: { _, _, _ in },
            openTopic: { _, _, _, _ in .complete() },
            makeChannelParticipantController: { _, _, _ in nil },
            participantModerationMenuItems: { _, _, _, _ in [] },
            makeFragmentAdsInfoController: { _, _, _ in nil },
            makeRichMessageTranslateModal: { _, _, _, _, _, _, _, _, _ in nil },
            makePollTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeMessageTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeSelectedTextTranslateModal: { _, _, _, _, _, _, _ in nil },
            makeTranscriptionTranslateModal: { _, _, _, _, _, _, _ in nil },
            communityFilterCategories: { _ in .single([:]) },
            chatListFilterPredicate: { _, _ in nil },
            chatListFilterIsAllChats: { _ in false },
            forumChatListItems: { _, _ in .single([]) },
            makeDownloadSearch: { _ in },
            folderEmoticonDrawable: { _ in fatalError() },
            makeForwardMessagesObject: { _, _, _, _ in fatalError() },
            antiSpamBotConfiguration: { _ in fatalError() },
            checkForUpdates: {},
            navigateToScheduledChat: { _, _, _ in },
            messageNewReactions: { _, _, _ in
                XCTFail("A preview reaction must not change the message")
                return []
            },
            makeReactionsWindow: { _, _, _, _, _, _ in fatalError() },
            currencyAmount: { _, amount, _ in amount },
            currentCountriesConfiguration: { _ in fatalError() },
            reactionSettings: { _ in .default },
            chatListFilterTitle: { _ in "" },
            emptyChatControllerType: { ViewController.self },
            wallet: nil,
            richText: nil
        ))
    }

    func testGroupPreviewUsesHistoryAuthorHeaderAndAvatarColumn() throws {
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))
        let peer = TelegramGroup(id: peerId, title: "Group", photo: [], participantCount: 3, role: .member,
                                 membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Sender")
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: author, text: "Hello, group", attributes: [EditedMessageAttribute(date: 1_800_000_010, isHidden: false)],
                              media: [], peers: SimpleDictionary([peerId: peer, author.id: author]), associatedMessages: .init(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let location = ChatLocation.peer(peerId)
        let history = ChatInteraction(chatLocation: location, context: context, mode: .history)
        let preview = ChatInteraction(chatLocation: location, context: context, mode: .preview)
        XCTAssertTrue(preview.disableSelectAbility)
        for renderType: ChatItemRenderType in [.bubble, .list] {
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, renderType,
                                                      .Full(rank: "Admin", rankType: .admin, header: .normal), nil, .init())
            let normalRow = try XCTUnwrap(prepareRows([entry], interaction: history).first as? ChatCompactTextItem)
            let previewRow = try XCTUnwrap(prepareRows([entry], interaction: preview).first as? ChatCompactTextItem)
            let normalHeader = try XCTUnwrap(renderType == .list ? normalRow.listHeader : normalRow.chrome.header)
            let previewHeader = try XCTUnwrap(renderType == .list ? previewRow.listHeader : previewRow.chrome.header)
            XCTAssertEqual(previewHeader.author.attributedString.string, "Sender")
            XCTAssertEqual(previewHeader.author.attributedString, normalHeader.author.attributedString)
            XCTAssertEqual(previewHeader.badge?.attributedString, normalHeader.badge?.attributedString)
            XCTAssertNotNil(previewHeader.badge)
            XCTAssertNotNil(previewRow.edit?.label)
            XCTAssertEqual(previewRow.dateText, normalRow.dateText)
            XCTAssertEqual(previewRow.peer?.id, author.id)
            XCTAssertEqual(previewRow.geometry?.contentFrame, normalRow.geometry?.contentFrame)
            if renderType == .bubble {
                XCTAssertTrue(previewRow.canHasFloatingPhoto)
                XCTAssertGreaterThan(previewRow.chrome.avatarInset, 0)
                XCTAssertEqual(previewRow.chrome.avatarInset, normalRow.chrome.avatarInset)
                XCTAssertEqual(ChatFloatingAvatarRuns.row(previewRow).author, author.id)
                XCTAssertEqual(ChatFloatingAvatarRuns.row(previewRow), ChatFloatingAvatarRuns.row(normalRow))
            } else {
                let layout = try XCTUnwrap(previewRow.textRowLayout(width: previewRow.width, textOffset: 0))
                XCTAssertEqual(layout.chrome.avatars.map(\.peer.id), [author.id])
            }
        }
    }

    func testPinnedListPreparesCompactTextRowsWithDate() throws {
        let context = try sharedCardAccount()
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let peer = user(peerId, name: "Peer")
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                              flags: [], tags: [.pinned], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: peer, text: "asdf", attributes: [], media: [], peers: SimpleDictionary([peerId: peer]),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let pinned = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .pinned)
        XCTAssertTrue(ChatCompactChrome.supportsHistory(message, interaction: pinned))
        XCTAssertTrue(ChatCompactChrome.historyMode(pinned))
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let row = try XCTUnwrap(prepareRows([entry], interaction: pinned).first as? ChatCompactTextItem)
        XCTAssertNotNil(row.dateText)
    }

    func testPaidMessagesPrepareServiceAndDatedMessageRows() throws {
        applyMacEnglishStrings()
        ChatHistoryModelHooks.install(.placeholder)
        let context = try sharedCardAccount()
        let mikhail = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Mikhail")
        let me = user(context.peerId, name: "Me")
        let stars = StarsAmount(value: 1000, nanos: 0)
        let group = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)),
                                    accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0,
                                    participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil,
                                    adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
                                    nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                    emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                                    sendPaidMessageStars: stars, linkedMonoforumId: nil)
        let introduction = String(repeating: "Here is the message. ", count: 28) + "\n"
        let body = introduction + "Quoted text"
        let attributes: [MessageAttribute] = [
            PaidStarsMessageAttribute(stars: stars, postponeSending: false),
            EditedMessageAttribute(date: 1_800_000_010, isHidden: false),
            TextEntitiesMessageAttribute(entities: [.init(range: introduction.utf16.count..<body.utf16.count, type: .BlockQuote(isCollapsed: false))])
        ]

        let cases: [(peer: Peer, author: TelegramUser, notice: String?)] = [
            (mikhail, mikhail, "Mikhail paid 1000 Stars to send a message"),
            (mikhail, me, "You paid 1000 Stars to send a message"),
            (group, mikhail, nil),
            (group, me, nil)
        ]
        for (peer, author, notice) in cases {
            var peers = SimpleDictionary<PeerId, Peer>([peer.id: peer])
            peers[author.id] = author
            let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                                  flags: author.id == me.id ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                  author: author, text: body, attributes: attributes, media: [], peers: peers, associatedMessages: .init(),
                                  associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let source = MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
            let location = ChatLocation.peer(peer.id)
            let entries = messageEntries([source], location: location, renderType: .bubble, timeDifference: 2, chatTheme: theme, accountPeerId: context.peerId)
            XCTAssertEqual(entries.map(\.isFakeMessage), notice == nil ? [false] : [true, false])
            let interaction = ChatInteraction(chatLocation: location, context: context, mode: .history)
            let prepared = [prepareRows(entries, interaction: interaction),
                            prepareRows(entries, interaction: interaction, visibleRows: { NSRange(location: 0, length: entries.count) })]
            for rows in prepared {
                let messages = rows.compactMap { $0 as? ChatCompactTextItem }
                let services = rows.compactMap { $0 as? ChatLoomHistoryServiceItem }
                XCTAssertEqual(rows.count, notice == nil ? 1 : 2)
                XCTAssertEqual(messages.count, 1)
                XCTAssertEqual(services.map { $0.serviceText.attributedString.string }, notice.map { [$0] } ?? [])
                if let service = services.first {
                    XCTAssertEqual(ChatLoomDrawnService.make(service, width: service.width)?.kind, .service)
                }
                let row = try XCTUnwrap(messages.first)
                XCTAssertEqual(row.message?.text, body)
                XCTAssertNotNil(row.textLayout)
                XCTAssertFalse(try XCTUnwrap(row.date).attributedString.string.isEmpty)
                XCTAssertNotNil(row.edit?.label)
                XCTAssertEqual(row.paid?.count.attributedString.string, notice == nil ? "1000" : nil)
            }
        }
    }

    func testGramTransferPublishesReactionsBeneathTheCard() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let author = user(context.peerId, name: "Sender")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let media = TelegramMediaAction(action: .gramTransfer(amount: 100_000_000, peerAddress: "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG",
                                                               transactionId: "test-transfer", comment: nil, commentEncrypted: false))
        let reaction = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)],
                                                 recentPeers: [], topPeers: [])
        for renderType: ChatItemRenderType in [.bubble, .list] {
            let entries = [false, true].enumerated().map { index, hasReaction -> ChatHistoryEntry in
                let message = Message(stableId: UInt32(index + 1), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)),
                                      globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                                      flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "",
                                      attributes: hasReaction ? [reaction] : [], media: [media], peers: SimpleDictionary([peer.id: peer, author.id: author]),
                                      associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let data = ChatHistoryEntryData(nil, .init(walletFiatRate: .init(unitsPerGram: 1, currencySymbol: "$")))
                return .MessageEntry(message, message.index, true, renderType, .Full(rank: nil, rankType: .none, header: .normal), nil, data)
            }
            let width: CGFloat = 1600
            let rows = prepareRows(entries, interaction: interaction, width: width).compactMap { $0 as? ChatLoomHistoryServiceItem }
            let plain = try XCTUnwrap(rows.first { $0.message?.id.id == 1 })
            let reacted = try XCTUnwrap(rows.first { $0.message?.id.id == 2 })
            XCTAssertNil(plain.reactionsLayout)
            let reactions = try XCTUnwrap(reacted.reactionsLayout)
            XCTAssertEqual(reacted.height, plain.height + reactions.size.height)
            let drawn = try XCTUnwrap(ChatLoomDrawnService.make(reacted, width: width))
            let textFrame = try XCTUnwrap(drawn.regions.first { $0.region == .text }?.frame)
            XCTAssertEqual(textFrame.midX, width / 2, accuracy: 0.5)
            let card = try XCTUnwrap(drawn.layers.compactMap { layer -> CGRect? in
                if case let .walletTransfer(frame) = layer { return frame }
                return nil
            }.first)
            XCTAssertEqual(card.midX, width / 2, accuracy: 0.5)
            let owner = ChatLoomDrawnRows(textOffset: 0)
            owner.rowItem = { _ in reacted }
            let token = NSObject()
            owner.begin(token, key: 2, revision: 1, palette: LoomTheme.light.identity, candidate: .service(drawn))
            defer { owner.end(token) }
            let row = try XCTUnwrap(owner.registration(for: 2))
            let frame = try XCTUnwrap(row.regions.first { $0.region == .reactions }?.frame)
            XCTAssertEqual(frame.midX, card.midX, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(frame.minY, card.maxY)
            XCTAssertEqual(frame.maxY, reacted.height)
            guard case let .record(presentation) = row.value,
                  case let .record(chip)? = presentation["reactions"]?.asList?.first else { return XCTFail("Missing Loom reaction chip") }
            XCTAssertEqual(chip["id"], .string("custom.1"))
        }
    }

    func testGramTransferContextMenuUsesTheClickedCardEdge() throws {
        final class MountedCard: LoomNativeControl {
            let view = NSView()

            func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        }

        ChatMediaUIHooks.install(.placeholder)
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let author = user(context.peerId, name: "Sender")
        let seeded = expectation(description: "Seed menu peers")
        let seed = context.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([author, peer], update: { _, updated in updated })
        }.start(completed: { seeded.fulfill() })
        wait(for: [seeded], timeout: 5)
        seed.dispose()

        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let transfer = TelegramMediaAction(action: .gramTransfer(amount: 100_000_000, peerAddress: "UQBvW8Z5huBkMJYdnfAEM5JqTNkuWX3diqYENkWsIL0XggGG",
                                                                   transactionId: "test-transfer", comment: nil, commentEncrypted: false))
        let message = cardMessage(chat: peer, media: [transfer], peers: [author])
        let data = ChatHistoryEntryData(nil, .init(walletFiatRate: .init(unitsPerGram: 1, currencySymbol: "$")))
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .list, .Full(rank: nil, rankType: .none, header: .normal), nil, data)
        let row = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatLoomHistoryServiceItem)
        let frame = CGRect(x: 0, y: 0, width: 460, height: 260)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: .direct))
        let root = try XCTUnwrap(list.loomView)
        let mountedCard = MountedCard()
        let media = root.media
        root.media = { element, changed in
            element.style.id == "walletTransfer" ? mountedCard : media?(element, changed)
        }
        content.addSubview(list.view)
        list.set(newestFirst: [row], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let card = mountedCard.view
        XCTAssertTrue(card.window === window)

        let previous = AppMenu.presenter
        defer { AppMenu.presenter = previous }
        for x in [card.bounds.minX + 8, card.bounds.maxX - 8] {
            let location = card.convert(CGPoint(x: x, y: card.bounds.midY), to: nil)
            let hit = try XCTUnwrap(content.hitTest(location))
            XCTAssertTrue(hit === card || hit.isDescendant(of: card))
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: location, modifierFlags: [],
                                                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                        context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            let presented = expectation(description: "Present menu at the card edge")
            AppMenu.presenter = (activeMenu: { nil }, present: { _, click, _, _ in
                XCTAssertTrue(click === event)
                XCTAssertEqual(click.locationInWindow, location)
                presented.fulfill()
            }, closeAll: {}, keepOpen: {})
            if !list.handleNative(event) { root.rightMouseDown(with: event) }
            wait(for: [presented], timeout: 5)
        }
    }

    func testWidgetMessagesUseDrawnMediaInAllCaptionPositions() throws {
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Widget sender")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let widget = TelegramMediaWidget(width: 300, height: 120, payload: Data([0x78, 0x9c, 0x03, 0x00, 0x00, 0x00, 0x00, 0x01]))
        for (index, caption) in ["", "Caption below", "Caption above"].enumerated() {
            let message = Message(stableId: UInt32(index + 1), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                                  flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                  author: peer, text: caption, attributes: index == 2 ? [InvertMediaMessageAttribute()] : [], media: [widget],
                                  peers: SimpleDictionary([peer.id: peer]), associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:],
                                  associatedThreadInfo: nil, associatedStories: [:])
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let item = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactWidgetMediaItem)
            let drawn = try XCTUnwrap(ChatLoomVisualBubble.makeCompact(item, key: index + 1, store: ChatLoomVisualStore(owner: nil), textOffset: 0))
            XCTAssertEqual(drawn.widget?.source, "chatwidget:\(index + 1)")
            XCTAssertEqual(drawn.widget?.frame, item.geometry.media)
            XCTAssertEqual(drawn.widget?.frame.size, CGSize(width: 300, height: 120))
            XCTAssertTrue(drawn.cells.isEmpty)
            XCTAssertEqual(drawn.pill != nil, index != 1)
            switch index {
            case 0:
                XCTAssertNil(item.geometry.caption)
            case 1:
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(item.geometry.caption).minY, item.geometry.media.maxY)
            default:
                XCTAssertLessThanOrEqual(try XCTUnwrap(item.geometry.caption).maxY, item.geometry.media.minY)
            }
        }
    }

    func testFloatingDropResolvesTheDrawnMessageWithoutAHostedRow() throws {
        ChatMediaUIHooks.install(.placeholder)
        let context = try sharedCardAccount()
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 10),
                              globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000,
                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: peer, text: "Message to quote", attributes: [], media: [], peers: SimpleDictionary([peer.id: peer]),
                              associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let item = try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactTextItem)
        let frame = CGRect(x: 0, y: 0, width: 460, height: 160)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try XCTUnwrap(window.contentView)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment, frame: frame, bubbleShape: .direct))
        content.addSubview(list.view)
        list.set(newestFirst: [item], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
        let view = try XCTUnwrap(list.loomView)
        let key = list.key(for: item)
        XCTAssertNotNil(list.drawnRows?.registration(for: key))
        let rect = try XCTUnwrap(list.drawnRowRect(key: key))
        let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        let target = try XCTUnwrap(list.floatingMessageTarget(atWindowPoint: point, overlay: content))
        XCTAssertEqual(target.message.id, message.id)
        XCTAssertNotNil(target.shape)
        let bubble = item.drawnBubbleFrame(rowWidth: rect.width).offsetBy(dx: rect.minX + list.drawnOffset(key), dy: rect.minY)
        let outline = view.convert(target.rect, from: nil)
        XCTAssertEqual(outline.minX, bubble.minX - ChatFloatingTargetShape.bubbleOutset, accuracy: 0.5)
        XCTAssertEqual(outline.width, bubble.width + ChatFloatingTargetShape.bubbleOutset * 2, accuracy: 0.5)
        XCTAssertLessThan(outline.width, rect.width)
    }

    func testTextSendFlightLandsWithoutRefadingBodyOrChecks() throws {
        ChatMediaUIHooks.install(.placeholder)
        let context = try sharedCardAccount()
        let me = user(context.peerId, name: "Sender")
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)

        func row(namespace: Int32, id: Int32, flags: MessageFlags, read: Bool, edited: Bool = false) throws -> ChatCompactTextItem {
            let timestamp: Int32 = edited ? 1_800_000_060 : 1_800_000_000
            let attributes: [MessageAttribute] = edited ? [EditedMessageAttribute(date: timestamp, isHidden: false)] : []
            let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: namespace, id: id),
                                  globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                                  flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                                  author: me, text: "test", attributes: attributes, media: [], peers: SimpleDictionary([peer.id: peer, me.id: me]),
                                  associatedMessages: .init(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            let entry = ChatHistoryEntry.MessageEntry(message, message.index, read, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            return try XCTUnwrap(prepareRows([entry], interaction: interaction).first as? ChatCompactTextItem)
        }

        let pending = try row(namespace: Namespaces.Message.Local, id: 1, flags: [.Unsent], read: false)
        let confirmed = try row(namespace: Namespaces.Message.Cloud, id: 2, flags: [], read: true)
        let updated = try row(namespace: Namespaces.Message.Cloud, id: 2, flags: [], read: true, edited: true)
        XCTAssertEqual(pending.stableId, confirmed.stableId)

        let size = CGRect(x: 0, y: 0, width: 460, height: 160)
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: environment, frame: size, bubbleShape: .direct))
        let width = ChatLoomHistoryList.DrawnWidth(points: size.width, epoch: 1, isSettled: true)
        list.set(newestFirst: [pending], animated: false, drawnWidth: width)
        let key = list.key(for: pending)
        let hold = try XCTUnwrap(list.holdCompactTextForFlight(pending))
        list.set(newestFirst: [confirmed], animated: false)
        XCTAssertTrue(hold.compactItem === confirmed)
        hold.release()

        func layers() throws -> [CALayer] {
            let row = try XCTUnwrap(list.realizedRowElement(key: key))
            guard case let .record(record)? = list.drawnRows?.registration(for: key)?.value else {
                XCTFail("Expected the drawn bubble")
                return []
            }
            let sent = try XCTUnwrap(record["state"]?.asString)
            let read = try XCTUnwrap(record["read"]?.asString)
            var found: [String: CALayer] = [:]
            row.forEachDescendant { part in
                guard let layer = part.renderObject as? CALayer else { return }
                if case let .record(span)? = part.style.spans.asList?.first, span["text"]?.asString == "test" {
                    found["body"] = layer
                } else if part.style.image == sent || part.style.image == read {
                    found[part.style.image] = layer
                }
            }
            return try ["body", sent, read].map { try XCTUnwrap(found[$0], $0) }
        }

        func assertOpaque(_ layers: [CALayer], line: UInt = #line) {
            for layer in layers {
                XCTAssertEqual(layer.opacity, 1, line: line)
                XCTAssertNil(layer.animation(forKey: kCATransition), line: line)
                XCTAssertFalse((layer.animationKeys() ?? []).contains {
                    (layer.animation(forKey: $0) as? CAPropertyAnimation)?.keyPath == "opacity"
                }, line: line)
            }
        }

        let landed = try layers()
        assertOpaque(landed)
        list.set(newestFirst: [updated], animated: false, morphing: [updated.stableId])
        let refreshed = try layers()
        XCTAssertTrue(zip(landed, refreshed).allSatisfy { $0 === $1 })
        assertOpaque(refreshed)
    }

    func testVideoPlayerIsCreatedOnlyAfterItsRowStaysPlayable() throws {
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { _ in "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let context = try sharedCardAccount()
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 51), partialReference: nil, resource: LocalFileMediaResource(fileId: 51),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 1024,
                                     attributes: [.Video(duration: 3, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                     alternativeRepresentations: [])
        let store = ChatLoomVisualStore(owner: nil)
        let config = ChatLoomVisualPlayerConfig(source: ChatLoomVisualStore.playerPrefix + "51", file: file, reference: .standalone(media: file),
                                                postbox: context.account.postbox, corners: ImageCorners(), fill: false, protected: false)
        let staying = ChatLoomVisualPlayerLayer(store: store, config: config)
        staying.setPlayable(true)
        XCTAssertTrue(staying.layer.sublayers?.isEmpty ?? true)
        let passing = ChatLoomVisualPlayerLayer(store: store, config: config)
        passing.setPlayable(true)
        passing.setPlayable(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.35))
        XCTAssertEqual(staying.layer.sublayers?.count, 1)
        XCTAssertTrue(passing.layer.sublayers?.isEmpty ?? true)
    }

    func testEmojiStatusPresentationKeepsTheLaidOutStickerFrame() throws {
        let context = try sharedCardAccount()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = NSView(frame: NSRect(origin: .zero, size: window.frame.size))
        view.wantsLayer = true
        window.contentView = view
        let root = try XCTUnwrap(view.layer)
        let frame = CGRect(x: 42, y: 18, width: 16, height: 16)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, emoji: .init(fileId: 1, file: nil, emoji: ""),
                                             size: frame.size, playPolicy: .playCount(2), checkStatus: true)
        sticker.frame = frame
        root.addSublayer(sticker)
        CATransaction.commit()
        CATransaction.flush()

        let presentation = try XCTUnwrap(sticker.presentation())
        XCTAssertEqual(presentation.frame, frame)
        XCTAssertNil(sticker.animation(forKey: "position"))
    }

    func testPhotoAndAlbumUseVisualRowsAcrossHistoryModes() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient")
        let author = user(context.peerId, name: "Sender")
        let reaction: MessageReaction.Reaction = .custom(1)
        let cases: [(ChatMode, Int32, Int32, MessageFlags)] = [
            (.history, Namespaces.Message.Cloud, 1_800_000_000, []),
            (.preview, Namespaces.Message.Cloud, 1_800_000_000, []),
            (.pinned, Namespaces.Message.Cloud, 1_800_000_000, []),
            (.scheduled, Namespaces.Message.ScheduledCloud, 1_800_000_000, []),
            (.scheduled, Namespaces.Message.ScheduledLocal, scheduleWhenOnlineTimestamp, [.Unsent])
        ]
        for (mode, namespace, timestamp, flags) in cases {
            let location = ChatLocation.peer(peer.id)
            let interaction = ChatInteraction(chatLocation: location, context: context, mode: mode)
            let attributes: [MessageAttribute] = mode == .history || mode == .preview
                ? [ReactionsMessageAttribute(canViewList: true, isTags: false,
                                             reactions: [.init(value: reaction, count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])]
                : []
            for renderType: ChatItemRenderType in [.bubble, .list] {
                let group = MessageGroupInfo(stableId: 2)
                let photo = photoEntry(1, peer: peer, author: author, namespace: namespace, timestamp: timestamp, flags: flags,
                                       renderType: renderType, attributes: attributes)
                let album = ChatHistoryEntry.groupedPhotos([2, 3].map {
                    photoEntry($0, peer: peer, author: author, namespace: namespace, timestamp: timestamp, flags: flags,
                               renderType: renderType, group: group, attributes: attributes)
                }, groupInfo: group)
                let rows = prepareRows([photo, album], interaction: interaction)
                let mediaRows = rows.compactMap { $0 as? ChatCompactMediaItem }
                XCTAssertEqual(rows.count, 2)
                XCTAssertEqual(mediaRows.map { $0.visualCells.count }.sorted(), [1, 2], "\(mode) \(namespace) \(renderType)")
                for row in mediaRows {
                    XCTAssertTrue(row.visualCells.allSatisfy { $0.parameters.automaticDownloadFunc($0.message) })
                    if !attributes.isEmpty, renderType == .bubble || row.visualCells.count == 1 {
                        XCTAssertEqual(row.reactionsLayout?.reactions.map(\.value.value), [reaction], "\(mode) \(renderType) \(row.visualCells.count) cells")
                        if mode == .preview, let chip = row.reactionsLayout?.reactions.first {
                            chip.action(reaction, false)
                        }
                    }
                    if mode == .scheduled {
                        XCTAssertNil(row.geometry.read)
                        XCTAssertEqual(row.sending, flags.contains(.Unsent))
                        XCTAssertFalse(row.date.attributedString.string.isEmpty)
                    }
                }
            }
        }
    }

    func testSevenPhotoAlbumWithMultipleCaptionsKeepsEveryTile() throws {
        let context = try sharedCardAccount()
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let channel = TelegramChannel(id: channelId, accessHash: nil, title: "Photo Channel", username: nil, photo: [],
                                      creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])),
                                      flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                                      usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                      profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                                      verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        let interaction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
        let group = MessageGroupInfo(stableId: 12)
        let ids = Array(Int32(1)...7)
        let captions: [Int32: String] = [2: "First caption", 5: "Another caption"]
        for hasViewCount in [true, false] {
            let attributes: [MessageAttribute] = hasViewCount ? [ViewCountMessageAttribute(count: 101)] : []
            for renderType in [ChatItemRenderType.bubble, .list] {
                let photos = ids.map { id in
                    photoEntry(id, peer: channel, author: channel, namespace: Namespaces.Message.Cloud, timestamp: 1_800_000_000,
                               flags: [.Incoming], renderType: renderType, group: group, attributes: attributes, text: captions[id] ?? "")
                }
                let album = ChatHistoryEntry.groupedPhotos(photos, groupInfo: group)
                let rows = prepareRows([album], interaction: interaction)
                XCTAssertEqual(rows.count, 1)
                let row = try XCTUnwrap(rows.first as? ChatCompactMediaItem, "\(renderType), view count: \(hasViewCount)")
                XCTAssertEqual(row.visualCells.map { $0.message.id.id }, ids)
                XCTAssertTrue(row.visualCells.allSatisfy { !$0.frame.isEmpty })
                XCTAssertEqual(row.captionMessage?.id.id, 2)
                XCTAssertEqual(row.caption?.attributedString.string, captions[2])
                XCTAssertEqual(row.messages.first { $0.id.id == 5 }?.text, captions[5])
                XCTAssertEqual((row.mediaChrome?.channel ?? row.listChrome?.channel) != nil, hasViewCount)
            }
        }
    }

    func prepareRows(_ entries: [ChatHistoryEntry], interaction: ChatInteraction, visibleRows: (() -> NSRange?)? = nil,
                     width: CGFloat = 460) -> [HostedRowItem] {
        let wrapped = entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil) }
        let history = ChatHistoryView(originalView: nil, filteredEntries: wrapped, theme: theme,
                                      locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: interaction.chatLocation, tag: nil, id: 0))
        let completed = expectation(description: "Prepare \(interaction.mode) rows")
        var rows: [HostedRowItem] = []
        let disposable = prepareEntries(from: nil, to: history, timeDifference: 0, initialSize: CGSize(width: width, height: 500),
                                        interaction: interaction, animated: false, scrollPosition: nil, reason: .Initial(fadeIn: false),
                                        animationInterface: nil, side: nil, messagesViewQueue: .mainQueue(), visibleRows: visibleRows).start(next: { result in
            rows += result.0.inserted.map { $0.1 }
        }, completed: { completed.fulfill() })
        wait(for: [completed], timeout: 5)
        disposable.dispose()
        return rows
    }

    func user(_ id: PeerId, name: String) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil,
                     photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                     storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                     profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func photoEntry(_ id: Int32, peer: Peer, author: Peer, namespace: Int32, timestamp: Int32, flags: MessageFlags,
                            renderType: ChatItemRenderType, group: MessageGroupInfo? = nil, attributes: [MessageAttribute] = [],
                            text: String = "") -> ChatHistoryEntry {
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320),
                                                               resource: LocalFileMediaResource(fileId: Int64(id)),
                                                               progressiveSizes: [], immediateThumbnailData: nil)
        let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: Int64(id)),
                                       representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        peers[author.id] = author
        let message = Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peer.id, namespace: namespace, id: id),
                              globallyUniqueId: nil, groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, threadId: nil,
                              timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                              author: author, text: text, attributes: attributes, media: [image], peers: peers, associatedMessages: SimpleDictionary(),
                              associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        return .MessageEntry(message, message.index, true, renderType, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
    }

    func openAccount(at root: String) throws -> MediaModeTestContext {
        _ = Self.initializeAccountEnvironment
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: false, isReadOnly: false,
                                                                  useCaches: true, removeDatabaseOnError: true,
                                                                  accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { data, _ in data }, finishInitialization: {}))
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false,
                                                       key: ValueBoxEncryptionParameters.Key(data: Data(repeating: 7, count: 32))!,
                                                       salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: 9, count: 16))!)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "", languagesCategory: "macos", appVersion: "ChatUITests",
                                                       voipMaxLayer: 92, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]),
                                                       externalRecaptchaRequestVerification: { _, _ in .complete() }, autolockDeadine: .single(nil),
                                                       encryptionProvider: OpenSSLEncryptionProvider(), deviceModelName: nil, useBetaFeatures: false,
                                                       isICloudEnabled: false, networkEngineFactory: MediaModeOfflineEngine())
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) },
                                                prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let ready = expectation(description: "Open offline account")
        var context: MediaModeTestContext?
        let disposable = (manager.transaction { transaction -> AccountRecordId in
            transaction.updateSharedData(SharedDataKeys.networkEngineSettings, { _ in PreferencesEntry(NetworkEngineSettings(engine: .rust)) })
            let proxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
            transaction.updateSharedData(SharedDataKeys.proxySettings, { _ in
                PreferencesEntry(ProxySettings(enabled: true, servers: [proxy], activeServer: proxy, useForCalls: false))
            })
            let attributes: [TelegramAccountManagerTypes.Attribute] = [.environment(AccountEnvironmentAttribute(environment: .test))]
            let id = transaction.createRecord(attributes)
            transaction.updateRecord(id, { _ in AccountRecord(id: id, attributes: attributes, temporarySessionId: nil) })
            return id
        } |> mapToSignal { id in
            openPostbox(basePath: root + "/" + accountRecordIdPathName(id) + "/postbox", seedConfiguration: telegramPostboxSeedConfiguration,
                        encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: false,
                        isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true)
            |> mapToSignal { result -> Signal<AccountRecordId, NoError> in
                guard case let .postbox(postbox) = result else { return .complete() }
                return postbox.transaction { transaction -> AccountRecordId in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: nil, invalidatedChannels: []))
                    return id
                }
            } |> take(1)
        } |> mapToSignal { id in
            accountWithId(accountManager: manager, networkArguments: arguments, id: id, encryptionParameters: encryption, supplementary: false,
                          isSupportUser: false, rootPath: root, beginWithTestingEnvironment: true, backupData: nil, auxiliaryMethods: auxiliary,
                          shouldKeepAutoConnection: false)
        } |> deliverOnMainQueue).start(next: { result in
            guard case let .authorized(account) = result, context == nil else { return }
            context = MediaModeTestContext(account: account, accountManager: manager)
            ready.fulfill()
        })
        wait(for: [ready], timeout: 15)
        disposable.dispose()
        return try XCTUnwrap(context)
    }
}

private final class MediaModeOfflineEngine: NetworkEngineFactory, NetworkEngine {
    let kind: NetworkEngineKind = .rust
    var supportsWebProxy: Bool { true }

    func makeEngine(context: MTContext, isAppExtension: Bool) -> NetworkEngine? { self }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?,
                     delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        MediaModeOfflineSession(datacenterId: datacenterId)
    }
}

private final class MediaModeOfflineSession: NetworkEngineSession, NetworkEngineRequestService {
    let datacenterId: Int
    var requestService: NetworkEngineRequestService { self }

    init(datacenterId: Int) { self.datacenterId = datacenterId }

    func add(_ request: NetworkEngineRequest) -> Disposable { EmptyDisposable }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}
    func movePendingRequests(to service: NetworkEngineRequestService, deadline: Double, completion: @escaping () -> Void) { completion() }
}

class MediaModeTestContext: AccountContextProtocol, SharedAccountContextProtocol, ChatThemesContextProviding, CaptureExclusionContextProviding, FetchManagerContextProviding, ReactionsContextProviding, DiceCacheContextProviding, InlineStickersContextProviding {
    let account: Account
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    lazy var engine = TelegramEngine(account: account)
    var sharedContext: MediaModeTestContext { self }
    var peerId: PeerId { account.peerId }
    var myPeer: Peer? { nil }
    var playbackWindow: Window?
    var window: Window {
        if let playbackWindow { return playbackWindow }
        fatalError("No window in history pipeline tests")
    }
    var isPremium: Bool { false }
    var isSupport: Bool { false }
    var isExternal: Bool { true }
    var timeDifference: TimeInterval { 0 }
    var appConfiguration: AppConfiguration { .defaultValue }
    var limitConfiguration: LimitsConfiguration { .defaultValue }
    var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }
    var meUrlDisplayPrefix: String { "t.me/" }
    var meUrlHost: String { "t.me" }
    var layout: SplitViewState { .dual }
    var timestamp: Int32 { Int32(Date().timeIntervalSince1970) }
    var contentSettings: ContentSettings { .default }
    var isCurrent: Bool { true }
    var recentlyUserPeerIds: Signal<[PeerId], NoError> { .single([]) }
    let cancelGlobalSearch = ValuePromise<Bool>(false)
    var bindings: AccountContextBindings { fatalError("No bindings in history pipeline tests") }
    var isFrozen: Bool { false }
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { fatalError() }
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: appConfiguration) }
    var premiumOrder: PremiumPromoOrder { fatalError() }
    let globalPeerHandler = Promise<ChatLocation?>(nil)
    let globalForumId = ValuePromise<PeerId?>(nil)
    var globalLocationId: ChatLocation? { nil }
    var diceCache: DiceCache { fatalError() }
    var captureExclusionManager: CaptureExclusionManager { fatalError() }
    var autoplayMedia: AutoplayMediaPreferences { .defaultSettings }
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { .single([]) }
    var layoutValue: Signal<SplitViewState, NoError> { .single(layout) }
    var isInGlobalSearch = false
    var stickerSettings: StickerSettings { .defaultSettings }
    var emojiGameInfo: EmojiGameInfo { fatalError() }
    var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }
    var inlinePacksContext: InlineStickersContext { fatalError() }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var debug: Bool { false }
    var privacy: Signal<AccountPrivacySettings?, NoError> { .single(nil) }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { fatalError() }
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { [] }
    var temporaryPassword: String? { nil }
    var premiumIsBlocked: Bool { false }
    var contentConfig = ContentSettingsConfiguration.default
    var fetchManager: FetchManager { fatalError() }
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    var starsContext: StarsContext { fatalError() }
    var tonContext: StarsContext { fatalError() }
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    lazy var reactions = Reactions(engine)
    var activeSessionsContext: ActiveSessionsContext { fatalError() }
    var blockedPeersContext: BlockedPeersContext { fatalError() }
    var webSessions: WebSessionsContext { fatalError() }
    var hasPassportSettings: Promise<Bool> { fatalError() }
    var isKeyWindow: Signal<Bool, NoError> { .single(false) }
    var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .never() }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .never() }
    var baseSettings: BaseApplicationSettings { .defaultSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(baseSettings) }
    var hasActiveCall: Bool { false }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?

    init(account: Account, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        self.account = account
        self.accountManager = accountManager
    }

    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> ChatLocationInput {
        .peer(peerId: location.peerId, threadId: location.threadId)
    }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<MessageId?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: MessageIndex) {}
    func addRecentlyUsedPeer(peerId: PeerId) {}
    func checkFirstRecentlyForDuplicate(peerId: PeerId) {}
    func updateMessagesPrivacy(noPaidMessages: SelectivePrivacySettings, globalSettings: GlobalPrivacySettings) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    func marketComission(_ currency: CurrencyAmount.Currency) -> Double { fatalError() }
    func setTemporaryPwd(_ password: String) {}
    func resetTemporaryPwd() {}
    func isLite(_ key: LiteModeKey) -> Bool { false }
    func beginNewAuth(testingEnvironment: Bool) {}
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func dropCrossCall() {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(false) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(false) }
    func updateStatusBarImage(_ image: NSImage?) {}
}
