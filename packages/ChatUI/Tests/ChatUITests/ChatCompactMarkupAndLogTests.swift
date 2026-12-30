import HostedRows
import LoomCompiler
@testable import TelegramCore
@testable import ChatUI

final class ChatCompactMarkupSupportTests: ChatUITestCase {
    private let botId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(7_857_803_525))

    func testStyledCustomEmojiMarkupAndSuggestedPostCommandExclusion() throws {
        func makeEntry(_ button: ReplyMarkupButton) -> (EngineRawMessage, ChatHistoryEntry) {
            let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: botId, namespace: Namespaces.Message.Cloud, id: 3_877_785), timestamp: 1_700_000_000,
                                          text: "Try it", attributes: [ReplyMarkupMessageAttribute(rows: [.init(buttons: [button])], flags: [.inline], placeholder: nil)])
            return (msg, .MessageEntry(msg, msg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init()))
        }
        let styled = ReplyMarkupButton(title: "Tonplay", titleWhenForwarded: nil, action: .url("https://telegram.me/tonplay/dapp"), style: .init(color: .primary, iconFileId: 5_368_324_170_671_202_286))
        let (msg, entry) = makeEntry(styled)
        XCTAssertTrue(ChatCompactChrome.markupSupported(EngineMessage(msg)))
        let rebuilt = ChatCompactChrome.markupSource(EngineMessage(msg), entry: entry, presentation: theme, isIncoming: false, isLogInteraction: false)
        XCTAssertTrue(rebuilt.supported && rebuilt.source?.rows.first?.first?.title.string == clown_space + "Tonplay")
        XCTAssertEqual(try XCTUnwrap(rebuilt.source.flatMap { ChatCompactChrome.markup($0, width: 280, scale: 2) }).rows.first?.count, 1)
        XCTAssertFalse(ChatCompactChrome.markupSupported(EngineMessage(makeEntry(.init(title: "Approve", titleWhenForwarded: nil, action: .url(SuggestedPostMessageAttribute.commandApprove), style: nil)).0)))
        let (login, row) = makeEntry(.init(title: "Log in", titleWhenForwarded: nil, action: .urlAuth(url: "https://example.com", buttonId: 1), style: nil))
        let button = ChatCompactChrome.markupSource(EngineMessage(login), entry: row, presentation: theme, isIncoming: false, isLogInteraction: false).source?.rows.first?.first
        XCTAssertTrue(try XCTUnwrap(button?.icon) === theme.chat.serviceIcon(.actionUrl, theme: theme))
    }

    func testSuggestedPostMarkupIsHiddenFromAdminLog() throws {
        try cardContext { _, author, _ in
            func id(_ value: Int64) -> EnginePeer.Id { .init(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value)) }
            let channel = makeChatTestChannel(id: id(71), title: "News", info: .broadcast(.init(flags: [])), flags: [.isCreator])
            let direct = makeChatTestChannel(id: id(72), title: "News", info: .group(.init(flags: [])), flags: [.isMonoforum], linkedMonoforumId: channel.id)
            let post = cardMessage(chat: direct, media: [], peers: [channel]).withUpdatedAuthor(author).withUpdatedFlags([.Incoming]).withUpdatedAttributes([
                SuggestedPostMessageAttribute(amount: .init(amount: .init(value: 500, nanos: 0), currency: .stars), timestamp: 1_797_508_800, state: nil)
            ])
            let entry = ChatHistoryEntry.MessageEntry(post, post.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            let regular = ChatCompactChrome.markupSource(EngineMessage(post), entry: entry, presentation: theme, isIncoming: true, isLogInteraction: false)
            XCTAssertEqual(regular.source?.rows.map(\.count), [2, 1])
            let log = ChatCompactChrome.markupSource(EngineMessage(post), entry: entry, presentation: theme, isIncoming: true, isLogInteraction: true)
            XCTAssertTrue(log.supported)
            XCTAssertNil(log.source)
        }
    }
}

extension ChatHistoryMediaModeTests {
    func testBlankMarkupTitlesKeepTheMessageDrawable() throws {
        try cardContext { _, peer, interaction in
            let undrawn = ["", " ", "        ", "\u{00A0}", "\u{200B}", "\u{2060}", "\u{3164}"].filter { blank in
                let buttons = [blank, "1/2", "Next"].map { ReplyMarkupButton(title: $0, titleWhenForwarded: nil, action: .url("https://example.com"), style: nil) }
                let message = cardMessage(chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming]).withUpdatedText("Results")
                    .withUpdatedAttributes([ReplyMarkupMessageAttribute(rows: [.init(buttons: buttons)], flags: [.inline], placeholder: nil)])
                guard let row = prepareRows([bubbleTestEntry(message, isRead: false)], interaction: interaction).first as? ChatCompactTextItem,
                      let layout = row.textRowLayout(width: 460, textOffset: 0) else { return true }
                return !(0..<3).allSatisfy { column in layout.extras.anchors.contains { $0.id == "markup:0:\(column)" } }
                    || !layout.extras.parts.allSatisfy { ChatLoomTextBubble.hostLayout($0.text.layout, drawingSize: $0.text.drawingSize, paletteIdentity: 0) != nil }
            }
            XCTAssertEqual(undrawn.map { $0.unicodeScalars.map { String($0.value, radix: 16) } }, [])
        }
    }

    func testChannelSignatureRichMediaCallbackCursorProtectedRichLinkAndReceiptButtons() throws {
        try cardContext { context, peer, interaction in
            func makeEntry(_ msg: EngineRawMessage, _ render: ChatItemRenderType) -> ChatHistoryEntry {
                .MessageEntry(msg, msg.index, false, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
            }
            let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_310_004))
            let channel = makeChatTestChannel(id: channelId, title: "Channel", info: .broadcast(.init(flags: [])))
            let channelInt = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
            let txMarkup = ReplyMarkupMessageAttribute(rows: [.init(buttons: [.init(title: "TX Hash", titleWhenForwarded: nil, action: .url("https://example.com/tx"), style: nil)])], flags: [.inline], placeholder: nil)
            let basePost = cardMessage(chat: channel, media: []).withUpdatedAuthor(channel).withUpdatedFlags([.Incoming]).withUpdatedText("Deposit completed\nFunds credited")
            for render: ChatItemRenderType in [.bubble, .list] {
                for (sig, visible) in [("\u{206A}\u{206C}\u{206E}\u{206E}\u{206A}", false), ("", false), ("Editor", true)] {
                    let post = basePost.withUpdatedAttributes([ViewCountMessageAttribute(count: 27), AuthorSignatureMessageAttribute(signature: sig), txMarkup])
                    let row = try XCTUnwrap(prepareRows([makeEntry(post, render)], interaction: channelInt, width: 460).first as? ChatCompactTextItem)
                    XCTAssertEqual(row.chrome.channel?.views.attributedString.string, "27")
                    XCTAssertEqual(row.chrome.channel?.signature?.attributedString.string, visible ? sig : nil)
                    XCTAssertEqual(row.chrome.channel?.signatureName, visible ? sig : nil)
                    let layout = try XCTUnwrap(row.textRowLayout(width: 460, textOffset: 0))
                    XCTAssertTrue(layout.body.layout.attributedString.string == post.text && layout.extras.anchors.contains { $0.id == "markup:0:0" })
                }
            }

            let imgId = EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: 7_790_001)
            let img = TelegramMediaImage(imageId: imgId, representations: [.init(dimensions: PixelDimensions(1280, 720), resource: LocalFileMediaResource(fileId: imgId.id), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
            let imgPage = InstantPage(blocks: [.image(id: imgId, caption: .init(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)], media: [imgId: EngineMedia(img)], isComplete: true, rtl: false, url: "", views: nil)
            let imgMsg = cardMessage(chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming]).withUpdatedAttributes([RichTextMessageAttribute(instantPage: imgPage, fullInstantPage: nil)])
            for render: ChatItemRenderType in [.bubble, .list] {
                let item = try XCTUnwrap(prepareRows([makeEntry(imgMsg, render)], interaction: interaction, width: 460).first as? ChatCompactTextItem)
                let layout = try XCTUnwrap(item.textRowLayout(width: 460, textOffset: 0))
                let media = try XCTUnwrap(ChatLoomDrawnRichText.mediaConfig(item, img, CGSize(width: 460, height: 160), 0))
                XCTAssertTrue(media.parent.id == imgMsg.id && media.parent.media.first?.id == imgId && layout.extras.anchors.contains { $0.id == "richtext:media:0" })
            }

            let payload = EngineMemoryBuffer(data: Data("ping".utf8))
            func ipBtn(_ title: String) -> InstantPageButton { .init(text: .plain(title), action: .callback(requiresPassword: false, data: payload), color: nil) }
            let mixedPage = InstantPage(blocks: [
                .buttonRow(alignment: .justify, buttons: [ipBtn("Callback"), ipBtn("Tours")]),
                .paragraph(.concat([.plain("Select text here, tap "), .textButton(ipBtn("Open")), .plain(" or "), .url(text: .plain("telegram.org"), url: "https://telegram.org", webpageId: nil)])),
                .details(title: .concat([.plain("More "), .url(text: .plain("docs"), url: "https://telegram.org/docs", webpageId: nil)]), blocks: [.paragraph(.plain("Inside"))], expanded: true)
            ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let mixedMsg = cardMessage(id: 202, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming]).withUpdatedAttributes([RichTextMessageAttribute(instantPage: mixedPage, fullInstantPage: nil)])
            let mixedItem = try XCTUnwrap(prepareRows([bubbleTestEntry(mixedMsg, isRead: false)], interaction: interaction, width: 460).first as? ChatCompactTextItem)
            let mixedBubble = try XCTUnwrap(mixedItem.textRowLayout(width: 460, textOffset: 0))
            let btnAnchor = try XCTUnwrap(mixedBubble.extras.anchors.first { $0.id == "richtext:button:0" })
            let cbTarget = ChatLoomDrawnRowTarget(key: 1, item: mixedItem, actions: .compactMessage(mixedItem, message: mixedMsg), row: CGRect(x: 0, y: 0, width: 460, height: mixedItem.height), dx: 0, bubble: mixedBubble.backdrop.frame, time: nil, texts: [], body: nil, selectables: [], regions: mixedBubble.extras.regions, anchors: mixedBubble.extras.anchors)
            var callbacks: [EngineMemoryBuffer] = []
            interaction.requestMessageActionCallback = { id, web, cb in XCTAssertEqual(id, mixedMsg.id); XCTAssertFalse(web); if let cb { callbacks.append(cb.data) } }
            let center = CGPoint(x: btnAnchor.frame.midX, y: btnAnchor.frame.midY)
            XCTAssertTrue(ChatLoomDrawnRegionActions.activateAnchor(target: cbTarget, local: center, pressed: center, clickCount: 1))
            XCTAssertEqual(callbacks, [payload])
            XCTAssertFalse(cbTarget.isPressable(at: center, host: nil))
            XCTAssertFalse(cbTarget.isPressable(at: CGPoint(x: -20, y: -20), host: nil))
            let spots: [(ChatLoomTextBubble.Region, Bool)] = [(.reply, true), (.avatar, true), (.comments, true), (.adminBadge, peer is TelegramChannel), (.sending, false), (.failed, false), (.caption, false)]
            for (region, expected) in spots {
                let target = ChatLoomDrawnRowTarget(key: 1, item: mixedItem, actions: cbTarget.actions, row: cbTarget.row, dx: 0, bubble: cbTarget.bubble, time: nil, texts: [], body: nil, selectables: [], regions: [(region, CGRect(x: 0, y: 0, width: 40, height: 20))])
                XCTAssertEqual(target.isPressable(at: CGPoint(x: 10, y: 10), host: nil), expected, region.rawValue)
            }

            let hovers = mixedBubble.extras.texts.map { $0.hover(selecting: false) { _ in 0 } }
            for (_, rect) in mixedBubble.extras.anchors.filter({ $0.id.hasPrefix("richtext:button:") }) {
                XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: rect.midX, y: rect.midY), over: hovers), .arrow)
            }
            let para = try XCTUnwrap(hovers.first { $0.selectable && $0.richText?.label.string.hasPrefix("Select text here") == true })
            XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: para.frame.minX + 16, y: para.frame.minY + 8), over: hovers), .iBeam)
            XCTAssertTrue(stride(from: para.frame.minX, to: para.frame.maxX, by: 2).contains { ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: $0, y: para.frame.maxY - 8), over: hovers) == .pointingHand })
            let detAnchor = try XCTUnwrap(mixedBubble.extras.anchors.first { $0.id.hasPrefix("richtext:details:") })
            XCTAssertEqual(ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: detAnchor.frame.minX + 8, y: detAnchor.frame.midY), over: hovers), .arrow)
            XCTAssertTrue(stride(from: detAnchor.frame.minX, to: detAnchor.frame.maxX, by: 2).contains { ChatLoomDrawnRowInteraction.cursor(at: CGPoint(x: $0, y: detAnchor.frame.midY), over: hovers) == .pointingHand })

            let number = "+15550123456"
            let protPage = InstantPage(blocks: [.paragraph(.plain("Protected")), .paragraph(.url(text: .plain("Call"), url: "tel:" + number, webpageId: nil))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let protMsg = cardMessage(id: 203, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming, .CopyProtected]).withUpdatedAttributes([RichTextMessageAttribute(instantPage: protPage, fullInstantPage: nil)])
            let protRow = try XCTUnwrap(prepareRows([bubbleTestEntry(protMsg, isRead: false)], interaction: interaction, width: 460).first as? ChatCompactTextItem)
            let protBubble = try XCTUnwrap(protRow.textRowLayout(width: 460, textOffset: 0))
            XCTAssertTrue(protBubble.extras.texts.allSatisfy { !$0.selectable })
            let protLink = try XCTUnwrap(protBubble.extras.texts.first { $0.richText?.links.isEmpty == false })
            XCTAssertFalse(protLink.layout.mayItems)
            let protHover = protLink.hover(selecting: false) { _ in 0 }
            let hit = try XCTUnwrap(stride(from: protHover.frame.minX + 1, to: protHover.frame.maxX, by: 1).lazy.compactMap { ChatLoomDrawnRowInteraction.link(at: CGPoint(x: $0, y: protHover.frame.midY), over: [protHover]) }.first)
            var openedPhone: String?
            interaction.openPhoneNumberContextMenu = { openedPhone = $0 }
            hit.layout.interactions.processURL(hit.value)
            XCTAssertEqual(openedPhone, number)

            let groupId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(9_310_002))
            let group = makeChatTestGroup(id: groupId, title: "Receipt", participantCount: 3)
            let sender = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(9_310_003)), name: "Bot")
            let groupInt = ChatInteraction(chatLocation: .peer(groupId), context: context, mode: .history)
            let pdf = makeChatTestMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: 9_310_001), resource: LocalFileMediaResource(fileId: 9_310_001), mimeType: "application/pdf", size: 2048, attributes: [.FileName(fileName: "Receipt.pdf")])
            let buttons = ["Approve", "Reject"].enumerated().map { ReplyMarkupButton(title: $0.element, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: EngineMemoryBuffer(data: Data([UInt8($0.offset)]))), style: nil) }
            let plainPdf = cardMessage(chat: group, media: [pdf], peers: [sender]).withUpdatedAuthor(sender).withUpdatedFlags([.Incoming])
            let btnPdf = plainPdf.withUpdatedAttributes([ReplyMarkupMessageAttribute(rows: [.init(buttons: buttons)], flags: [.inline], placeholder: nil)])
            let sourceURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb")
            let doc = try Document(data: LoomScreenBuild.binary(at: sourceURL, profile: .telegram), limits: .bundled)
            for render: ChatItemRenderType in [.bubble, .list] {
                let item = try XCTUnwrap(prepareRows([makeEntry(btnPdf, render)], interaction: groupInt, width: 460).first as? ChatCompactAttachmentItem)
                let pItem = try XCTUnwrap(prepareRows([makeEntry(plainPdf, render)], interaction: groupInt, width: 460).first as? ChatCompactAttachmentItem)
                XCTAssertGreaterThan(item.height, pItem.height)
                let scope = ChatLoomDrawnRows(textOffset: 0)
                guard case let .registered(row) = try XCTUnwrap(item.audioRow(width: 460, live: nil)).admit(key: 1, prefix: "receipt", palette: LoomTheme.light.identity, registry: scope.registry, images: ChatLoomBubbleImages(limit: 64), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20) else { return XCTFail("admission failed") }
                XCTAssertEqual(row.anchors.map(\.id), ["markup:0:0", "markup:0:1"])
                let frame = CGRect(x: 0, y: 0, width: 460, height: item.height)
                var ui = LoomUIContext(theme: .light, localize: { $0 })
                ui.libraries = ui.libraries.merged(with: LoomLibraries.rowData(scope))
                let view = LoomView(document: doc, context: ui, frame: frame, trust: .app, rendersInitially: false, hostTextRegistry: scope.registry)
                scope.setVerification(key: 1, revision: 1, value: row.value)
                view.runtime.set("rows", .list([.record(LoomRecord(shape: LoomTableRow.revisionShape, values: [.double(item.height), .int(0), .int(1), .int(1), .null]))]))
                view.updateNow()
                XCTAssertTrue(view.element(id: "mk0_0") != nil && view.element(id: "mk0_1") != nil)
                let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: btnPdf), row: frame, dx: 0, bubble: item.chromeBubble, time: nil, texts: [], body: nil, selectables: [], regions: row.regions, anchors: row.anchors)
                var clicked: [EngineMemoryBuffer] = []
                groupInt.requestMessageActionCallback = { id, web, cb in XCTAssertEqual(id, btnPdf.id); XCTAssertFalse(web); if let cb { clicked.append(cb.data) } }
                for (_, rect) in row.anchors {
                    XCTAssertTrue(frame.contains(rect) && target.isPressable(at: CGPoint(x: rect.midX, y: rect.midY), host: nil) && ChatLoomDrawnRegionActions.activateAnchor(target: target, local: CGPoint(x: rect.midX, y: rect.midY), pressed: CGPoint(x: rect.midX, y: rect.midY), clickCount: 1))
                }
                XCTAssertEqual(clicked, [EngineMemoryBuffer(data: Data([0])), EngineMemoryBuffer(data: Data([1]))])
            }
        }
    }

    func testASkinNamesTheChannelAboveItsPosts() throws {
        defer { applyChatTokens(nil) }
        try cardContext { context, peer, _ in
            let channel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_310_005)), title: "Channel", info: .broadcast(.init(flags: [])))
            let interaction = ChatInteraction(chatLocation: .peer(channel.id), context: context, mode: .history)
            let forward = EngineMessage.ForwardInfo(author: peer, source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
            let photo = cardMessage(chat: channel, media: [localTestPhoto(77)]).withUpdatedAuthor(channel).withUpdatedFlags([.Incoming]).withUpdatedForwardInfo(forward)
            for named in [false, true] {
                applyChatTokens(named ? ["channelPostName": 1] : nil)
                let rows = prepareRows([bubbleTestEntry(photo), bubbleTestEntry(photo.withUpdatedMedia([]).withUpdatedText("A post"))], interaction: interaction)
                let names = rows.map { ($0 as? ChatCompactTextItem)?.chrome.header ?? ($0 as? ChatCompactMediaItem)?.mediaHeader }
                XCTAssertEqual(names.map { $0?.author.attributedString.string }, Array(repeating: named ? "Channel" : nil, count: 2))
                for name in names.compactMap({ $0 }) {
                    guard case .peerInfo(_, channel.id, _, false, _, _)? = name.author.attributedString.attribute(.link, at: 0, effectiveRange: nil) as? inAppLink else { return XCTFail("The name does not open the channel's page") }
                }
            }
        }
    }

    func testTheBoostCountBesideAnAuthorOpensTheBoosts() throws {
        try cardContext { context, alice, _ in
            let id = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_310_009))
            let group = makeChatTestChannel(id: id, title: "Group", info: .group(.init(flags: [])))
            let interaction = ChatInteraction(chatLocation: .peer(group.id), context: context, mode: .history)
            var opened = 0
            interaction.boostToUnrestrict = { source in
                XCTAssertEqual(source, .basic)
                opened += 1
            }
            let message = cardMessage(chat: group, media: [], peers: [alice]).withUpdatedAuthor(alice)
                .withUpdatedFlags([.Incoming]).withUpdatedText("Hello")
                .withUpdatedAttributes([BoostCountMessageAttribute(count: 3)])
            let item = try XCTUnwrap(prepareRows([bubbleTestEntry(message)], interaction: interaction).first as? ChatCompactTextItem)
            let regions = try XCTUnwrap(item.textRowLayout(width: 460, textOffset: 0)).extras.regions
            let boost = try XCTUnwrap(regions.first { $0.region == .boost }?.frame)
            let point = CGPoint(x: boost.midX, y: boost.midY)
            let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: .compactMessage(item, message: message),
                                                row: .zero, dx: 0, bubble: .zero, time: nil, texts: [], body: nil, selectables: [], regions: regions)
            XCTAssertEqual(target.region(at: point), .boost)
            XCTAssertTrue(target.isPressable(at: point, host: nil))
            XCTAssertTrue(try ChatLoomDrawnRegionActions.perform(.boost, target: target, local: point, root: LoomView(document: try LoomCompiler.compile("Rect()"))))
            XCTAssertEqual(opened, 1)
        }
    }

    func testAPostShowsItsAuthorOnce() throws {
        try cardContext { context, alice, _ in
            let photo = localTestPhoto(77), file = localTestFile(79, mime: "application/zip", attributes: [.FileName(fileName: "Notes.zip")])
            let music = localTestFile(78, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "Track", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
            let forward = EngineMessage.ForwardInfo(author: user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Bob"), source: nil, sourceMessageId: nil, date: 1_700_000_000, authorSignature: nil, psaType: nil, flags: [])
            let posts: [(name: String, person: Bool, media: EngineRawMedia?, forward: EngineMessage.ForwardInfo?, album: EngineMessage.GroupInfo?, inChannel: String, inComments: String)] = [
                ("text", true, nil, nil, nil, "name, avatar", "name"), ("photo", true, photo, nil, nil, "avatar", "Signed"), ("album", true, photo, nil, EngineMessage.GroupInfo(stableId: 9), "avatar", "Signed"),
                ("forwarded photo", true, photo, forward, nil, "avatar", "Signed"), ("music", true, music, nil, nil, "name, avatar", "name"), ("file", true, file, nil, nil, "name, avatar", "name"),
                ("the channel's text", false, nil, nil, nil, "Signed", "Signed"), ("the channel's photo", false, photo, nil, nil, "Signed", "Signed"), ("the channel's album", false, photo, nil, EngineMessage.GroupInfo(stableId: 9), "Signed", "Signed")
            ]
            for (profiles, comments) in [(true, false), (true, true), (false, false), (false, true)] {
                let channel = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(profiles ? 9_310_006 : 9_310_007)), title: "Channel", info: .broadcast(.init(flags: profiles ? [.messagesShouldHaveProfiles] : [])))
                let ids = [1, 2].map { EngineMessage.Id(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: $0) }
                let thread = ChatReplyThreadMessage(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_310_008)), threadId: 100, channelMessageId: ids[0], isChannelPost: true, isForumPost: false, isMonoforumPost: false,
                                                    maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
                let interaction = ChatInteraction(chatLocation: comments ? .thread(thread) : .peer(channel.id), context: context, mode: comments ? .thread(mode: .comments(origin: ids[0])) : .history)
                for post in posts {
                    let entries = ids.prefix(post.album == nil ? 1 : 2).map { id in
                        bubbleTestEntry(makeChatTestMessage(
                            stableId: UInt32(id.id), id: id, groupingKey: post.album.map { Int64($0.stableId) }, groupInfo: post.album, timestamp: 1_800_000_000, flags: [.Incoming], forwardInfo: post.forward,
                            author: post.person && profiles ? alice : channel, text: post.media == nil ? "A post" : "", attributes: [ViewCountMessageAttribute(count: 5), AuthorSignatureMessageAttribute(signature: "Signed")],
                            media: post.media.map { [$0] } ?? [], peers: EngineSimpleDictionary([channel.id: channel, alice.id: alice])))
                    }
                    let row = try XCTUnwrap(prepareRows(post.album.map { [.groupedPhotos(entries, groupInfo: $0)] } ?? entries, interaction: interaction).first)
                    let chrome = try XCTUnwrap((row as? ChatCompactTextItem)?.chrome ?? (row as? any ChatCompactMediaChromeRow)?.mediaChrome, "\(type(of: row))")
                    let shown = [chrome.header == nil ? nil : "name", chrome.avatarInset > 0 ? "avatar" : nil, chrome.channel?.signature?.attributedString.string].compactMap { $0 }.joined(separator: ", ")
                    XCTAssertEqual(shown, !profiles ? "Signed" : comments ? post.inComments : post.inChannel, "\(post.name), profiles: \(profiles), comments: \(comments)")
                    XCTAssertEqual(chrome.channel?.signatureName, "Signed")
                }
            }
        }
    }

    func testMusicAndRoundVideosShowTheirInlineKeyboard() throws {
        try cardContext { context, peer, interaction in
            context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
            let music = localTestFile(1, mime: "audio/mpeg", attributes: [.Audio(isVoice: false, duration: 150, title: "A long enough track title", performer: "Band", waveform: nil), .FileName(fileName: "track.mp3")])
            let round = localTestFile(2, mime: "video/mp4", attributes: [.Video(duration: 6, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
            let titles = [["Like", "Dislike"], ["Download the whole album in the best quality there is"], ["1", "2", "3"]]
            var data: UInt8 = 0
            let rows = titles.map { row in
                ReplyMarkupRow(buttons: row.map { title in
                    defer { data += 1 }
                    return ReplyMarkupButton(title: title, titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: EngineMemoryBuffer(data: Data([data]))), style: nil)
                })
            }
            let keyboard = ReplyMarkupMessageAttribute(rows: rows, flags: [.inline], placeholder: nil)
            let reactions = ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: .custom(1), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
            let ids = titles.enumerated().flatMap { row, titles in titles.indices.map { "markup:\(row):\($0)" } }
            for file in [music, round] {
                for render: ChatItemRenderType in [.bubble, .list] {
                    for (text, attributes) in [("", []), ("Caption", []), ("", [reactions]), ("Caption", [reactions])] as [(String, [EngineMessage.Attribute])] {
                        func item(_ extra: [EngineMessage.Attribute]) throws -> ChatCompactMediaAudioItem {
                            let message = bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [file], attributes: attributes + extra).withUpdatedText(text)
                            let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
                            return try XCTUnwrap(prepareRows([entry], interaction: interaction, width: 460).first as? ChatCompactMediaAudioItem)
                        }
                        let (plain, item) = (try item([]), try item([keyboard]))
                        for width: CGFloat in [460, 300, 460] {
                            let name = "\(item.kind) \(render) \(text) \(attributes.count) \(width)"
                            _ = plain.makeSize(width, oldWidth: plain.width)
                            _ = item.makeSize(width, oldWidth: item.width)
                            XCTAssertEqual(try drawnAnchors(plain, width: width).count, 0, name)
                            XCTAssertEqual(item.geometry, plain.geometry, name)
                            let anchors = try drawnAnchors(item, width: width)
                            XCTAssertEqual(anchors.map(\.id), ids, name)
                            guard let first = anchors.first, let last = anchors.last else { continue }
                            let geometry = item.geometry, box = render == .bubble ? geometry.bubble : geometry.media
                            let above = [box, geometry.media, geometry.caption, geometry.reactions].compactMap { $0?.maxY }.max() ?? 0
                            XCTAssertGreaterThanOrEqual(first.frame.minY, above + 4, name)
                            XCTAssertEqual(last.frame.maxY - above, item.height - plain.height, accuracy: 1, name)
                            XCTAssertEqual(plain.height - above, item.height - last.frame.maxY, accuracy: 1, name)
                            XCTAssertTrue(anchors.allSatisfy { box.minX <= $0.frame.minX && $0.frame.maxX <= box.maxX && (item.kind == .round || $0.frame.maxX <= width) }, name)
                            XCTAssertTrue(anchors.indices.allSatisfy { i in anchors.indices.allSatisfy { i == $0 || !anchors[i].frame.intersects(anchors[$0].frame) } }, name)
                            let target = ChatLoomDrawnRowTarget(key: 1, item: item, actions: item.historyRowActions, row: CGRect(x: 0, y: 0, width: width, height: item.height), dx: 0, bubble: item.chromeBubble, time: nil, texts: [], body: nil, selectables: [], regions: [], anchors: anchors)
                            var clicked: [UInt8] = []
                            interaction.requestMessageActionCallback = { id, _, callback in
                                XCTAssertEqual(id, item.parent.id)
                                clicked += callback.map { [UInt8]($0.data.makeData()) } ?? []
                            }
                            func click(_ point: CGPoint) -> Bool { ChatLoomDrawnRegionActions.activateAnchor(target: target, local: point, pressed: point, clickCount: 1) }
                            XCTAssertTrue(anchors.allSatisfy { click(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }, name)
                            XCTAssertFalse(click(CGPoint(x: geometry.media.midX, y: geometry.media.midY)), name)
                            XCTAssertTrue(anchors.allSatisfy { !target.allowsDoubleAction(at: CGPoint(x: $0.frame.midX, y: $0.frame.midY), host: nil) }, name)
                            XCTAssertTrue(target.allowsDoubleAction(at: CGPoint(x: geometry.media.midX, y: geometry.media.midY), host: nil), name)
                            XCTAssertTrue(target.allowsDoubleAction(at: CGPoint(x: first.frame.midX, y: first.frame.minY - 1), host: nil), name)
                            var rich = target
                            rich.anchors = [(id: ChatLoomDrawnRichText.buttonAnchorId(0), frame: first.frame)]
                            XCTAssertFalse(rich.allowsDoubleAction(at: CGPoint(x: first.frame.midX, y: first.frame.midY), host: nil), name)
                            XCTAssertEqual(clicked, Array(0 ..< data), name)
                            clicked = []
                            let spoken = item.accessibilityCustomActions ?? []
                            XCTAssertEqual(spoken.map(\.name), titles.flatMap { $0 }, name)
                            XCTAssertTrue(spoken.allSatisfy { $0.perform() }, name)
                            XCTAssertEqual(clicked, Array(0 ..< data), name)
                            XCTAssertNil(plain.accessibilityCustomActions, name)
                            interaction.update(animated: false) { $0.withSelectionState() }
                            XCTAssertNil(item.accessibilityCustomActions, name)
                            interaction.update(animated: false) { $0.withoutSelectionState() }
                        }
                    }
                }
            }
        }
    }

    private func drawnAnchors(_ item: ChatCompactMediaAudioItem, width: CGFloat) throws -> [(id: String, frame: CGRect)] {
        let registry = ChatLoomDrawnRows(textOffset: 0).registry
        guard case let .registered(row) = try XCTUnwrap(item.audioRow(width: width, live: nil)).admit(key: 1, prefix: "keyboard", palette: LoomTheme.light.identity, registry: registry, images: ChatLoomBubbleImages(limit: 64), shape: .masked, remainingEntries: 64, remainingCost: 1 << 20) else {
            XCTFail("admission failed")
            return []
        }
        return row.anchors
    }

    func testAdminLogRepeatedEditsCardKindsAndReadOnlyTodo() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, historyInt in
            let logInt = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history, isLogInteraction: true)
            let original = cardMessage(chat: peer, media: []).withUpdatedText("Original")
            let (edit1, edit2) = (original.withUpdatedText("First edit"), original.withUpdatedText("Second edit"))
            func logRow(_ msg: EngineRawMessage, _ ev: AdminLogEvent) -> HostedRowItem {
                ChatLoomHistoryItems.message(NSSize(width: 460, height: 120), entry: .MessageEntry(msg, msg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(eventLog: ev))), interaction: logInt, presentation: theme)
            }
            let ev1 = AdminLogEvent(id: 100, peerId: peer.id, date: 1_800_000_010, action: .editMessage(prev: original, new: edit1))
            let ev2 = AdminLogEvent(id: 101, peerId: peer.id, date: 1_800_000_020, action: .editMessage(prev: edit1, new: edit2))
            let (older, newer) = (logRow(edit1, ev1), logRow(edit2, ev2))
            XCTAssertTrue(edit1.stableId == edit2.stableId && older.stableId != newer.stableId && logRow(edit2, ev2).stableId == newer.stableId)
            let hidden = edit1.withUpdatedText("The gardener").withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [.init(range: 4 ..< 12, type: .Spoiler)])])
            for page in [nil, localTestPhoto(1)].map({ (photo: TelegramMediaImage?) in TelegramMediaWebpage(webpageId: EngineMedia.Id(namespace: 0, id: 0), content: .Loaded(.init(url: "", displayUrl: "", hash: 0, type: "edited", websiteName: "Original", title: nil, text: hidden.text, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: true, imageIsVideoCover: false, image: photo, file: nil, story: nil, attributes: [], instantPage: nil))) }) {
                let row = try XCTUnwrap(logRow(edit2.withUpdatedMedia([page]), .init(id: 102, peerId: peer.id, date: 1_800_000_030, action: .editMessage(prev: hidden, new: edit2))) as? ChatCompactTextItem)
                _ = row.makeSize(460, oldWidth: 0)
                XCTAssertEqual(((row.original ?? row.webpageLayout)?.textLayout?.value as? ChatTextSpans)?.spoilerRanges, [NSRange(location: 13, length: 8)])
            }
            let model = ChatLoomHistoryModel()
            model.container.frame = NSRect(x: 0, y: 0, width: 460, height: 120)
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(0, newer)], updated: [], state: .down(false)))
            model.merge(with: ChatHistoryTransition(deleted: [], inserted: [(1, older)], updated: []))
            XCTAssertTrue(model.positionBridge.engine.rowCount == 2 && model.index(of: newer) == 0 && model.index(of: older) == 1)

            func hlEntry(_ msg: EngineRawMessage, query: String = "") -> ChatHistoryEntry {
                .MessageEntry(msg, msg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(highlightFoundText: .init(query: query, isMessage: true)), nil))
            }
            let poll = TelegramMediaPoll(pollId: EngineMedia.Id(namespace: Namespaces.Media.CloudPoll, id: 9_390_001), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Pick", textEntities: [], options: [.init(text: "Red", entities: [], opaqueIdentifier: Data([0]), date: nil, addedBy: nil), .init(text: "Green", entities: [], opaqueIdentifier: Data([1]), date: nil, addedBy: nil)], correctAnswers: nil, results: .init(voters: nil, totalVoters: 4, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            let todo = TelegramMediaTodo(flags: [.othersCanComplete], text: "Plan", textEntities: [], items: [.init(text: "Book", entities: [], id: 1)], completions: [])
            let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
            let invoice = TelegramMediaInvoice(title: "Sneakers", description: "Limited", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 1999, startParam: "lab", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
            let giveaway = TelegramMediaGiveaway(flags: [], channelPeerIds: [], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: nil)
            for media in [contact as EngineRawMedia, poll, todo, giveaway, invoice] {
                let msg = cardMessage(chat: peer, media: [media])
                XCTAssertTrue(ChatCompactCardItem.eligible(hlEntry(msg), interaction: logInt) && ChatCompactCardItem.eligible(hlEntry(msg, query: "x"), interaction: logInt))
                XCTAssertNotNil(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: hlEntry(msg), interaction: logInt, presentation: theme, channelCommentButton: nil))
            }
            XCTAssertTrue(ChatCompactCardItem.eligible(hlEntry(cardMessage(chat: peer, media: [contact])), interaction: historyInt))
            XCTAssertFalse(ChatCompactCardItem.eligible(hlEntry(cardMessage(chat: peer, media: [poll])), interaction: historyInt))
            let todoItem = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: hlEntry(cardMessage(chat: peer, media: [todo])), interaction: logInt, presentation: theme, channelCommentButton: nil))
            _ = todoItem.makeSize(460, oldWidth: 0)
            XCTAssertTrue(todoItem.activate("todo:item:0", morph: nil))
        }
    }

    func testRefusalFallbackPreviewCopyProtectionAndLifetime() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            let size = CGSize(width: 460, height: 0)
            let photoEntry = bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [localTestPhoto(1)]))
            XCTAssertTrue(ChatLoomHistoryItems.compact(size, entry: photoEntry, interaction: interaction, presentation: theme, channelCommentButton: nil) is ChatCompactMediaItem)

            let map = TelegramMediaMap(latitude: 37.79, longitude: -122.39, heading: nil, accuracyRadius: nil, venue: nil)
            let locEntry = bubbleTestEntry(bubbleMessage(flags: [.Incoming], peer: peer, author: peer, media: [map]))
            let loc = try XCTUnwrap(ChatCompactLocationItem.make(size, entry: locEntry, interaction: interaction, presentation: theme))
            let emptyEntry = bubbleTestEntry(bubbleMessage(id: 2, flags: [.Incoming], peer: peer, author: peer, media: []))
            XCTAssertTrue(type(of: ChatLoomHistoryItems.fallback(size, entry: emptyEntry, interaction: interaction, presentation: theme, channelCommentButton: nil)) != HostedRowItem.self)
            XCTAssertNil(ChatHistoryContentFallbackItem.make(size, entry: emptyEntry, interaction: interaction, presentation: theme, channelCommentButton: nil))
            XCTAssertFalse(try XCTUnwrap(ChatHistoryContentFallbackItem.make(size, entry: emptyEntry, interaction: interaction, presentation: theme, channelCommentButton: nil, lastResort: true)).textLayout.value.string.isEmpty)

            let refusals = ChatLoomRefusedRows()
            func resolved(_ rows: [HostedRowItem], width: CGFloat = 300, palette: Int = 1) -> [HostedRowItem] {
                refusals.resolve(rows, width: width, palette: palette, fallback: ChatLoomHistoryList.refusalFallback)
            }
            XCTAssertTrue(refusals.record(loc, width: 300, palette: 1) && !refusals.record(loc, width: 300, palette: 1))
            let rep = try XCTUnwrap(resolved([loc])[0] as? ChatHistoryContentFallbackItem)
            XCTAssertFalse(rep.textLayout.value.string.isEmpty)
            XCTAssertTrue(resolved([loc])[0] === rep && resolved([rep])[0] === rep)
            XCTAssertTrue(resolved([rep], width: 520)[0] === loc && resolved([rep], palette: 2)[0] === loc)
            XCTAssertTrue(refusals.record(loc, width: 300, palette: 2))
            XCTAssertTrue(try XCTUnwrap(resolved([loc], palette: 2)[0] as? ChatHistoryContentFallbackItem) !== rep)
            weak var origRef: HostedRowItem?, repRef: HostedRowItem?
            autoreleasepool {
                let row = ChatCompactLocationItem.make(size, entry: locEntry, interaction: interaction, presentation: theme)!
                origRef = row
                let list = resolved([row], palette: 2)
                repRef = list[0]
                XCTAssertTrue(list[0] !== row && resolved(list, palette: 2)[0] === list[0])
                XCTAssertTrue(resolved(list, width: 520, palette: 2)[0] === row)
            }
            XCTAssertTrue(repRef == nil && origRef == nil)
            XCTAssertTrue(resolved([]).isEmpty && resolved([loc], palette: 2)[0] === loc)

            let fallback = try mountedFallback(size, peer: peer, context: context), item = fallback.item, preview = fallback.preview
            defer { fallback.window.close() }
            let view = preview.view, frame = view.frame
            XCTAssertTrue(frame == CGRect(x: 0, y: 10, width: size.width, height: item.height) && view.subviews.isEmpty)
            XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "fallback-bubble"))), item.contentFrame)
            XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "fallback-body"))), item.bodyFrame)
            XCTAssertEqual(view.rect(of: try XCTUnwrap(view.element(id: "fallback-update"))), item.updateFrame)
            XCTAssertEqual(try XCTUnwrap(view.element(id: "fallback-row")).style.accessibilityLabel, fallback.caption)

            let origH = item.height
            _ = item.makeSize(255, oldWidth: size.width)
            let narrow = CGRect(x: 12, y: 20, width: 255, height: item.height)
            XCTAssertTrue(narrow.height > origH && preview.bind(item, in: narrow, animated: false))
            let reserved = try fallback.reserved()
            XCTAssertTrue((reserved as? any HostedRowPreviewItem)?.mountPreview(in: frame) == nil && !preview.bind(reserved, in: frame, animated: false))
            _ = reserved.makeSize(size.width, oldWidth: 0)
            let mount = try XCTUnwrap(ChatHistoryContentFallbackMount(item: reserved, frame: frame)), canvas = mount.view
            XCTAssertTrue(canvas.subviews.isEmpty)
            mount.update(item: item, size: narrow.size)
            XCTAssertEqual(canvas.rect(of: try XCTUnwrap(canvas.element(id: "fallback-body"))), item.bodyFrame)
            let callerFrame = CGRect(x: 0, y: 10, width: 600, height: item.height)
            preview.place(in: callerFrame)
            XCTAssertTrue(view.frame == callerFrame && item.oldWidth == narrow.width && item.height == narrow.height)
        }
    }

    struct MountedFallback {
        let item: ChatHistoryContentFallbackItem, preview: any HostedRowPreviewMount, window: TestWindow, caption: String, range: NSRange
        let reserved: () throws -> ChatHistoryContentFallbackItem
    }

    func mountedFallback(_ size: CGSize, peer: TelegramUser, context: MediaModeTestContext) throws -> MountedFallback {
        let logInt = ChatInteraction(chatLocation: .peer(context.peerId), context: context, isLogInteraction: true)
        let caption = "Write to Alice and include a longer note that wraps as the preview narrows."
        let range = (caption as NSString).range(of: "Alice")
        let attrs: [EngineMessage.Attribute] = [InlineBotMessageAttribute(peerId: peer.id, title: "Mock Bot"), TextEntitiesMessageAttribute(entities: [.init(range: range.location ..< NSMaxRange(range), type: .TextMention(peerId: peer.id))])]
        let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming, .CopyProtected], author: peer, text: caption, attributes: attrs, media: [TelegramMediaUnsupported()], peers: EngineSimpleDictionary([peer.id: peer]))
        let row = ChatMessagePreview.makeRow(size, entry: bubbleTestEntry(msg), interaction: logInt, presentation: theme)
        let item = try XCTUnwrap(row as? ChatHistoryContentFallbackItem)
        _ = item.makeSize(size.width, oldWidth: 0)
        let preview = try XCTUnwrap((row as? any HostedRowPreviewItem)?.mountPreview(in: CGRect(x: 0, y: 10, width: 0, height: item.height)))
        let window = UITestBootstrap.window(size: CGSize(width: 460, height: 220), deferred: false)
        window.mount(preview.view)
        preview.place(in: CGRect(x: 0, y: 10, width: size.width, height: item.height))
        return MountedFallback(item: item, preview: preview, window: window, caption: caption, range: range) {
            let resPage = InstantPage(blocks: [.paragraph(.plain("Reserved"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            return try XCTUnwrap(ChatHistoryContentFallbackItem.make(size, entry: bubbleTestEntry(msg.withUpdatedAttributes(attrs + [RichTextMessageAttribute(instantPage: resPage, fullInstantPage: nil)])), interaction: logInt, presentation: theme, channelCommentButton: nil, lastResort: true))
        }
    }
}
