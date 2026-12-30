import ChatCore; import Foundation
import HostedRows
import Localization
import TelegramCore
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testViewOnceExpiredSelfDestructingAndStoryMentionRouting() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let me = user(context.peerId, name: "Me")
            let once: [EngineMessage.Attribute] = [AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)]
            let clear: [EngineMessage.Attribute] = [AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)]
            let voice = localTestFile(1, mime: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: Data(repeating: 3, count: 63))])
            let round = localTestFile(2, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let music = localTestFile(3, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
            let video = localTestFile(4, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])

            func entry(_ media: EngineRawMedia, _ attrs: [EngineMessage.Attribute] = []) -> ChatHistoryEntry {
                bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [media], attributes: attrs))
            }
            XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: entry(voice, once), interaction: interaction, presentation: theme))
            XCTAssertNotNil(ChatCompactMediaAudioItem.make(size, entry: entry(round, once), interaction: interaction, presentation: theme))
            XCTAssertNil(ChatCompactMediaAudioItem.make(size, entry: entry(music, once), interaction: interaction, presentation: theme))
            XCTAssertNotNil(ChatCompactAttachmentItem.make(size, entry: entry(voice), interaction: interaction, presentation: theme))

            let viewOnce = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [round], attributes: once)
            let plainRound = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [round])
            XCTAssertTrue(ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(viewOnce) && !ChatLoomDrawnAudioLive.hasRoundVideoSpoiler(plainRound))
            XCTAssertEqual(ChatLoomDrawnAudio.roundPlayerSource(viewOnce) { "player:1" }, "")
            XCTAssertEqual(ChatLoomDrawnAudio.roundPlayerSource(plainRound) { "player:1" }, "player:1")
            XCTAssertTrue(!ChatLoomDrawnAudioLive.mountsRoundPlayer(viewOnce) && ChatLoomDrawnAudioLive.mountsRoundPlayer(plainRound))

            let expiredCases: [(EngineRawMedia, [EngineMessage.Attribute], Bool, String)] = [
                (TelegramMediaExpiredContent(data: .image), [], true, "Expired photo"),
                (TelegramMediaExpiredContent(data: .file), [], true, "Expired video"),
                (TelegramMediaExpiredContent(data: .voiceMessage), [], true, "voice message has expired"),
                (TelegramMediaExpiredContent(data: .videoMessage), [], false, "video message has expired"),
                (localTestPhoto(1), clear, true, "Recipient sent you a self-destructing photo. Please view it on your mobile."),
                (localTestPhoto(2), clear, false, "Me sent a self-destructing photo."),
                (video, clear, true, "Recipient sent you a self-destructing video. Please view it on your mobile device."),
                (video, clear, false, "Me sent a self-destructing video.")
            ]
            for (index, (media, attrs, incoming, expected)) in expiredCases.enumerated() {
                let e = bubbleTestEntry(bubbleMessage(id: Int32(index + 1), flags: incoming ? [.Incoming] : [], peer: peer, author: incoming ? peer : me, media: [media], attributes: attrs))
                XCTAssertEqual((prepareRows([e], interaction: interaction).first as? ChatLoomHistoryServiceItem)?.accessibilityLabel, expected)
            }
            let groupLike = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), name: "Group")
            for e in [entry(round, clear), bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: groupLike, author: peer, media: [localTestPhoto(6)], attributes: clear)), entry(localTestPhoto(7))] {
                XCTAssertNil(ChatLoomHistoryServiceItem.make(size, entry: e, interaction: interaction, presentation: theme, anyAction: true))
            }

            let storyId = EngineStoryId(peerId: peer.id, id: 5)
            func storyMsg(mention: Bool, incoming: Bool, expired: Bool) -> EngineRawMessage {
                makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], author: incoming ? peer : nil,
                                    media: [TelegramMediaStory(storyId: storyId, isMention: mention)], peers: EngineSimpleDictionary([peer.id: peer]), associatedStories: expired ? [storyId: EngineCodableEntry(data: Data())] : [:])
            }
            let (inS, outS, expIn, expOut) = (storyMsg(mention: true, incoming: true, expired: false), storyMsg(mention: true, incoming: false, expired: false), storyMsg(mention: true, incoming: true, expired: true), storyMsg(mention: true, incoming: false, expired: true))
            XCTAssertEqual(ChatCompactServiceTexts.storyMention(EngineMessage(inS), isIncoming: true, isLoading: false), "Recipient mentioned you in a story")
            XCTAssertEqual(ChatCompactServiceTexts.storyMention(EngineMessage(outS), isIncoming: false, isLoading: false), "You mentioned Recipient in a story")
            XCTAssertEqual(ChatCompactServiceTexts.storyMention(EngineMessage(expIn), isIncoming: true, isLoading: false), "The story you were mentioned in\nis no longer available")
            XCTAssertEqual(ChatCompactServiceTexts.storyMention(EngineMessage(expOut), isIncoming: false, isLoading: false), "The story where you mentioned Recipient\n is no longer available")
            XCTAssertEqual(ChatCompactServiceTexts.storyMention(EngineMessage(expIn), isIncoming: true, isLoading: true), "Recipient mentioned you in a story")
            XCTAssertNil(ChatLoomHistoryServiceItem.make(size, entry: bubbleTestEntry(storyMsg(mention: false, incoming: true, expired: false), isRead: false), interaction: interaction, presentation: theme, anyAction: true))
            for m in [inS, outS, expIn, expOut] {
                XCTAssertNotNil(ChatLoomHistoryServiceItem.make(size, entry: bubbleTestEntry(m, isRead: false), interaction: interaction, presentation: theme, anyAction: true))
            }
        }
    }

    func testEveryActionWithAServiceTextStandsInTheServiceRow() throws {
        applyMacEnglishStrings()
        try cardContext { context, friend, direct in
            let group = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(403)), title: "Crew", info: .group(.init(flags: [])))
            let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, mode: .history)
            var joined: [Int64] = []
            interaction.joinGroupCall = { call, _ in joined.append(call.id) }
            func rows(_ action: TelegramMediaActionType, privateChat: Bool = false) -> [HostedRowItem] {
                let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: privateChat ? friend.id : group.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: privateChat ? context.timestamp : 2_100_000_000, flags: [.Incoming], author: friend, media: [TelegramMediaAction(action: action)], peers: EngineSimpleDictionary([group.id: group, friend.id: friend]))
                let entry = ChatHistoryEntry.MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(recommendedChannels: RecommendedChannels(channels: [.init(peer: EnginePeer(group), subscribers: 5)], count: 1, isHidden: false))))
                let chat = privateChat ? direct : interaction
                return prepareRows([entry], interaction: chat) + [ChatLoomHistoryItems.message(CGSize(width: 460, height: 0), entry: entry, interaction: chat, presentation: theme)]
            }
            let lines: [(TelegramMediaActionType, String, [String])] = [
                (.groupPhoneCall(callId: 5, accessHash: 6, scheduleDate: nil, duration: nil), "Recipient started a video chat", ["Recipient", "video chat"]),
                (.groupPhoneCall(callId: 6, accessHash: 6, scheduleDate: nil, duration: 120), "Recipient ended the video chat (2 minutes)", ["Recipient"]),
                (.inviteToGroupPhoneCall(callId: 7, accessHash: 8, peerIds: [context.peerId]), "Recipient invited you to the video chat", ["Recipient", "video chat"]),
                (.paidMessagesPriceEdited(stars: 10, broadcastMessagesAllowed: false), "Recipient changed price to 10 Stars per message", ["Recipient"]),
                (.paidMessagesRefunded(count: 2, stars: 10), "Recipient refunded you 10 Stars", ["Recipient"]),
                (.noPaidMessagesTokenUsed, "Crew used your link to message you for free", ["Crew"]),
                (.copyProtectionRequest(hasExpired: true, previousValue: false, newValue: true), "Sharing request has expired", []),
                (.starGiftPurchaseOfferDeclined(gift: .unique(makeChatTestUniqueGift(localTestFile(1, mime: "application/x-tgsticker", attributes: []))), amount: CurrencyAmount(amount: StarsAmount(value: 10, nanos: 0), currency: .stars), hasExpired: true), "Crew didn't respond to your offer for Plush Pepe #1234 - your 10 Stars have been refunded.", []),
                (.walletTonConnectRequest(flags: 0, sessionId: 9, expires: 0, topic: nil, traceId: nil, dappName: "Shop"), "Wallet request from Shop", []),
                (.joinedChannel, "You joined the channel", []),
                (.groupPhoneCall(callId: 8, accessHash: 6, scheduleDate: 2_100_000_000, duration: nil), "Recipient scheduled a video chat for \(stringForMediumDate(timestamp: 2_100_000_000))", ["Recipient", "video chat"]),
                (.suggestedProfilePhoto(image: nil), "Recipient suggests this photo for your Telegram profile", ["Recipient"])
            ]
            for (action, text, links) in lines {
                for row in rows(action) {
                    let spans = (row as? ChatLoomHistoryServiceItem)?.serviceText.spans
                    XCTAssertEqual(spans?.string, text)
                    XCTAssertEqual(spans.map { spans in spans.links.sorted { $0.range.location < $1.range.location }.map { (spans.string as NSString).substring(with: $0.range) } }, links, text)
                    spans?.links.forEach { if case let .callback(_, open, _)? = $0.value as? inAppLink { open("") } }
                }
            }
            XCTAssertEqual(joined, [5, 5, 7, 7, 8, 8])
            XCTAssertTrue(rows(.phoneCall(callId: 1, discardReason: .busy, duration: nil, isVideo: false)).allSatisfy { $0 is ChatCompactCardItem })
            let request = TelegramMediaActionType.copyProtectionRequest(hasExpired: false, previousValue: false, newValue: true)
            XCTAssertTrue(rows(request, privateChat: true).allSatisfy { $0 is ChatCompactActionCardItem })
            XCTAssertTrue(rows(request).allSatisfy { $0 is ChatLoomHistoryServiceItem })
            XCTAssertTrue(rows(.photoUpdated(image: localTestPhoto(8))).first is ChatCompactPhotoUpdateItem)
        }
    }

    func testWebPSearchHighlightBigEmojiAccessibilityAndTranscriptionRouting() throws {
        applyMacEnglishStrings()
        try cardContext { _, peer, interaction in
            let limit: Int64 = 512 * 1024
            let stickerAttr = TelegramMediaFileAttribute.Sticker(displayText: "", packReference: nil, maskData: nil)
            let dimsAttr = TelegramMediaFileAttribute.ImageSize(size: PixelDimensions(width: 512, height: 256))
            for (bytes, attrs, pending, expectsSticker) in [(limit + 1, [dimsAttr, stickerAttr], false, false), (limit + 1, [dimsAttr, stickerAttr], true, false), (limit, [dimsAttr, stickerAttr], false, true), (2048, [stickerAttr], false, true), (2048, [], false, false)] {
                let file = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: pending ? Namespaces.Media.LocalFile : Namespaces.Media.CloudFile, id: 7), resource: LocalFileReferenceMediaResource(localFilePath: "picture.webp", randomId: 7, size: bytes), mimeType: "image/webp", size: pending ? nil : bytes, attributes: attrs + [.FileName(fileName: "picture.webp")])
                let msg = bubbleMessage(namespace: pending ? Namespaces.Message.Local : Namespaces.Message.Cloud, flags: pending ? [.Unsent] : [], peer: peer, author: peer, media: [file])
                for render: ChatItemRenderType in [.bubble, .list] {
                    let row = try XCTUnwrap(prepareRows([.MessageEntry(msg, msg.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: interaction, width: 460).first)
                    if expectsSticker { XCTAssertEqual(try XCTUnwrap(row as? ChatCompactStickerItem).staticSticker?.fileId, file.fileId) } else {
                        let att = try XCTUnwrap(row as? ChatCompactAttachmentItem)
                        XCTAssertTrue(att.audioRow(width: 460, live: nil)?.kind == .file && att.accessibilityLabel == "picture.webp" && att.file.fileId == file.fileId)
                    }
                }
            }

            let doc = localTestFile(41, mime: "application/pdf", attributes: [.FileName(fileName: "report.pdf")])
            let captioned = bubbleMessage(id: 8, flags: [.Incoming], peer: peer, author: peer, media: [doc]).withUpdatedText("the quarterly report")
            let additional = MessageEntryAdditionalData(highlightFoundText: .init(query: "quarterly", isMessage: true))
            XCTAssertTrue(ChatCompactChrome.admitsLog(additional, interaction: interaction))
            XCTAssertNotNil(ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: .MessageEntry(captioned, captioned.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, additional)), interaction: interaction, presentation: theme))
            let caption = ChatCompactCaption.Text(spans: ChatTextSpans("the quarterly report", color: theme.colors.text, font: .normal(.text)))
            XCTAssertEqual(ChatCompactCaption.decorations(caption, presentation: theme, incoming: true, bubbled: true, interactions: TextViewInteractions(), searchQuery: "quarterly")?.highlight?.range, NSRange(location: 4, length: 9))
            XCTAssertNil(ChatCompactCaption.decorations(caption, presentation: theme, incoming: true, bubbled: true, interactions: TextViewInteractions()))

            for text in ["😀 😀", "😀\n😀", "😀"] {
                XCTAssertNotNil(ChatCompactStickerItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(bubbleMessage(id: 9, flags: [.Incoming], peer: peer, author: peer, media: []).withUpdatedText(text)), interaction: interaction, presentation: theme))
            }

            let pdf = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 61), resource: LocalFileMediaResource(fileId: 61), mimeType: "application/pdf", size: 4096, attributes: [.FileName(fileName: "report.pdf")])
            let voice = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 62), resource: LocalFileReferenceMediaResource(localFilePath: "/unused/voice", randomId: 62), mimeType: "audio/ogg", size: 4096, attributes: [.Audio(isVoice: true, duration: 50, title: nil, performer: nil, waveform: Data(repeating: 37, count: 48))])
            let forwards: [(EngineMessage.ForwardInfo?, String?)] = [(nil, nil), (.init(author: peer, source: nil, sourceMessageId: nil, date: 1_799_000_000, authorSignature: nil, psaType: nil, flags: []), "Recipient"), (.init(author: nil, source: nil, sourceMessageId: nil, date: 1_799_000_000, authorSignature: "Signed", psaType: nil, flags: []), "Signed"), (.init(author: nil, source: nil, sourceMessageId: nil, date: 1_799_000_000, authorSignature: nil, psaType: nil, flags: []), nil)]
            for (file, name) in [(pdf, "report.pdf"), (voice, translate(key: "AudioController.voiceMessage", []))] {
                for (index, (forward, from)) in forwards.enumerated() {
                    let msg = bubbleMessage(id: Int32(70 + index), flags: [.Incoming], peer: peer, author: peer, media: [file], forwardInfo: forward)
                    for render: ChatItemRenderType in [.bubble, .list] {
                        guard let item = ChatCompactAttachmentItem.make(CGSize(width: 460, height: 0), entry: .MessageEntry(msg, msg.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()), interaction: interaction, presentation: theme) else { continue }
                        XCTAssertEqual(item.accessibilityLabel, from.map { translate(key: "VoiceOver.Chat.ForwardedFrom", [$0]) + ". " + name } ?? name)
                    }
                }
            }

            let id = EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1)
            var state = ChatControllerState()
            state.transribe[id] = .loading
            state.setLocalVoiceTranscription(preferred: false, enabled: false)
            XCTAssertEqual(state.transribe[id], .loading)
            state.setLocalVoiceTranscription(preferred: true, enabled: true)
            XCTAssertTrue(state.useLocalVoiceTranscription && state.transribe.isEmpty)
            state.localVoiceTranscriptions[id] = .loading("voice")
            state.setLocalVoiceTranscription(preferred: false, enabled: false)
            XCTAssertTrue(!state.prefersLocalVoiceTranscription && !state.useLocalVoiceTranscription && state.localVoiceTranscriptions.isEmpty)

            let stored = try XCTUnwrap(EngineCodableEntry(LocalVoiceTranscript(resourceId: "voice", text: "On device", words: [])))
            let derivedMsg = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [], attributes: [DerivedDataMessageAttribute(data: [LocalVoiceTranscript.derivedDataKey(resourceId: "voice"): stored])])
            XCTAssertTrue(LocalVoiceTranscript.canOpenOnDevice(in: derivedMsg, resourceId: "voice", preferred: true, enabled: false))
            XCTAssertFalse(LocalVoiceTranscript.canOpenOnDevice(in: derivedMsg, resourceId: "voice", preferred: false, enabled: false))
            XCTAssertFalse(LocalVoiceTranscript.canOpenOnDevice(in: derivedMsg, resourceId: "replaced-voice", preferred: true, enabled: false))

            let round = localTestFile(7, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let rMsg = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [round])
            let size = CGSize(width: 460, height: 0)
            func tEntry(_ ts: TranscribeAudioState?) -> ChatHistoryEntry { .MessageEntry(rMsg, rMsg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(transribeState: ts))) }
            XCTAssertTrue(ChatCompactMediaAudioItem.make(size, entry: tEntry(nil), interaction: interaction, presentation: theme) != nil && ChatCompactAttachmentItem.make(size, entry: tEntry(nil), interaction: interaction, presentation: theme) == nil)
            for ts in [TranscribeAudioState.loading, .revealed(true), .revealed(false)] {
                XCTAssertNil(ChatCompactMediaAudioItem.make(size, entry: tEntry(ts), interaction: interaction, presentation: theme))
                let row = try XCTUnwrap(ChatCompactAttachmentItem.make(size, entry: tEntry(ts), interaction: interaction, presentation: theme))
                XCTAssertTrue(row.kind == .voice && row.parameters.voice?.waveform != nil && row.height > 0)
            }
            XCTAssertNil(ChatCompactAttachmentItem.make(size, entry: tEntry(.collapsed(true)), interaction: interaction, presentation: theme))

            func pendingMsg(_ pending: Bool?) -> EngineRawMessage {
                bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [], attributes: pending.map { [AudioTranscriptionMessageAttribute(id: 1, text: "", isPending: $0, didRate: false, error: nil)] } ?? [])
            }
            XCTAssertTrue(!ChatCompactMediaAudioItem.roundTranscriptionPending(pendingMsg(true), state: nil) && !ChatCompactMediaAudioItem.roundTranscriptionPending(pendingMsg(nil), state: .collapsed(true)) && ChatCompactMediaAudioItem.roundTranscriptionPending(pendingMsg(true), state: .collapsed(true)) && !ChatCompactMediaAudioItem.roundTranscriptionPending(pendingMsg(false), state: .collapsed(true)) && ChatCompactMediaAudioItem.roundTranscriptionPending(pendingMsg(nil), state: .loading))
        }
    }
}
