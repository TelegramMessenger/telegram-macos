import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func suggestedPhoto() -> TelegramMediaImage {
        TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 9_820_001),
                           representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: LocalFileMediaResource(fileId: 9_820_001),
                                                                              progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)],
                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private func actionRow(_ action: TelegramMediaActionType, incoming: Bool, bubble: Bool = true, in context: MediaModeTestContext) -> (item: ChatCompactActionCardItem?, interaction: ChatInteraction) {
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        let author: Peer = incoming ? peer : user(context.peerId, name: "Me")
        peers[author.id] = author
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil,
                              groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [],
                              localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [TelegramMediaAction(action: action)], peers: peers,
                              associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let item = ChatCompactActionCardItem.makeAction(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme)
        _ = item?.makeSize(460, oldWidth: 0)
        return (item, interaction)
    }

    func testSuggestedPhotoAndWallpaperActionsAreCardsWithAPictureAndAButton() throws {
        applyMacEnglishStrings()
        try withContext { context in
            for bubble in [true, false] {
                for incoming in [true, false] {
                    let photo = actionRow(.suggestedProfilePhoto(image: suggestedPhoto()), incoming: incoming, bubble: bubble, in: context)
                    let item = try XCTUnwrap(photo.item, "photo incoming \(incoming)")
                    XCTAssertNil(item.pill, "the suggestion text lives inside the card")
                    let card = try XCTUnwrap(item.drawnCard(width: 460))
                    XCTAssertEqual(card.kind, .suggestPhoto)
                    XCTAssertTrue(card.groups.flatMap(\.layers).contains(where: { if case .imageSource = $0 { return true }; return false }))
                    XCTAssertEqual(item.cardFrame(rowWidth: 460).width, 200)
                    XCTAssertEqual(item.cardFrame(rowWidth: 460).height, item.cardHeight)
                    XCTAssertEqual(item.height, item.cardTop + item.cardHeight + (item.isBubbled ? 3 : 6), accuracy: 0.5)
                    XCTAssertEqual(item.buttonText.attributedString.string, ChatUI.L.chatService.suggestView)
                    XCTAssertNotNil(card.regions.first(where: { $0.name == ChatCompactActionCardItem.openRegion }))

                    let wallpaper = actionRow(.setChatWallpaper(wallpaper: .color(0x336699), forBoth: false), incoming: incoming, bubble: bubble, in: context)
                    let wallpaperItem = try XCTUnwrap(wallpaper.item, "wallpaper incoming \(incoming)")
                    XCTAssertNotNil(wallpaperItem.pill, "the line above the card")
                    XCTAssertEqual(wallpaperItem.cardHeight, 160)
                    let wallpaperCard = try XCTUnwrap(wallpaperItem.drawnCard(width: 460))
                    XCTAssertEqual(wallpaperCard.kind, .wallpaper)
                    XCTAssertEqual(wallpaperItem.buttonText.attributedString.string, incoming ? ChatUI.L.chatService.viewBackground : ChatUI.L.chatService.updateBackground)
                }
            }
        }
    }

    func testOtherActionsAreNotActionCards() throws {
        try withContext { context in
            XCTAssertNil(actionRow(.suggestedProfilePhoto(image: nil), incoming: true, in: context).item)
            XCTAssertNil(actionRow(.historyScreenshot, incoming: true, in: context).item)
            XCTAssertTrue(ChatCompactActionCardItem.isActionCard(.setChatWallpaper(wallpaper: .color(0x336699), forBoth: true)))
        }
    }

    func testAUniqueGiftThemeIsACardWithTheGiftTileAndAViewButton() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_830_010), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_830_010),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 100,
                                         attributes: [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)], alternativeRepresentations: [])
            let attributes: [StarGift.UniqueGift.Attribute] = [
                .model(name: "Pepe", file: file, rarity: .rare, crafted: false),
                .backdrop(name: "Azure", id: 1, innerColor: 0x2d8bd4, outerColor: 0x1b4f80, patternColor: 0x3fa0f0, textColor: 0xffffff, rarity: .uncommon),
                .pattern(name: "Stars", file: file, rarity: .permille(20))
            ]
            let gift = StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: attributes, availability: .init(issued: 10, total: 100),
                                           giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
                                           themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
            for incoming in [true, false] {
                let row = actionRow(.setChatTheme(chatTheme: .gift(.unique(gift), [])), incoming: incoming, in: context)
                let item = try XCTUnwrap(row.item, "incoming \(incoming)")
                XCTAssertNil(item.pill)
                XCTAssertEqual(item.cardHeight, 10 + 80 + 10 + (item.infoTextHeight) + 10 + 30 + 10, accuracy: 0.5)
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                XCTAssertEqual(card.kind, .setTheme)
                let layers = card.groups.flatMap(\.layers)
                XCTAssertTrue(layers.contains(where: { if case let .imageSource(name, frame) = $0 { return name.contains("gift:") && frame.size == CGSize(width: 80, height: 80) }; return false }))
                XCTAssertEqual(card.media.count, 1)
                XCTAssertEqual(card.media[0].frame.size, CGSize(width: 50, height: 50))
                XCTAssertEqual(item.buttonText.attributedString.string, ChatUI.L.chat.serviceSetThemeButtonView)
            }
            XCTAssertFalse(ChatCompactActionCardItem.isActionCard(.setChatTheme(chatTheme: .emoticon("x"))))
        }
    }

    func testAnUpdatedGroupPhotoIsALineWithAThumbnailUnderIt() throws {
        applyMacEnglishStrings()
        try withContext { context in
            for bubble in [true, false] {
                let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
                var peers = SimpleDictionary<PeerId, Peer>()
                peers[peer.id] = peer
                let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil,
                                      groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [],
                                      localTags: [], customTags: [], forwardInfo: nil, author: peer, text: "", attributes: [], media: [TelegramMediaAction(action: .photoUpdated(image: suggestedPhoto()))], peers: peers,
                                      associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
                let item = try XCTUnwrap(ChatCompactPhotoUpdateItem.makePhotoUpdate(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
                _ = item.makeSize(460, oldWidth: 0)
                let pill = try XCTUnwrap(item.pill).layoutSize.height
                XCTAssertEqual(item.height, pill + (item.isBubbled ? 0 : 12) + 200 + (item.isBubbled ? 9 : 6), accuracy: 0.5)
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                XCTAssertEqual(card.kind, .photoUpdate)
                let layers = card.groups.flatMap(\.layers)
                XCTAssertTrue(layers.contains(where: { if case let .imageSource(name, frame) = $0 { return name.contains("photoupdate") && frame.size == CGSize(width: 200, height: 200) }; return false }))
                XCTAssertFalse(layers.contains(where: { if case .fill = $0 { return true }; return false }), "the thumbnail has no card behind it")
                XCTAssertEqual(item.cardFrame(rowWidth: 460).minY, 6 + pill + (item.isBubbled ? 0 : 6), accuracy: 0.5)
            }
        }
    }

    func testAWallpaperBeingUploadedShowsTheProgressRingInsteadOfTheButton() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let item = try XCTUnwrap(actionRow(.setChatWallpaper(wallpaper: .color(0x336699), forBoth: false), incoming: false, in: context).item)
            func summary() throws -> (radial: Int, texts: [String], regions: [String]) {
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                let layers = card.groups.flatMap(\.layers)
                var radial = 0
                var texts: [String] = []
                for layer in layers {
                    switch layer {
                    case .radial: radial += 1
                    case let .text(layout, _): texts.append(layout.attributedString.string)
                    default: break
                    }
                }
                return (radial, texts, card.regions.map(\.name))
            }
            var idle = try summary()
            XCTAssertEqual(idle.radial, 0)
            XCTAssertTrue(idle.texts.contains(ChatUI.L.chatService.updateBackground))
            let height = item.height
            item.setUploadProgress(0.4)
            idle = try summary()
            XCTAssertEqual(idle.radial, 1)
            XCTAssertFalse(idle.texts.contains(ChatUI.L.chatService.updateBackground))
            XCTAssertTrue(idle.texts.contains(where: { $0.contains("40") }))
            XCTAssertTrue(idle.regions.contains(ChatCompactActionCardItem.cancelRegion))
            XCTAssertEqual(item.height, height, "the row keeps its height")
            item.setUploadProgress(0.405)
            let shown = item.uploadProgress
            item.setUploadProgress(0.409)
            XCTAssertEqual(item.uploadProgress, 0.409, "the value is kept")
            XCTAssertNotEqual(shown, item.uploadProgress)
            item.setUploadProgress(nil)
            XCTAssertEqual(try summary().radial, 0)
        }
    }

    func testASuggestedVideoPhotoAddsAPlayingVideoLayerOverItsStillPicture() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let video = TelegramMediaImage.VideoRepresentation(dimensions: PixelDimensions(width: 640, height: 640), resource: LocalFileMediaResource(fileId: 9_820_002), startTimestamp: 1)
            let image = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 9_820_003),
                                           representations: suggestedPhoto().representations, videoRepresentations: [video], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let moving = try XCTUnwrap(actionRow(.suggestedProfilePhoto(image: image), incoming: true, in: context).item)
            let still = try XCTUnwrap(actionRow(.suggestedProfilePhoto(image: suggestedPhoto()), incoming: true, in: context).item)
            XCTAssertTrue(moving.hasVideoPicture)
            XCTAssertFalse(still.hasVideoPicture)
            let card = try XCTUnwrap(moving.drawnCard(width: 460))
            XCTAssertEqual(card.media.count, 1)
            XCTAssertEqual(card.media[0].frame.size, CGSize(width: 100, height: 100))
            XCTAssertTrue(card.groups.flatMap(\.layers).contains(where: { if case .imageSource = $0 { return true }; return false }), "the still picture stays under the video")
            XCTAssertEqual(try XCTUnwrap(still.drawnCard(width: 460)).media.count, 0)
            XCTAssertNotNil(ChatLoomDrawnCard.mediaContent(token: card.media[0].token, item: moving, size: NSSize(width: 100, height: 100)))
            XCTAssertNil(ChatLoomDrawnCard.mediaContent(token: "action.video.1", item: still, size: NSSize(width: 100, height: 100)))
        }
    }

    func testAddedToCommunityRendersAsCenteredServiceCardAndRemovedRendersAsServiceLine() throws {
        applyMacEnglishStrings()
        try withContext { context in
            let channel = TelegramChannel(
                id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(401)),
                accessHash: nil,
                title: "News",
                username: nil,
                photo: [],
                creationDate: 1_800_000_000,
                version: 0,
                participationStatus: .member,
                info: .broadcast(TelegramChannelBroadcastInfo(flags: [])),
                flags: [],
                restrictionInfo: nil,
                adminRights: nil,
                bannedRights: nil,
                defaultBannedRights: nil,
                usernames: [],
                storiesHidden: nil,
                nameColor: nil,
                backgroundEmojiId: nil,
                profileColor: nil,
                profileBackgroundEmojiId: nil,
                emojiStatus: nil,
                approximateBoostLevel: nil,
                subscriptionUntilDate: nil,
                verificationIconFileId: nil,
                sendPaidMessageStars: nil,
                linkedMonoforumId: nil
            )
            let community = TelegramCommunity(
                id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(402)),
                accessHash: nil,
                title: "My Community",
                photo: [],
                creationDate: 1_800_000_000,
                participationStatus: .member,
                flags: [],
                collapsedInDialogs: nil,
                adminRights: nil,
                defaultBannedRights: nil
            )
            var peers = SimpleDictionary<PeerId, Peer>()
            peers[channel.id] = channel
            peers[community.id] = community
            let added = Message(
                stableId: 10, stableVersion: 0,
                id: MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 10),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                timestamp: 1_800_000_000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: channel, text: "", attributes: [],
                media: [TelegramMediaAction(action: .communityChanged(communityId: community.id))],
                peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
            )
            let entry = ChatHistoryEntry.MessageEntry(added, added.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let interaction = ChatInteraction(chatLocation: .peer(channel.id), context: context, mode: .history)
            let item = try XCTUnwrap(ChatCompactActionCardItem.makeAction(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme))
            _ = item.makeSize(460, oldWidth: 0)
            let card = try XCTUnwrap(item.drawnCard(width: 460))
            XCTAssertEqual(card.kind, .community)
            XCTAssertEqual(item.buttonText.attributedString.string, ChatUI.L.alert.view)
            let layers = card.groups.flatMap(\.layers)
            XCTAssertTrue(layers.contains(where: { if case let .imageSource(name, frame) = $0 { return name.contains("community_\(community.id.toInt64())") && frame.size == CGSize(width: 80, height: 80) }; return false }))

            let removed = Message(
                stableId: 11, stableVersion: 0,
                id: MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 11),
                globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil,
                timestamp: 1_800_000_001, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [],
                forwardInfo: nil, author: channel, text: "", attributes: [],
                media: [TelegramMediaAction(action: .communityChanged(communityId: nil))],
                peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:]
            )
            let removedEntry = ChatHistoryEntry.MessageEntry(removed, removed.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            XCTAssertNil(ChatCompactActionCardItem.makeAction(CGSize(width: 460, height: 0), entry: removedEntry, interaction: interaction, presentation: theme))
            XCTAssertTrue(ChatLoomHistoryServiceItem.handles(removedEntry))
        }
    }
}
