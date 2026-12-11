import AppKit
import ChatHistoryModel
import ChatModeTypes
import LoomCore
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func broadcastChannel(_ id: Int64, title: String) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: title, username: nil, photo: [],
                        creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
                        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    func testForwardedStickersAndMusicUseTheReleaseForwardHeader() throws {
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Sender")
        let author = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
        let channel = broadcastChannel(9, title: "News")
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let size = CGSize(width: 460, height: 0)
        func entry(_ message: Message) -> ChatHistoryEntry {
            .MessageEntry(message, message.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 11), partialReference: nil, resource: LocalFileMediaResource(fileId: 11),
                                        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 2048,
                                        attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))],
                                        alternativeRepresentations: [])
        let music = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 12), partialReference: nil, resource: LocalFileMediaResource(fileId: 12),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 4096,
                                      attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")],
                                      alternativeRepresentations: [])
        let user = MessageForwardInfo(author: author, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
        let post = MessageForwardInfo(author: author, source: channel, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])

        func stickerRow(_ info: MessageForwardInfo) throws -> ChatCompactStickerItem {
            let message = bubbleMessage(id: 3, flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: info)
            return try XCTUnwrap(ChatCompactStickerItem.make(size, entry: entry(message), interaction: interaction, presentation: theme))
        }
        let byUser = try stickerRow(user)
        _ = byUser.makeSize(460, oldWidth: 0)
        XCTAssertNotNil(byUser.bubbleForwardPhoto, "an author photo precedes the name")
        XCTAssertTrue(try XCTUnwrap(byUser.bubbleForward).attributedString.string.contains("Alice"))
        let accessory = try XCTUnwrap(byUser.bubbleForward).attributedString
        XCTAssertEqual(accessory.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, theme.colors.grayText, "a row without a bubble draws the header in the gray text colour")
        func musicRow(_ info: MessageForwardInfo) throws -> ChatCompactMediaAudioItem {
            let message = bubbleMessage(id: 4, flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: info)
            return try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message), interaction: interaction, presentation: theme))
        }
        XCTAssertNil(try musicRow(user).forwardHeader, "release shows no bubble forward header for music forwarded from a user")
        let own = MessageForwardInfo(author: channel, source: channel, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
        XCTAssertTrue(ChatCompactForward.showsMusicForward(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: own)))
        XCTAssertFalse(ChatCompactForward.showsMusicForward(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: post)))
    }

    func testForwardedStickersRegisterMediaAndHeaderInGroupedAndStandaloneRows() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
            func entry(_ message: Message, type: ChatItemType, forward: ForwardItemType) -> ChatHistoryEntry {
                .MessageEntry(message, message.index, true, .bubble, type, forward, .init())
            }
            let bot = TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), accessHash: nil,
                                   firstName: "Stickers", lastName: nil, username: "Stickers", phone: nil, photo: [],
                                   botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [.isVerified],
                                   emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                                   profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            let person = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
            let channel = broadcastChannel(9, title: "News")
            let origins: [(author: Peer, source: TelegramChannel?, signature: String?)] = [
                (bot, nil, nil), (person, nil, nil), (channel, channel, nil), (channel, channel, "Editor")
            ]
            let formats = [("tgs", "application/x-tgsticker"), ("webm", "video/webm"), ("webp", "image/webp")]
            let width: CGFloat = 460
            for (index, (ext, mimeType)) in formats.enumerated() {
                let fileId = Int64(index + 11)
                let dimensions = PixelDimensions(width: 512, height: 512)
                let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: fileId), partialReference: nil,
                                                resource: LocalFileMediaResource(fileId: fileId), previewRepresentations: [], videoThumbnails: [],
                                                immediateThumbnailData: nil, mimeType: mimeType, size: 2048,
                                                attributes: [.FileName(fileName: "sticker.\(ext)"), .Sticker(displayText: "😀", packReference: nil, maskData: nil),
                                                             .ImageSize(size: dimensions)], alternativeRepresentations: [])
                for (author, source, signature) in origins {
                    func forwardedMessage(_ id: Int32, text: String, media: [Media]) -> Message {
                        let forward = MessageForwardInfo(author: author, source: source,
                                                         sourceMessageId: source.map { MessageId(peerId: $0.id, namespace: Namespaces.Message.Cloud, id: id) },
                                                         date: 1_700_000_000, authorSignature: signature, psaType: nil, flags: [])
                        return bubbleMessage(id: id, flags: [.Incoming], peer: peer, author: peer, media: media, forwardInfo: forward)
                            .withUpdatedText(text)
                            .withUpdatedPeers(SimpleDictionary([peer.id: peer, author.id: author]))
                    }
                    let stickerMessage = forwardedMessage(2, text: "", media: [sticker])
                    XCTAssertEqual(stickerMessage.forwardInfo?.authorTitle, author.displayTitle)
                    for grouped in [false, true] {
                        let label = "\(author.displayTitle) \(signature ?? "") .\(ext), grouped: \(grouped)"
                        let entries: [ChatHistoryEntry]
                        if grouped {
                            let first = forwardedMessage(1, text: "#1\nToday: 4\nYesterday: 14", media: [])
                            let last = forwardedMessage(3, text: "#2\nToday: 6\nYesterday: 6", media: [])
                            entries = [
                                entry(first, type: .Short(rank: nil, rankType: .none, header: .normal), forward: .ShortHeader),
                                entry(stickerMessage, type: .Short(rank: nil, rankType: .none, header: .short), forward: .Inside),
                                entry(last, type: .Full(rank: nil, rankType: .none, header: .short), forward: .ShortHeader)
                            ]
                        } else {
                            entries = [entry(stickerMessage, type: .Full(rank: nil, rankType: .none, header: .normal), forward: .ShortHeader)]
                        }
                        let rows = prepareRows(entries, interaction: interaction, width: width)
                        XCTAssertEqual(rows.compactMap { ($0 as? ChatCompactTextItem)?.message?.id.id }.sorted(), grouped ? [1, 3] : [], label)
                        let row = try XCTUnwrap(rows.compactMap { $0 as? ChatCompactStickerItem }.first, label)
                        let drawing = row.drawnSticker(textOffset: 0)
                        XCTAssertEqual(drawing.kind, .sticker, label)
                        XCTAssertFalse(drawing.content.isEmpty, label)
                        let key = Int(stickerMessage.stableId)
                        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
                        scope.rowItem = { $0 == key ? row : nil }
                        let token = NSObject()
                        scope.begin(token, key: key, revision: 1, palette: LoomTheme.light.identity, candidate: .sticker(drawing))
                        defer { scope.end(token) }
                        guard let registered = scope.registration(for: key), case let .record(record) = registered.value else {
                            XCTFail("Sticker failed Loom admission: \(label). \(scope.report)")
                            continue
                        }
                        XCTAssertEqual(record["sticker"], .bool(true), label)
                        XCTAssertEqual(registered.regions.first { $0.region == .media }?.frame, drawing.content, label)
                        if ext == "webp" {
                            guard case let .record(cell) = record["still"], let name = cell["s"]?.asString else {
                                XCTFail("Missing static sticker image: \(label)")
                                continue
                            }
                            XCTAssertTrue(name.contains("sticker.\(fileId)."), label)
                        } else {
                            guard case let .record(cell) = record["media"]?.asList?.first else {
                                XCTFail("Missing animated sticker media: \(label)")
                                continue
                            }
                            XCTAssertEqual(cell["s"], .string("\(ChatLoomDrawnSticker.mediaSourcePrefix)\(key)"), label)
                        }
                        let header = try XCTUnwrap(registered.texts.first { $0.role == .forward }, label)
                        let headerString = header.layout.attributedString.string
                        XCTAssertTrue(headerString.hasPrefix("Forwarded from:"), label)
                        let authorRange = (headerString as NSString).range(of: author.displayTitle)
                        XCTAssertNotEqual(authorRange.location, NSNotFound, label)
                        XCTAssertTrue(registered.links.values.contains { $0.range == authorRange }, label)
                        XCTAssertFalse(record["boxes"]?.asList?.isEmpty ?? true, label)
                    }
                }
            }
        }
    }

    func testChannelForwardedStickersRenderInSavedMessagesProfileChannelsAndNarrowWidths() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
            let me = user(context.peerId, name: "Me")
            let channel = broadcastChannel(19, title: "Sticker Channel")
            let scamChannel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(20)), accessHash: nil, title: "Flagged Channel", username: nil, photo: [],
                                              creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [.isScam], restrictionInfo: nil,
                                              adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                              backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                              subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            let profileChannel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(21)), accessHash: nil, title: "Profile Channel", username: nil, photo: [],
                                                 creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(.init(flags: [.messagesShouldHaveProfiles])), flags: [], restrictionInfo: nil,
                                                 adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                                 backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                                 subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            let privateChannel = TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(14)),
                                                 accessHash: nil, title: "Private Channel", username: nil, photo: [], creationDate: 0, version: 0,
                                                 participationStatus: .left, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil,
                                                 adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                                                 backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
                                                 subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
            let formats = [("webp", "image/webp"), ("tgs", "application/x-tgsticker"), ("webm", "video/webm")]

            func assertAdmitted(_ message: Message, in chatInteraction: ChatInteraction, width: CGFloat, ext: String, label: String, render: ChatItemRenderType = .bubble, expectBox: Bool = true) throws {
                let entry: ChatHistoryEntry = .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), .ShortHeader, .init())
                let rows = prepareRows([entry], interaction: chatInteraction, width: width)
                let row = try XCTUnwrap(rows.compactMap { $0 as? ChatCompactStickerItem }.first, label)
                let drawing = row.drawnSticker(textOffset: 0)
                let key = Int(message.stableId)
                let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
                scope.rowItem = { $0 == key ? row : nil }
                let token = NSObject()
                scope.begin(token, key: key, revision: 1, palette: LoomTheme.light.identity, candidate: .sticker(drawing))
                defer { scope.end(token) }
                guard let registered = scope.registration(for: key), case let .record(record) = registered.value else {
                    XCTFail("Sticker failed Loom admission: \(label). \(scope.report)")
                    return
                }
                XCTAssertEqual(record["sticker"], .bool(true), label)
                XCTAssertGreaterThan(row.height, 100, label)
                if ext == "webp" {
                    guard case let .record(cell) = record["still"] else {
                        XCTFail("Missing static sticker image: \(label)")
                        return
                    }
                    XCTAssertNotNil(cell["s"]?.asString, label)
                    XCTAssertGreaterThan(cell["w"]?.asDouble ?? 0, 0, label)
                    XCTAssertGreaterThan(cell["h"]?.asDouble ?? 0, 0, label)
                } else {
                    guard case let .record(cell) = record["media"]?.asList?.first else {
                        XCTFail("Missing animated sticker media: \(label)")
                        return
                    }
                    XCTAssertEqual(cell["s"], .string("\(ChatLoomDrawnSticker.mediaSourcePrefix)\(key)"), label)
                    XCTAssertGreaterThan(cell["w"]?.asDouble ?? 0, 0, label)
                    XCTAssertGreaterThan(cell["h"]?.asDouble ?? 0, 0, label)
                }
                if expectBox {
                    XCTAssertFalse(record["boxes"]?.asList?.isEmpty ?? true, label)
                }
            }

            let savedInteraction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
            let channelInteraction = ChatInteraction(chatLocation: .peer(profileChannel.id), context: context, mode: .history)

            for (index, (ext, mimeType)) in formats.enumerated() {
                let fileId = Int64(101 + index)
                let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: fileId), partialReference: nil,
                                                resource: LocalFileMediaResource(fileId: fileId), previewRepresentations: [], videoThumbnails: [],
                                                immediateThumbnailData: nil, mimeType: mimeType, size: 2048,
                                                attributes: [.FileName(fileName: "sticker.\(ext)"), .Sticker(displayText: "😀", packReference: nil, maskData: nil),
                                                             .ImageSize(size: PixelDimensions(width: 512, height: 512))], alternativeRepresentations: [])
                let sourcePost = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 55)
                let channelForward = MessageForwardInfo(author: channel, source: channel, sourceMessageId: sourcePost, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])

                let savedMessage = Message(stableId: UInt32(200 + index), stableVersion: 0, id: MessageId(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: Int32(200 + index)),
                                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_010, flags: [], tags: [], globalTags: [], localTags: [],
                                           customTags: [], forwardInfo: channelForward, author: me, text: "", attributes: [SourceReferenceMessageAttribute(messageId: sourcePost)],
                                           media: [sticker], peers: SimpleDictionary([context.peerId: me, channel.id: channel]), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                                           associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                try assertAdmitted(savedMessage, in: savedInteraction, width: 460, ext: ext, label: "Saved Messages .\(ext)")

                let profileChannelMessage = Message(stableId: UInt32(220 + index), stableVersion: 0, id: MessageId(peerId: profileChannel.id, namespace: Namespaces.Message.Cloud, id: Int32(220 + index)),
                                                    globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_700_000_010, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                                                    customTags: [], forwardInfo: channelForward, author: channel, text: "", attributes: [ViewCountMessageAttribute(count: 12)],
                                                    media: [sticker], peers: SimpleDictionary([profileChannel.id: profileChannel, channel.id: channel]), associatedMessages: SimpleDictionary(), associatedMessageIds: [],
                                                    associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                try assertAdmitted(profileChannelMessage, in: channelInteraction, width: 460, ext: ext, label: "Profile Channel .\(ext)")

                let narrowMessage = bubbleMessage(id: Int32(240 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: channelForward)
                    .withUpdatedPeers(SimpleDictionary([peer.id: peer, channel.id: channel]))
                try assertAdmitted(narrowMessage, in: interaction, width: 280, ext: ext, label: "Narrow width .\(ext)", expectBox: false)
                try assertAdmitted(narrowMessage, in: interaction, width: 460, ext: ext, label: "List mode .\(ext)", render: .list, expectBox: false)

                let sourceOnlyForward = MessageForwardInfo(author: nil, source: channel, sourceMessageId: sourcePost, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
                let sourceOnlyMessage = bubbleMessage(id: Int32(260 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: sourceOnlyForward)
                    .withUpdatedPeers(SimpleDictionary([peer.id: peer, channel.id: channel]))
                try assertAdmitted(sourceOnlyMessage, in: interaction, width: 460, ext: ext, label: "Source-only channel .\(ext)")

                let scamForward = MessageForwardInfo(author: scamChannel, source: scamChannel, sourceMessageId: MessageId(peerId: scamChannel.id, namespace: Namespaces.Message.Cloud, id: 12), date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
                let scamMessage = bubbleMessage(id: Int32(280 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: scamForward)
                    .withUpdatedPeers(SimpleDictionary([peer.id: peer, scamChannel.id: scamChannel]))
                try assertAdmitted(scamMessage, in: interaction, width: 460, ext: ext, label: "Scam channel .\(ext)")

                let privateForward = MessageForwardInfo(author: privateChannel, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
                let privateMessage = bubbleMessage(id: Int32(300 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: privateForward)
                    .withUpdatedPeers(SimpleDictionary([peer.id: peer, privateChannel.id: privateChannel]))
                try assertAdmitted(privateMessage, in: interaction, width: 460, ext: ext, label: "Private channel .\(ext)")
                let privateEntry: ChatHistoryEntry = .MessageEntry(privateMessage, privateMessage.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), .ShortHeader, .init())
                let privateRow = try XCTUnwrap(prepareRows([privateEntry], interaction: interaction, width: 460).compactMap { $0 as? ChatCompactStickerItem }.first)
                XCTAssertEqual(privateRow.bubbleForwardPhoto?.peer.id, privateChannel.id, "Private channel .\(ext) keeps forward avatar even without link")
            }
        }
    }

    func testForwardedRoundVideoDrawsTheUserHeaderBesideThePlayer() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in false }, peerTitle: { $0.displayTitle }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
            let alice = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
            let me = user(context.peerId, name: "Me")
            let forward = MessageForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
            let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 13), partialReference: nil, resource: LocalFileMediaResource(fileId: 13),
                                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: 4096,
                                          attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                          alternativeRepresentations: [])
            let initialWidth: CGFloat = 460
            for incoming in [true, false] {
                let message = bubbleMessage(id: incoming ? 5 : 6, flags: incoming ? [.Incoming] : [], peer: peer, author: incoming ? peer : me, media: [round], forwardInfo: forward)
                let row = try XCTUnwrap(prepareRows([cardEntry(message)], interaction: interaction, width: initialWidth).first as? ChatCompactMediaAudioItem)
                XCTAssertEqual(row.isIncoming, incoming)
                for width in [initialWidth, 420] {
                    _ = row.makeSize(width, oldWidth: initialWidth)
                    let drawn = try XCTUnwrap(row.audioRow(width: width, live: nil))
                    XCTAssertEqual(drawn.kind, .round)
                    let scope = ChatLoomDrawnRows(textOffset: 0)
                    let admission = drawn.admit(key: Int(message.stableId), prefix: "round", palette: LoomTheme.light.identity, registry: scope.registry,
                                                images: ChatLoomBubbleImages(limit: 64), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20)
                    guard case let .registered(registered) = admission else { return XCTFail("Round video failed Loom admission: \(admission)") }
                    let header = try XCTUnwrap(registered.texts.first { $0.role == .forward })
                    XCTAssertEqual(header.layout.attributedString.string, "Forwarded from:## Alice")
                    XCTAssertEqual(registered.links["round.c.cf#0"]?.range, (header.layout.attributedString.string as NSString).range(of: "Alice"))
                    let name = try XCTUnwrap(registered.regions.first { $0.region == .forwardName }?.frame)
                    let photo = try XCTUnwrap(registered.regions.first { $0.region == .forwardPhoto }?.frame)
                    XCTAssertEqual(drawn.chrome?.avatars.first { $0.frame == photo }?.peer.id, alice.id)
                    XCTAssertTrue(name.contains(header.frame))
                    XCTAssertTrue(name.contains(photo))
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: width, height: row.height).contains(name))
                    if incoming {
                        XCTAssertGreaterThanOrEqual(name.minX, drawn.content.maxX)
                    } else {
                        XCTAssertLessThanOrEqual(name.maxX, drawn.content.minX)
                    }
                }
            }
        }
    }
}
