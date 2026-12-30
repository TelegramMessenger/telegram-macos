import ChatCore
import ChatModeTypes
import HostedRows
import TelegramCore
@testable import ChatUI

final class ChatCompactForwardPhotoTests: ChatUITestCase {
    private let chatId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let authorId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2))

    func testAnImportedMessageHasItsAuthorAndNoForwardHeader() {
        let info = EngineMessage.ForwardInfo(author: nil, source: nil, sourceMessageId: nil, date: 900, authorSignature: "Ada", psaType: nil, flags: [.isImported])
        let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chatId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1, forwardInfo: info)
        XCTAssertTrue(ChatCompactForward.supports(message) && ChatCompactChrome.showsForward(message, accountPeerId: authorId) == false)
        XCTAssertEqual(message.chatPeer(authorId)?.displayTitle, "Ada")
    }

    func testForwardHeaderPhotoSlotAttachmentAndCardChrome() throws {
        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: chatId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1,
                                      peers: EngineSimpleDictionary([chatId: makeChatTestUser(id: chatId, firstName: "Chat"), authorId: makeChatTestUser(id: authorId, firstName: "Mike")]))
        func makeHeader(withPhoto: Bool) throws -> ChatCompactForward.Header {
            let s = "Forwarded from:## Mike"
            let ph = (s as NSString).range(of: "##")
            let text = ChatTextSpans(s, color: .black, font: .systemFont(ofSize: 11), styles: [(ph, .clear, nil, nil)])
            return try XCTUnwrap(ChatCompactForward.measure(.init(text: text, photo: withPhoto ? (makeChatTestUser(id: authorId, firstName: "Mike"), ph) : nil, hasLink: true), blockWidth: 250))
        }
        let (withPhoto, withoutPhoto) = (try makeHeader(withPhoto: true), try makeHeader(withPhoto: false))
        let offset = try XCTUnwrap(withPhoto.photoOffset)
        XCTAssertTrue(offset.x > 0 && withoutPhoto.photoOffset == nil)

        let bubble = CGRect(x: 0, y: 0, width: 300, height: 80)
        var rowChrome = ChatLoomDrawnRowChrome()
        withPhoto.append(message: msg, authorHeight: nil, bubble: bubble, rowHeight: 80, incoming: true, suffix: "cf", to: &rowChrome)
        let avatar = try XCTUnwrap(rowChrome.avatars.first)
        let textOrigin = withPhoto.origin(authorHeight: nil, bubble: bubble, incoming: true)
        XCTAssertTrue(rowChrome.avatars.count == 1 && avatar.frame.size == CGSize(width: 14, height: 14) && avatar.peer.id == authorId)
        XCTAssertTrue(rowChrome.regions.contains { $0.0 == .forwardPhoto && $0.1 == avatar.frame } && rowChrome.regions.contains { $0.0 == .forwardName } && rowChrome.families.contains(.avatars))
        XCTAssertTrue(avatar.frame.minX > textOrigin.x && avatar.frame.maxX < textOrigin.x + withPhoto.text.layoutSize.width)

        var emptyRowChrome = ChatLoomDrawnRowChrome()
        withoutPhoto.append(message: msg, authorHeight: nil, bubble: bubble, rowHeight: 80, incoming: true, suffix: "cf", to: &emptyRowChrome)
        XCTAssertTrue(emptyRowChrome.avatars.isEmpty && !emptyRowChrome.families.contains(.avatars))

        func makeDrawnChrome() throws -> ChatLoomDrawnChrome {
            .init(rowItem: nil, rowContext: nil, backdrop: try XCTUnwrap(ChatLoomBubbleBackdrop.list(width: 300, height: 80)),
                  content: CGRect(x: 10, y: 10, width: 200, height: 40), stamp: CGRect(x: 250, y: 60, width: 40, height: 14),
                  time: nil, state: nil, read: nil, fillMode: ChatLoomTextBubble.stretchFill, families: [])
        }
        var cardChrome = try makeDrawnChrome()
        cardChrome.addForward(withPhoto, message: msg, account: nil, author: nil, bubble: bubble, incoming: true, suffix: "f")
        let cardAvatar = try XCTUnwrap(cardChrome.rowChrome?.avatars.first)
        XCTAssertTrue(cardAvatar.frame.size == CGSize(width: 14, height: 14) && cardAvatar.frame.origin == textOrigin.offsetBy(dx: offset.x, dy: offset.y).toScreenPixel)
        XCTAssertTrue(cardChrome.extras.regions.contains { $0.0 == .forwardPhoto && $0.1 == cardAvatar.frame } && cardChrome.extras.regions.contains { $0.0 == .forwardName })
        XCTAssertTrue(cardChrome.extras.parts.count == 1 && cardChrome.heads.count == 1 && cardChrome.families.isSuperset(of: [.avatars, .headers]))

        var noPhotoChrome = try makeDrawnChrome()
        noPhotoChrome.addForward(withoutPhoto, message: msg, account: nil, author: nil, bubble: bubble, incoming: true, suffix: "f")
        XCTAssertTrue(noPhotoChrome.rowChrome == nil && !noPhotoChrome.families.contains(.avatars))
    }
}

extension ChatHistoryMediaModeTests {
    private func assertStickerAdmitted(_ rows: [HostedRowItem], key: Int, ext: String, fileId: Int64? = nil, expectBox: Bool = true, expectedAuthor: String? = nil, label: String) throws {
        let row = try XCTUnwrap(rows.compactMap { $0 as? ChatCompactStickerItem }.first, label)
        let drawing = row.drawnSticker(textOffset: 0)
        XCTAssertTrue(!drawing.content.isEmpty && row.height > 100, label)
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        scope.rowItem = { $0 == key ? row : nil }
        let token = NSObject()
        scope.begin(token, key: key, revision: 1, palette: LoomTheme.light.identity, candidate: .sticker(drawing))
        defer { scope.end(token) }
        guard let registered = scope.registration(for: key), case let .record(record) = registered.value else { return XCTFail("Sticker admission failed: \(label)") }
        XCTAssertTrue(record["sticker"] == .bool(true) && registered.regions.first { $0.region == .media }?.frame == drawing.content, label)
        if ext == "webp" {
            guard case let .record(cell) = record["still"], let name = cell["s"]?.asString else { return XCTFail("Missing static sticker: \(label)") }
            if let fileId { XCTAssertTrue(name.contains("sticker.\(fileId)."), label) }
            XCTAssertTrue((cell["w"]?.asDouble ?? 0) > 0 && (cell["h"]?.asDouble ?? 0) > 0, label)
        } else {
            guard case let .record(cell) = record["media"]?.asList?.first else { return XCTFail("Missing animated sticker: \(label)") }
            XCTAssertTrue(cell["s"] == .string("\(ChatLoomDrawnSticker.mediaSourcePrefix)\(key)") && (cell["w"]?.asDouble ?? 0) > 0 && (cell["h"]?.asDouble ?? 0) > 0, label)
        }
        if expectBox { XCTAssertFalse(record["boxes"]?.asList?.isEmpty ?? true, label) }
        if let expectedAuthor {
            let header = try XCTUnwrap(registered.texts.first { $0.role == .forward }, label).layout.value.string
            let range = (header as NSString).range(of: expectedAuthor)
            XCTAssertTrue(header.hasPrefix("Forwarded from:") && range.location != NSNotFound && registered.links.values.contains { $0.range == range }, label)
        }
    }

    func testForwardedStickersMusicAndRoundVideosRenderAndAdmit() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            let me = user(context.peerId, name: "Me")
            let alice = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Alice")
            let bot = makeChatTestUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), firstName: "Stickers", username: "Stickers", botInfo: .init(flags: [], inlinePlaceholder: nil), flags: [.isVerified])
            let channel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9)), title: "News", info: .broadcast(.init(flags: [])))
            let scamChannel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(20)), title: "Flagged", info: .broadcast(.init(flags: [])), flags: [.isScam])
            let profileChannel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(21)), title: "Profile", info: .broadcast(.init(flags: [.messagesShouldHaveProfiles])))
            let privateChannel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(14)), title: "Private", participationStatus: .left, info: .broadcast(.init(flags: [])))
            func stickerFile(_ id: Int64, _ ext: String, _ mime: String) -> TelegramMediaFile {
                localTestFile(id, mime: mime, attributes: [.FileName(fileName: "sticker.\(ext)"), .Sticker(displayText: "😀", packReference: nil, maskData: nil), .ImageSize(size: PixelDimensions(width: 512, height: 512))])
            }

            let userFwd = EngineMessage.ForwardInfo(author: alice, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
            let postFwd = EngineMessage.ForwardInfo(author: alice, source: channel, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
            let ownFwd = EngineMessage.ForwardInfo(author: channel, source: channel, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
            let size = CGSize(width: 460, height: 0)

            let stickerRow = try XCTUnwrap(ChatCompactStickerItem.make(size, entry: bubbleTestEntry(bubbleMessage(id: 3, flags: [.Incoming], peer: peer, author: peer, media: [stickerFile(11, "webp", "image/webp")], forwardInfo: userFwd)), interaction: interaction, presentation: theme))
            _ = stickerRow.makeSize(460, oldWidth: 0)
            let accessory = try XCTUnwrap(stickerRow.bubbleForward).text.value
            XCTAssertTrue(stickerRow.bubbleForward?.photoOffset != nil && accessory.string.contains("Alice") && accessory.color(at: 0) == theme.colors.grayText)

            let music = localTestFile(12, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
            XCTAssertNil(try XCTUnwrap(ChatCompactMediaAudioItem.make(size, entry: bubbleTestEntry(bubbleMessage(id: 4, flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: userFwd)), interaction: interaction, presentation: theme)).forwardHeader)
            XCTAssertTrue(ChatCompactForward.showsMusicForward(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: ownFwd)))
            XCTAssertFalse(ChatCompactForward.showsMusicForward(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [music], forwardInfo: postFwd)))

            let savedInt = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
            let channelInt = ChatInteraction(chatLocation: .peer(profileChannel.id), context: context, mode: .history)
            for (index, (ext, mime)) in [("tgs", "application/x-tgsticker"), ("webm", "video/webm"), ("webp", "image/webp")].enumerated() {
                let fileId = Int64(index + 11)
                let sticker = stickerFile(fileId, ext, mime)
                for (author, source, signature) in [(bot as EngineRawPeer, nil as TelegramChannel?, nil as String?), (alice, nil, nil), (channel, channel, nil), (channel, channel, "Editor")] {
                    func fwdMsg(_ id: Int32, text: String = "", media: [EngineRawMedia] = []) -> EngineRawMessage {
                        let fwd = EngineMessage.ForwardInfo(author: author, source: source, sourceMessageId: source.map { EngineMessage.Id(peerId: $0.id, namespace: Namespaces.Message.Cloud, id: id) }, date: 1_700_000_000, authorSignature: signature, psaType: nil, flags: [])
                        return bubbleMessage(id: id, flags: [.Incoming], peer: peer, author: peer, media: media, forwardInfo: fwd).withUpdatedText(text).withUpdatedPeers(EngineSimpleDictionary([peer.id: peer, author.id: author]))
                    }
                    let sMsg = fwdMsg(2, media: [sticker])
                    for grouped in [false, true] {
                        let entries: [ChatHistoryEntry] = grouped ? [
                            .MessageEntry(fwdMsg(1, text: "#1"), fwdMsg(1).index, true, .bubble, .Short(rank: nil, rankType: .none, header: .normal), .ShortHeader, .init()),
                            .MessageEntry(sMsg, sMsg.index, true, .bubble, .Short(rank: nil, rankType: .none, header: .short), .Inside, .init()),
                            .MessageEntry(fwdMsg(3, text: "#2"), fwdMsg(3).index, true, .bubble, .Full(rank: nil, rankType: .none, header: .short), .ShortHeader, .init())
                        ] : [.MessageEntry(sMsg, sMsg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), .ShortHeader, .init())]
                        let rows = prepareRows(entries, interaction: interaction, width: 460)
                        XCTAssertEqual(rows.compactMap { ($0 as? ChatCompactTextItem)?.message?.id.id }.sorted(), grouped ? [1, 3] : [])
                        try assertStickerAdmitted(rows, key: Int(sMsg.stableId), ext: ext, fileId: fileId, expectedAuthor: author.displayTitle, label: "\(author.displayTitle) .\(ext) g=\(grouped)")
                    }
                }

                let sourcePost = EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 55)
                let chanFwd = EngineMessage.ForwardInfo(author: channel, source: channel, sourceMessageId: sourcePost, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
                let savedMsg = makeChatTestMessage(stableId: UInt32(200 + index), id: EngineMessage.Id(peerId: context.peerId, namespace: Namespaces.Message.Cloud, id: Int32(200 + index)), timestamp: 1_700_000_010, forwardInfo: chanFwd, author: me, attributes: [SourceReferenceMessageAttribute(messageId: sourcePost)], media: [sticker], peers: EngineSimpleDictionary([context.peerId: me, channel.id: channel]))
                let profileMsg = makeChatTestMessage(stableId: UInt32(220 + index), id: EngineMessage.Id(peerId: profileChannel.id, namespace: Namespaces.Message.Cloud, id: Int32(220 + index)), timestamp: 1_700_000_010, flags: [.Incoming], forwardInfo: chanFwd, author: channel, attributes: [ViewCountMessageAttribute(count: 12)], media: [sticker], peers: EngineSimpleDictionary([profileChannel.id: profileChannel, channel.id: channel]))
                let narrowMsg = bubbleMessage(id: Int32(240 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: chanFwd).withUpdatedPeers(EngineSimpleDictionary([peer.id: peer, channel.id: channel]))
                let srcOnlyMsg = bubbleMessage(id: Int32(260 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: .init(author: nil, source: channel, sourceMessageId: sourcePost, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])).withUpdatedPeers(EngineSimpleDictionary([peer.id: peer, channel.id: channel]))
                let scamMsg = bubbleMessage(id: Int32(280 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: .init(author: scamChannel, source: scamChannel, sourceMessageId: EngineMessage.Id(peerId: scamChannel.id, namespace: Namespaces.Message.Cloud, id: 12), date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])).withUpdatedPeers(EngineSimpleDictionary([peer.id: peer, scamChannel.id: scamChannel]))
                let privMsg = bubbleMessage(id: Int32(300 + index), flags: [.Incoming], peer: peer, author: peer, media: [sticker], forwardInfo: .init(author: privateChannel, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])).withUpdatedPeers(EngineSimpleDictionary([peer.id: peer, privateChannel.id: privateChannel]))
                for (msg, chatInt, w, render, expectBox, tag) in [(savedMsg, savedInt, CGFloat(460), ChatItemRenderType.bubble, true, "Saved"), (profileMsg, channelInt, 460, .bubble, true, "Profile"), (narrowMsg, interaction, 280, .bubble, false, "Narrow"), (narrowMsg, interaction, 460, .list, false, "List"), (srcOnlyMsg, interaction, 460, .bubble, true, "SrcOnly"), (scamMsg, interaction, 460, .bubble, true, "Scam"), (privMsg, interaction, 460, .bubble, true, "Private")] {
                    let rows = prepareRows([.MessageEntry(msg, msg.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), .ShortHeader, .init())], interaction: chatInt, width: w)
                    try assertStickerAdmitted(rows, key: Int(msg.stableId), ext: ext, expectBox: expectBox, label: "\(tag) .\(ext)")
                    if tag == "Saved" {
                        XCTAssertNotNil((rows.first as? ChatCompactMediaChromeRow)?.drawnMediaChrome.share, "arrow to the original .\(ext)")
                    }
                    if tag == "Private" { XCTAssertEqual((rows.compactMap { $0 as? ChatCompactStickerItem }.first)?.bubbleForward?.source.photo?.peer.id, privateChannel.id) }
                }
            }

            let round = localTestFile(13, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            for incoming in [true, false] {
                let msg = bubbleMessage(id: incoming ? 5 : 6, flags: incoming ? [.Incoming] : [], peer: peer, author: incoming ? peer : me, media: [round], forwardInfo: userFwd)
                let row = try XCTUnwrap(prepareRows([bubbleTestEntry(msg, isRead: false)], interaction: interaction, width: 460).first as? ChatCompactMediaAudioItem)
                for width: CGFloat in [460, 420] {
                    _ = row.makeSize(width, oldWidth: 460)
                    let drawn = try XCTUnwrap(row.audioRow(width: width, live: nil))
                    let scope = ChatLoomDrawnRows(textOffset: 0)
                    guard case let .registered(reg) = drawn.admit(key: Int(msg.stableId), prefix: "round", palette: LoomTheme.light.identity, registry: scope.registry, images: ChatLoomBubbleImages(limit: 64), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20) else { return XCTFail("Round admission failed") }
                    let header = try XCTUnwrap(reg.texts.first { $0.role == .forward })
                    let name = try XCTUnwrap(reg.regions.first { $0.region == .forwardName }?.frame)
                    let photo = try XCTUnwrap(reg.regions.first { $0.region == .forwardPhoto }?.frame)
                    XCTAssertTrue(drawn.kind == .round && header.layout.value.string == "Forwarded from:## Alice" && drawn.chrome?.avatars.first { $0.frame == photo }?.peer.id == alice.id)
                    XCTAssertTrue(reg.links["round.c.cf#0"]?.range == (header.layout.value.string as NSString).range(of: "Alice") && name.contains(header.frame) && name.contains(photo))
                    XCTAssertTrue(CGRect(x: 0, y: 0, width: width, height: row.height).contains(name) && (incoming ? name.minX >= drawn.content.maxX : name.maxX <= drawn.content.minX))
                }
            }
        }
    }
}
