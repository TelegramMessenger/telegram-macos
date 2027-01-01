import InAppSettings
import PlatformServices
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramMedia
@testable import ChatUI

private final class PlayingContext: MediaModeTestContext, SharedAudioPlayer {
    var audio: APController?
    var inlineAudioController: Signal<APController?, NoError> { .single(audio) }
    func getAudioPlayer() -> APController? { audio }
    func show(_ controller: APController, attachVisible _: ((APController) -> Void)?) { audio = controller }
    func endInlinePlayer(animated _: Bool) {}
}

extension ChatHistoryMediaModeTests {
    func testAScreenReaderPressDoesWhatTheRoundButtonDoes() throws {
        let status = ValuePromise<EngineMediaResourceStatus>(.Local), base = try sharedCardAccount(), chat = try resizeConversation(id: 9_500, title: "Press")
        var done: [String] = []
        AppActions.register(.galleryOpen) { _, _ in done.append("open") }
        defer { AppActions.unregister(.galleryOpen) }
        let context = PlayingContext(account: base.account, accountManager: base.accountManager)
        context.fetchManager = ModelFiles(status: status.get(), load: { done.append("fetch") }, cancel: { done.append("cancel") })
        let interaction = ChatInteraction(chatLocation: .peer(chat.groupId), context: context, mode: .history), size = CGSize(width: 460, height: 900)
        interaction.inlineAudioPlayer = { context.audio = $0; done.append("play") }
        interaction.withToggledSelectedMessage = { interaction.update($0) }
        let window = UITestBootstrap.window(size: size, deferred: false)
        context.playbackWindow = window
        let (model, host) = try UITestBootstrap.historyHost(context, in: window, size: size)
        defer { window.close() }
        let audio = { (voice: Bool) in TelegramMediaFileAttribute.Audio(isVoice: voice, duration: 5, title: "Song", performer: nil, waveform: nil) }
        let media = [("open", localTestFile(9_501, mime: "application/pdf", attributes: [.FileName(fileName: "Notes.pdf")])),
                     ("play", localTestFile(9_502, mime: "audio/ogg", attributes: [audio(true)])), ("play", localTestFile(9_503, mime: "audio/mpeg", attributes: [audio(false)])),
                     ("play", localTestFile(9_504, mime: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 320, height: 320), flags: .instantRoundVideo, preloadSize: nil, coverTime: nil, videoCodec: nil)]))]
        let sent = media.enumerated().map { chat.message(Int32(9_501 + $0), incoming: true, media: [$1.1]) }
        let rows = prepareRows(sent.map { bubbleTestEntry($0) }, interaction: interaction)
        _ = context.engine.messages.debugApplySampleUpdates {
            $0.addMessages(sent.map { EngineTestStoreMessage(id: .Id($0.id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: $0.timestamp, flags: [.Incoming], tags: [.music, .voiceOrInstantVideo], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: $0.media) }, location: .UpperHistoryBlock)
            $0.closeHistoryRange(peerId: chat.groupId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
        }.start()
        model.merge(with: ChatHistoryTransition(deleted: [], inserted: Array(rows.enumerated()), updated: [], state: .down(false)))
        host.list.root.updateNow()
        for (row, (local, _)) in zip(rows.reversed(), media) {
            for (state, expected) in [(EngineMediaResourceStatus.Remote(progress: 0), "fetch"), (.Fetching(isActive: true, progress: 0.5), "cancel"), (.Paused(progress: 0.5), "cancel"), (.Local, local)] {
                status.set(state)
                done = []
                XCTAssertTrue(row.accessibilityPerformPress())
                XCTAssertEqual(done, [expected], "\(row) \(state)")
            }
            guard local == "play" else { continue }
            let player = try XCTUnwrap(context.audio), deadline = Date(timeIntervalSinceNow: 20)
            while player.currentSong == nil, Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
            done = []
            XCTAssertTrue(row.accessibilityPerformPress() && done.isEmpty && context.audio === player, "\(row) play or pause")
        }
        interaction.update { $0.withSelectionState() }
        done = []
        XCTAssertTrue(rows.allSatisfy { $0.accessibilityPerformPress() } && done.isEmpty)
        XCTAssertEqual(interaction.presentation.selectionState?.selectedIds.count, rows.count)
    }

    func testGameMessagePreviewsEligibilityAndButtonRows() throws {
        try cardContext { context, peer, interaction in
            installPreviewHooks()
            let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.CloudImage, id: 9_300_001),
                                           representations: [.init(dimensions: PixelDimensions(width: 640, height: 360), resource: LocalFileMediaResource(fileId: 9_300_001), progressiveSizes: [], immediateThumbnailData: nil)],
                                           immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let anim = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 9_300_020), resource: LocalFileMediaResource(fileId: 9_300_020), mimeType: "video/mp4", size: 2048,
                                             attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 400, height: 300), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let imgGame = TelegramMediaGame(gameId: 9_300_010, accessHash: 1, name: "labgame", title: "Lab Game", description: "Tap bars", image: photo, file: nil)
            let bareGame = TelegramMediaGame(gameId: 9_300_011, accessHash: 1, name: "labgame", title: "Lab Game", description: "Tap bars", image: nil, file: nil)
            let animGame = TelegramMediaGame(gameId: 9_300_012, accessHash: 1, name: "animgame", title: "Anim Game", description: "Animated", image: nil, file: anim)

            func gameMsg(_ game: TelegramMediaGame, text: String = "", action: ReplyMarkupButtonAction = .callback(requiresPassword: false, data: EngineMemoryBuffer())) -> EngineRawMessage {
                let play = ReplyMarkupMessageAttribute(rows: [.init(buttons: [.init(title: "Play", titleWhenForwarded: nil, action: action, style: nil)])], flags: [.inline], placeholder: nil)
                return makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                           flags: [.Incoming], author: peer, text: text, attributes: [play], media: [game], peers: EngineSimpleDictionary([peer.id: peer]))
            }
            guard case let .content(content)? = ChatCompactTextEntry.webpage(gameMsg(imgGame), allowsPreview: true) else { return XCTFail("game has preview") }
            XCTAssertTrue(content.websiteName == "Lab Game" && content.title == nil && content.text == "Tap bars" && content.image != nil)
            guard case .ignored? = ChatCompactTextEntry.webpage(gameMsg(imgGame), allowsPreview: false) else { return XCTFail("preview ignored when off") }

            for (game, text) in [(imgGame, ""), (bareGame, ""), (imgGame, "Lab Game"), (bareGame, "Lab Game")] {
                let msg = gameMsg(game, text: text)
                XCTAssertTrue(ChatCompactTextEntry.eligible(bubbleTestEntry(msg, isRead: false), interaction: interaction, context: context))
                guard case let .content(c)? = ChatCompactTextEntry.webpage(msg, allowsPreview: true) else { return XCTFail("missing preview") }
                XCTAssertNotNil(ChatWebpagePreview(c, message: msg).kind)
            }
            for game in [imgGame, bareGame, animGame] {
                for action in [ReplyMarkupButtonAction.callback(requiresPassword: false, data: EngineMemoryBuffer()), .openWebApp] {
                    let item = try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: bubbleTestEntry(gameMsg(game, action: action), isRead: false), interaction: interaction, presentation: theme, channelCommentButton: nil))
                    _ = item.makeSize(460, oldWidth: 0)
                    let preview = try XCTUnwrap(item.webpageLayout)
                    XCTAssertTrue(item.markup != nil && item.height > 0 && item.body == nil)
                    XCTAssertEqual(item.geometry?.contentSize.height, preview.size.height + ChatCompactRowGeometry.webpageInset)
                }
            }
        }
    }

    func testSlotMachineDecodingAndDiceStickerRows() throws {
        let decodeCases: [(Int32?, [SlotMachineValue.ReelValue], [Int]?, Bool, Bool)] = [
            (nil, [.rolling, .rolling, .rolling], [8, 14, 20], false, false), (1, [.bar, .bar, .bar], [5, 11, 17], true, false),
            (22, [.berries, .berries, .berries], [6, 12, 18], true, false), (43, [.lemon, .lemon, .lemon], nil, true, false),
            (64, [.sevenWin, .sevenWin, .sevenWin], [3, 9, 15], true, true), (2, [.berries, .bar, .bar], nil, false, false)
        ]
        for (raw, reels, pack, jackpot, is777) in decodeCases {
            let v = SlotMachineValue(rawValue: raw)
            XCTAssertEqual([v.left, v.center, v.right], reels)
            if let pack { XCTAssertEqual(v.packIndex, pack) }
            XCTAssertTrue(v.jackpot == jackpot && v.is777 == is777)
        }
        XCTAssertEqual(Set((1 ... 64).map { SlotMachineValue(rawValue: Int32($0)) }).count, 64)

        try cardContext { _, peer, interaction in
            func diceMsg(_ emoji: String, _ value: Int32?) -> EngineRawMessage {
                makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, media: [TelegramMediaDice(emoji: emoji, value: value)], peers: EngineSimpleDictionary([peer.id: peer]))
            }
            for value in [nil, 1, 64] as [Int32?] {
                let item = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(diceMsg(slotsEmoji, value), isRead: false), interaction: interaction, presentation: theme))
                _ = item.makeSize(460, oldWidth: 0)
                XCTAssertTrue(ChatLoomDrawnStickerPlayer.kind(of: item.media) == .slots && item.drawnStickerPlays && item.staticSticker == nil && item.geometry.content.size == CGSize(width: 128, height: 128))
            }
            let dice = diceMsg("\u{1F3B2}", 3)
            let diceItem = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(dice, isRead: false), interaction: interaction, presentation: theme))
            XCTAssertTrue(ChatLoomDrawnStickerPlayer.kind(of: diceItem.media) == .dice && diceItem.drawnStickerPlays)
            XCTAssertEqual(ChatLoomDrawnDicePlay(message: dice, played: false), .end(animated: true))
            XCTAssertEqual(ChatLoomDrawnDicePlay(message: dice, played: true), .end(animated: false))
            XCTAssertEqual(ChatLoomDrawnDicePlay(message: diceMsg("\u{1F3B2}", 0), played: false), .idle)
            XCTAssertEqual(ChatLoomDrawnDicePlay.side(3), "3\u{20E3}")
            XCTAssertEqual(ChatLoomDrawnDicePlay.side(nil), diceIdle)
        }
    }

    final class StickerSource: FrameSourceProviding {
        weak var token: FrameSourceRegistration?
        func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
            let next = FrameSourceRegistration(key: descriptor.contentId, onRelease: {})
            token = next
            return next
        }
        func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?) {}
        func open(_ key: String) {}
        func close(_ key: String) {}
        func attach(_ sink: FrameSourceSink?) {}
        func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32) {}
    }

    func testDrawnStickerPlaysOnceWithLoopingSwitchedOff() throws {
        try cardContext { context, peer, interaction in
            let source = StickerSource(), previous = FrameSource.shared
            FrameSource.install(source)
            defer { FrameSource.install(previous) }
            defer { context.autoplayMedia = .defaultSettings }
            let file = localTestFile(9_300_041, mime: "application/x-tgsticker", attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .FileName(fileName: "sticker.tgs")])
            let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: peer, media: [file], peers: EngineSimpleDictionary([peer.id: peer]))
            let rows = ChatLoomDrawnRows(textOffset: 0, options: .init(families: .all))
            _ = rows.inlineEmoji.attach(context: context, fallback: nil)
            let item = try XCTUnwrap(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(message, isRead: false), interaction: interaction, presentation: theme))
            _ = item.makeSize(460, oldWidth: 0)
            rows.rowItem = { _ in item }
            for loops in [true, false] {
                context.autoplayMedia = AutoplayMediaPreferences.defaultSettings.with(\.loopAnimatedStickers, loops)
                let expected = "frames:emoji/9300041:" + (loops ? "loop" : "once:end=last") + ":rate=30"
                let sticker = ChatLoomDrawnElement.sticker("rt", file, CGRect(x: 0, y: 0, width: 80, height: 50))
                XCTAssertEqual(sticker.frame, CGRect(x: 15, y: 0, width: 50, height: 50))
                rows.images.beginScope()
                let preview = ChatLoomDrawnElement.values([sticker, sticker], names: [String]()[...], key: 7, images: rows.images)
                XCTAssertEqual(preview.asList?.compactMap { value -> String? in
                    guard case let .record(fields) = value else { return nil }
                    return fields["n"]?.asString
                }, [expected, expected])
                XCTAssertEqual(rows.images.frameRegistrations.count, 1)
                _ = rows.images.endScope()
                XCTAssertNil(source.token)
                let lifetime = NSObject()
                rows.begin(lifetime, key: 7, revision: 1, palette: LoomTheme.light.identity, candidate: .sticker(item.drawnSticker(textOffset: 0)))
                guard case let .record(row) = rows.registration(for: 7)?.value, case let .record(media) = row["media"]?.asList?.first else { return XCTFail("Missing page sticker") }
                XCTAssertEqual(media["s"]?.asString, expected)
                XCTAssertNotNil(source.token)
                rows.end(lifetime)
                XCTAssertNil(source.token)
                var card = ChatLoomDrawnCard(kind: .gift, families: .serviceCards)
                card.add(.media("gift.sticker.3", CGRect(x: 0, y: 0, width: 80, height: 50), file: file))
                rows.begin(lifetime, key: 8, revision: 1, palette: LoomTheme.light.identity, candidate: .card(card))
                guard case let .record(cardRow) = rows.registration(for: 8)?.value, case let .record(group) = cardRow["groups"]?.asList?.first,
                      case let .record(cardMedia) = group["layers"]?.asList?.first else { return XCTFail("Missing gift sticker") }
                XCTAssertEqual(cardMedia["s"]?.asString, expected)
                rows.end(lifetime)
            }
        }
    }

    func testMusicAndFileAlbumsKeepCaptionsRepliesAndHitTesting() throws {
        try cardContext { _, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let target = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [])
            func groupMsg(_ id: Int32, info: EngineMessage.GroupInfo, media: EngineRawMedia, text: String, reply: Bool = false) -> EngineRawMessage {
                let attrs: [EngineMessage.Attribute] = reply ? [ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)] : []
                return makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), groupingKey: Int64(info.stableId), groupInfo: info,
                                           timestamp: 1_800_000_000, flags: [.Incoming], author: peer, text: text, attributes: attrs, media: [media], peers: EngineSimpleDictionary([peer.id: peer]),
                                           associatedMessages: reply ? EngineSimpleDictionary([target.id: target]) : EngineSimpleDictionary(), associatedMessageIds: reply ? [target.id] : [])
            }
            func grouped(_ msgs: [EngineRawMessage], info: EngineMessage.GroupInfo, render: ChatItemRenderType) -> ChatHistoryEntry {
                .groupedPhotos(msgs.map { .MessageEntry($0, $0.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()) }, groupInfo: info)
            }
            let (musicInfo, fileInfo) = (EngineMessage.GroupInfo(stableId: 31), EngineMessage.GroupInfo(stableId: 41))
            func musicAlbum(caption: Bool, reply: Bool, render: ChatItemRenderType) -> ChatHistoryEntry {
                let m0 = groupMsg(20, info: musicInfo, media: localTestFile(20, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track 20", performer: "Band", waveform: nil), .FileName(fileName: "t20.mp3")]), text: "", reply: reply)
                let m1 = groupMsg(21, info: musicInfo, media: localTestFile(21, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track 21", performer: "Band", waveform: nil), .FileName(fileName: "t21.mp3")]), text: caption ? "Album caption" : "")
                return grouped([m0, m1], info: musicInfo, render: render)
            }
            func fileAlbum(_ texts: [String], _ render: ChatItemRenderType) -> ChatHistoryEntry {
                grouped(texts.enumerated().map { idx, text in groupMsg(Int32(30 + idx), info: fileInfo, media: localTestFile(Int64(30 + idx), mime: "application/pdf", attributes: [.FileName(fileName: "r\(idx).pdf")]), text: text) }, info: fileInfo, render: render)
            }

            for render: ChatItemRenderType in [.bubble, .list] {
                let plainM = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: musicAlbum(caption: false, reply: false, render: render), interaction: interaction, presentation: theme))
                let capM = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: musicAlbum(caption: true, reply: false, render: render), interaction: interaction, presentation: theme))
                let repM = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: musicAlbum(caption: false, reply: true, render: render), interaction: interaction, presentation: theme))
                XCTAssertTrue(plainM.captions.isEmpty && plainM.compactReply == nil && capM.captions.first?.menuText?.attributedString.string == "Album caption")
                let capFrame = try XCTUnwrap(capM.geometry.caption)
                XCTAssertTrue(capFrame.minY >= capM.geometry.media.maxY && capM.height > plainM.height && repM.compactReply != nil && repM.height > plainM.height)

                let plainF = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: fileAlbum(["", "", ""], render), interaction: interaction, presentation: theme))
                let singleF = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: fileAlbum(["", "", "Only caption"], render), interaction: interaction, presentation: theme))
                XCTAssertTrue(plainF.captions.isEmpty && singleF.captions.count == 1 && !singleF.inlineCaptions)
                XCTAssertTrue(singleF.menuCaption(for: nil) === singleF.captions.first?.menuText && singleF.menuCaption(for: singleF.messages[2]) === singleF.captions.first?.menuText && singleF.menuCaption(for: singleF.messages[0]) == nil)
                XCTAssertGreaterThanOrEqual(try XCTUnwrap(singleF.geometry.caption).minY, singleF.geometry.media.maxY - 0.5)

                let twoF = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: fileAlbum(["First", "", "Third"], render), interaction: interaction, presentation: theme))
                XCTAssertTrue(twoF.captions.count == 2 && twoF.inlineCaptions && twoF.geometry.caption == nil && twoF.trackFrames.count == 3 && twoF.captionFrames.count == 2)
                XCTAssertTrue(twoF.menuCaption(for: twoF.messages[0]) === twoF.captions[0].menuText && twoF.menuCaption(for: twoF.messages[1]) == nil && twoF.menuCaption(for: twoF.messages[2]) === twoF.captions[1].menuText)
                XCTAssertTrue(twoF.captionFrames[0].minY >= twoF.trackFrames[0].maxY - 0.5 && twoF.captionFrames[0].maxY <= twoF.trackFrames[1].minY + 0.5 && twoF.captionFrames[1].minY >= twoF.trackFrames[2].maxY - 0.5)
                XCTAssertEqual(twoF.message(at: CGPoint(x: twoF.geometry.media.minX + 5, y: twoF.geometry.media.minY + twoF.trackFrames[2].midY))?.id, twoF.messages[2].id)
            }
            let first = try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: fileAlbum(["a", "", ""], .bubble), interaction: interaction, presentation: theme))
            XCTAssertEqual(ChatLoomRefusedRows.version(first), first.messages.reduce(0) { $0 &* 31 &+ Int($1.stableVersion) &+ Int(truncatingIfNeeded: $1.id.id) })
        }
    }

    func testMediaStickerAlbumLocationAndAttachmentRowsShowReactions() throws {
        try cardContext { context, peer, interaction in
            context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
            let size = CGSize(width: 460, height: 0)
            let reactionAttrs: [EngineMessage.Attribute] = [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])]
            let author = user(context.peerId, name: "Me")
            let target = bubbleMessage(id: 5, flags: [.Incoming], peer: peer, author: peer, media: [])
            let dims = PixelDimensions(width: 512, height: 288)
            let sticker = localTestFile(11, mime: "video/webm", attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: dims), .Video(duration: 2, size: dims, flags: [], preloadSize: nil, coverTime: nil, videoCodec: "vp9")])
            let replyAttr = ReplyMessageAttribute(messageId: target.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)
            func stickerRow(_ reacted: Bool) throws -> ChatCompactStickerItem {
                let msg = makeChatTestMessage(stableId: 6, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 6), timestamp: 1_800_000_000, author: author,
                                              attributes: [replyAttr] + (reacted ? reactionAttrs : []), media: [sticker], peers: EngineSimpleDictionary([peer.id: peer, author.id: author]),
                                              associatedMessages: EngineSimpleDictionary([target.id: target]), associatedMessageIds: [target.id])
                let item = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: bubbleTestEntry(msg), interaction: interaction, presentation: theme))
                _ = item.makeSize(460, oldWidth: 0)
                return item
            }
            let (plainSticker, reactedSticker) = (try stickerRow(false), try stickerRow(true))
            let sFrame = try XCTUnwrap(reactedSticker.reactionsFrame)
            XCTAssertTrue((try XCTUnwrap(reactedSticker.compactReply).model.isSideAccessory) && !reactedSticker.isIncoming)
            XCTAssertEqual(reactedSticker.geometry.stamp, plainSticker.geometry.stamp)
            XCTAssertTrue(reactedSticker.geometry.stamp.maxY <= sFrame.minY && sFrame.maxY <= reactedSticker.height)

            let music = localTestFile(1, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
            let round = localTestFile(2, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            for (media, isRound) in [(music as EngineRawMedia, false), (round as EngineRawMedia, true)] {
                for render: ChatItemRenderType in [.bubble, .list] {
                    let base = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media]), render), interaction: interaction, presentation: theme))
                    let row = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: reactionAttrs), render), interaction: interaction, presentation: theme))
                    let frame = try XCTUnwrap(row.reactionsFrame)
                    XCTAssertTrue(base.reactionsLayout == nil && frame.size == row.reactionsLayout?.size && frame.minY >= row.geometry.media.maxY && frame.maxY <= row.height + 0.5 && row.height > base.height)
                    XCTAssertEqual(frame.minY - (isRound && render == .bubble ? row.geometry.bubble.maxY : row.geometry.media.maxY), (isRound && render == .bubble) ? 4 : ChatCompactRowGeometry.reactionsInset, accuracy: 0.5)
                }
            }

            for (title, performer) in [("Track", nil), (nil, "Band"), (nil, nil)] as [(String?, String?)] {
                let song = localTestFile(1, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: title, performer: performer, waveform: nil)])
                let row = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [song])), interaction: interaction, presentation: theme))
                XCTAssertGreaterThan(try XCTUnwrap(row.parameters as? ChatMediaMusicLayoutParameters).nameLayout.layoutSize.width, 0)
            }

            let info = EngineMessage.GroupInfo(stableId: 9)
            func album(_ reacted: Bool) -> ChatHistoryEntry {
                let msgs = [20, 21].map { id in
                    let f = localTestFile(Int64(id) + 10, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "T\(id)", performer: "B", waveform: nil), .FileName(fileName: "t\(id).mp3")])
                    return makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: Int32(id)), groupingKey: Int64(info.stableId), groupInfo: info,
                                               timestamp: 1_800_000_000, flags: [.Incoming], author: peer, attributes: (reacted && id == 20) ? reactionAttrs : [], media: [f], peers: EngineSimpleDictionary([peer.id: peer]))
                }
                return .groupedPhotos(msgs.map { bubbleTestEntry($0) }, groupInfo: info)
            }
            let (plainAlbum, reactedAlbum) = (try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(false), interaction: interaction, presentation: theme)),
                                              try XCTUnwrap(ChatCompactGroupedAudioItem.make(size, entry: album(true), interaction: interaction, presentation: theme)))
            let reactedFrame = try XCTUnwrap(reactedAlbum.reactionsFrame)
            XCTAssertTrue(plainAlbum.reactionsLayout == nil && reactedFrame.minY >= reactedAlbum.geometry.media.maxY && reactedAlbum.height > plainAlbum.height)

            let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
            let venue = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: MapVenue(title: "Cafe", address: "1 St", provider: nil, id: nil, type: nil))
            for media in [map, venue] {
                let base = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media])), interaction: interaction, presentation: theme))
                let row = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: reactionAttrs)), interaction: interaction, presentation: theme))
                _ = base.makeSize(460, oldWidth: 0); _ = row.makeSize(460, oldWidth: 0)
                let frame = try XCTUnwrap(row.reactionsFrame)
                XCTAssertTrue(base.reactionsLayout == nil && frame.minY >= row.geometry.content.maxY && frame.maxY <= row.height + 0.5 && row.height > base.height)
            }

            let voice = localTestFile(3, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
            let doc = localTestFile(4, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
            for media in [voice as EngineRawMedia, doc, localTestFile(5, mime: "application/pdf", attributes: [.FileName(fileName: "")])] {
                let base = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media]), .list), interaction: interaction, presentation: theme))
                let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: reactionAttrs), .list), interaction: interaction, presentation: theme))
                XCTAssertGreaterThan(row.height, base.height)
            }
        }
    }

    func testRoundVideoMonoforumLeadingInsetMatchesCombinedForumGeometry() throws {
        try cardContext { context, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let round = localTestFile(2, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let me = user(context.peerId, name: "Me")
            func entry(_ message: EngineRawMessage, _ render: ChatItemRenderType, _ monoforum: MonoforumUIState?) -> ChatHistoryEntry {
                .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil,
                              .init(nil, .init(monoforumState: monoforum)))
            }
            func row(incoming: Bool, render: ChatItemRenderType, monoforum: MonoforumUIState?) throws -> ChatCompactMediaAudioItem {
                let message = bubbleMessage(id: incoming ? 1 : 2, flags: incoming ? [.Incoming] : [], peer: peer, author: incoming ? peer : me, media: [round])
                let item = try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: entry(message, render, monoforum), interaction: interaction, presentation: theme))
                _ = item.makeSize(size.width, oldWidth: 0)
                return item
            }
            let inset = ChatCompactRowGeometry.monoforumLeadingInset(vertical: true, isIncoming: true, isList: false)
            XCTAssertEqual(inset, 89)
            let base = try row(incoming: true, render: .bubble, monoforum: nil)
            let vertical = try row(incoming: true, render: .bubble, monoforum: .vertical)
            XCTAssertEqual(vertical.geometry.media.minX - base.geometry.media.minX, inset, accuracy: 0.5)
            XCTAssertEqual(vertical.leftInset - base.leftInset, inset, accuracy: 0.5)
            XCTAssertGreaterThanOrEqual(vertical.geometry.media.minX, ChatCompactRowGeometry.leftInset + inset)
            let horizontal = try row(incoming: true, render: .bubble, monoforum: .horizontal)
            XCTAssertEqual(horizontal.geometry.media.minX, base.geometry.media.minX, accuracy: 0.5)
            XCTAssertEqual(horizontal.leftInset, base.leftInset, accuracy: 0.5)
            let outgoingBase = try row(incoming: false, render: .bubble, monoforum: nil)
            let outgoingVertical = try row(incoming: false, render: .bubble, monoforum: .vertical)
            XCTAssertEqual(outgoingVertical.geometry.media.minX, outgoingBase.geometry.media.minX, accuracy: 0.5)
            XCTAssertEqual(outgoingVertical.leftInset, outgoingBase.leftInset, accuracy: 0.5)
            let listBase = try row(incoming: true, render: .list, monoforum: nil)
            let listVertical = try row(incoming: true, render: .list, monoforum: .vertical)
            XCTAssertEqual(listVertical.geometry.media.minX - listBase.geometry.media.minX, inset, accuracy: 0.5)
            XCTAssertEqual(listVertical.leftInset - listBase.leftInset, inset, accuracy: 0.5)
        }
    }

    func testGroupedAudioStaysClearOfTheTopicColumn() throws {
        try cardContext { context, peer, interaction in
            let me = user(context.peerId, name: "Me")
            let info = EngineMessage.GroupInfo(stableId: 9)
            func album(incoming: Bool, _ render: ChatItemRenderType, _ state: MonoforumUIState?) throws -> ChatCompactGroupedAudioItem {
                let author = incoming ? peer : me
                var peers: [EnginePeer.Id: EngineRawPeer] = [peer.id: peer]; peers[author.id] = author
                let entries = [Int32(20), 21].map { id -> ChatHistoryEntry in
                    let track = localTestFile(Int64(id), mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
                    let message = makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: id), groupingKey: Int64(info.stableId), groupInfo: info,
                                                      timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], author: author, media: [track], peers: EngineSimpleDictionary(peers))
                    return .MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(monoforumState: state)))
                }
                return try XCTUnwrap(ChatCompactGroupedAudioItem.make(CGSize(width: 700, height: 0), entry: .groupedPhotos(entries, groupInfo: info), interaction: interaction, presentation: theme))
            }
            for (incoming, inset) in [(true, CGFloat(89)), (false, 0)] {
                let base = try album(incoming: incoming, .bubble, nil)
                let vertical = try album(incoming: incoming, .bubble, .vertical)
                let horizontal = try album(incoming: incoming, .bubble, .horizontal)
                XCTAssertEqual(vertical.leftInset - base.leftInset, inset)
                XCTAssertEqual(horizontal.leftInset, base.leftInset)
                for width in [CGFloat(700), 640] {
                    for item in [base, vertical, horizontal] { _ = item.makeSize(width, oldWidth: 0) }
                    XCTAssertEqual(vertical.geometry.media.minX - base.geometry.media.minX, inset, accuracy: 0.5)
                    XCTAssertEqual(horizontal.geometry.media.minX, base.geometry.media.minX, accuracy: 0.5)
                }
            }
        }
    }
}
