import AccountTestSupport
import Foundation
import BuildConfig
import ChatCore
import ChatHeaderPanels
import ChatHistoryModel
@testable import ChatInputPanel
import ChatModeTypes
import ColorPalette
import ChatMessageContent
import TelegramMedia
import HostedRows
import InAppSettings
@testable import InlineStickers
import InputDataUI
import InputTextView
import InstantPageRendering
import Localization
import LoomApp; import LoomUI
import NetworkPrimitives
import SwiftSignalKit
import TelegramContext; import TelegramCore; import TelegramTheme; import TelegramUtils
import PlatformServices; import LoomSignalBridge; import FoundationUtils; import Colors
import InputView
import ThemeSettings
import XCTest
@testable import ChatUI

final class ChatHistoryMediaModeTests: ChatHistoryHooksTestCase {
    func testAFilmFillsItsFrameWhenOnlyRoundingIsLeft() {
        XCTAssertEqual([CGSize(width: 640, height: 360), CGSize(width: 360, height: 640)].map { ChatLoomVisualBubble.playerFrame($0, size: CGSize(width: 345, height: 194), blur: true).width }, [345, 109])
    }
    func testVideoTimecodeKeepsOneSpoilerAndLinksToThePrivateChannel() throws {
        let context = try sharedCardAccount()
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(123))
        let channel = makeChatTestChannel(id: peerId, title: "News", info: .broadcast(.init(flags: [])))
        let message = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 42), timestamp: 0, author: channel, text: "intro 1:30")
        let spans = try XCTUnwrap(ChatMessageEntities.bodySpans(message.text, entities: [.init(range: 0 ..< 5, type: .Spoiler)], message: EngineMessage(message), context: context, fontSize: 13,
            openInfo: { _, _, _, _ in }, botCommand: { _ in }, hashtag: { _ in }, applyProxy: { _ in }, textColor: .black, linkColor: .black, monospacedCode: .black,
            openPhoneNumber: nil, openTonAddress: nil, ignoreLinks: false, spoilers: true, mediaDuration: 120))
        XCTAssertEqual(spans.spoilerRanges, [NSRange(location: 0, length: 5)])
        XCTAssertEqual(spans.links.map { ($0.value as? inAppLink)?.link }, ["t.me/c/123/42?t=90"])
    }

    func testInputContextEntriesOrderingAndCommonRowFields() throws {
        let context = try sharedCardAccount()
        let interaction = ChatInteraction(chatLocation: .peer(context.peerId), context: context, mode: .history)
        let helper = InputContextHelper(chatInteraction: interaction)
        let first = user(context.peerId, name: "First"), second = user(.init(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Second")
        let command = ChatInputCommand(peer: EnginePeer(first), command: .init(text: "start", description: "Start"))
        let cases: [(ChatPresentationInputQueryResult?, [InputContextEntry])] = [
            (nil, []), (.mentions([second, first, second]), [.peer(second), .peer(first)]),
            (.contextRequestResult(first, nil), []), (.commands([command, command]), [.command(command), .command(command)]),
            (.hashtags("news", ["news", "updates"], nil), [.hashtag("news"), .hashtag("updates")]),
            (.shortcut([], ""), []), (.stickers([]), []), (.emoji([], [], true), []),
            (.emoji(["🙂"], [], true), [.emoji(["🙂"], [], true)]),
            (.searchMessages(([], nil, { _ in }), [second, first], "query"), [.peer(second), .peer(first)])
        ]
        func expectFirst<T: Equatable>(_ signal: Signal<T, NoError>, _ expected: T) {
            let received = expectation(description: "\(expected)")
            let d = (signal |> take(1) |> deliverOnMainQueue).start(next: { XCTAssertEqual($0, expected); received.fulfill() })
            wait(for: [received], timeout: 3); d.dispose()
        }
        for (query, expected) in cases {
            expectFirst(helper.entries(for: query, initialSize: .init(width: 400, height: 100), chatInteraction: interaction), expected)
        }

        func updates(_ text: String, after current: ChatPresentationInputQuery) throws -> Signal<ChatContextQueryUpdate, NoError> {
            let typed = interaction.presentation.withUpdatedEffectiveInputState(.init(inputText: text, selectionRange: text.count ..< text.count, attributes: []))
            return try XCTUnwrap(contextQueryResultStateForChatInterfacePresentationState(typed, context: context, currentQuery: current)).1
        }
        let news = ChatPresentationInputQueryResult.hashtags("n", ["news"], nil), clues = ChatPresentationInputQueryResult.emoji(["👍"], [], false)
        try expectFirst(updates("#ne", after: .hashtag("n")) |> map { $0(news) }, .previous(news))
        try expectFirst(updates(":s", after: .emoji("", firstWord: false)) |> map { $0(clues) }, .previous(clues))
        try expectFirst(updates(":3", after: .emoji("", firstWord: false)) |> map { $0(clues) }, nil)
        try expectFirst(updates("happy", after: .emoji("happ", firstWord: true)) |> map { _ in "reset" } |> timeout(0.2, queue: .mainQueue(), alternate: .single("kept")), "kept")

        let entries: [InputContextEntry] = [.hashtag("news"), .inlineRestricted("Restricted"), .webView(botId: context.peerId, text: "Open", url: "https://example.org"), .contextMediaResult(1, nil, .init(entries: [], results: [], sizes: [])), .sticker(.init(entries: [], results: [], sizes: [], maxCount: 3))]
        let rows = InputContextLoomRecordCache().rows(entries, kind: "inline", context: context, appearance: Appearance(language: appCurrentLanguage, presentation: theme), width: 400)
        let records = try XCTUnwrap(rows.value.asList).compactMap { if case let .record(r) = $0 { return r }; return nil }
        XCTAssertEqual(records.map { $0["kind"] }, [.string("hashtag"), .string("restricted"), .string("webView"), .string("mediaRow")])
        XCTAssertEqual(records.dropFirst().map { $0["title"] }, [.string("Restricted"), .string("Open"), .string("")])
        for r in records { XCTAssertTrue(r["detail"] == .string("") && r["height"] == nil && r["label"] == nil && r["accessibilityValue"] == nil) }
        XCTAssertTrue(records.first?["hashtag"] == .string("news") && rows.peers.isEmpty && rows.frameRegistrations.isEmpty)
    }

    func testCopyRequestExpiresByTheConfigurationOfItsAccount() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            defer { context.appConfiguration = .defaultValue }
            let request = TelegramMediaAction(action: .copyProtectionRequest(hasExpired: false, previousValue: false, newValue: true))
            let message = cardMessage(chat: peer, media: [request]).withUpdatedTimestamp(context.timestamp - 3600)
            func texts() -> [String] { [chatListPreviewText(context: context, for: message).text, serviceMessageText(message, context: context).0] }
            XCTAssertEqual(texts().filter { $0.contains("would like to disable sharing") }.count, 2)
            context.appConfiguration.data = .dictionary(["no_forwards_request_expire_period": .number(60)])
            XCTAssertEqual(texts(), Array(repeating: "Sharing request has expired", count: 2))
        }
    }

    private var quotedPhoto: TelegramMediaImage {
        TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [.init(dimensions: .init(width: 40, height: 40), resource: LocalFileMediaResource(fileId: 1), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    func testAnAdultPictureIsCoveredUntilTheAccountAllowsIt() throws {
        try cardContext { context, peer, _ in
            defer { context.contentConfig = .default }
            let rule = RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "sensitive", text: "18+")])
            let adult = cardMessage(chat: peer, media: [quotedPhoto]).withUpdatedAttributes([rule])
            let hidden = adult.withUpdatedAttributes([MediaSpoilerMessageAttribute()])
            for allowed in [false, true] {
                context.contentConfig.sensitiveContentEnabled = allowed
                for (message, isCovered) in [(adult, !allowed), (hidden, true)] {
                    let reply = ReplyModel(message: nil, replyMessageId: message.id, context: context, replyMessage: message)
                    let tile = MediaGridItem(message: message, context: context)
                    XCTAssertEqual(context.coversMedia(of: message), isCovered)
                    XCTAssertEqual(reply.thumbnail(scale: 2)?.name.contains(":\(isCovered):"), true)
                    XCTAssertEqual(ChatInputAccessoryThumbs.key(reply)?.hasSuffix(isCovered ? ":s" : ":p"), true)
                    XCTAssertEqual([tile.isSpoiler, tile.isSensitive], [isCovered, message === adult && !allowed])
                }
            }
        }
    }

    func testACodeBlockTakesItsColorsFromTheThemeOfTheChat() throws {
        let helpers = HeadlessIsolatedHelpers(), platform = Platform.current
        helpers.handle("CodeHighlightService") { _, answer in answer(.reply(Data([0, 0, 0, 0, 3, 0, 0, 0, 25, 0, 0, 0]))) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        defer { Platform.install(platform) }
        try cardContext { context, peer, interaction in
            var known = CodeSyntaxCache(), loaded = 0
            interaction.interactionEnqueueCodeSyntax = { key, look in
                guard !known.touch(key) else { return }
                CodeSyntax.syntax(code: key.code, language: key.language, theme: look) { result in DispatchQueue.main.async { known.insert(.init(highlight: result), for: key); loaded += 1 } }
            }
            let message = cardMessage(chat: peer, media: []).withUpdatedText("let a").withUpdatedAttributes([TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< 5, type: .Pre(language: "swift"))])]), isIncoming = message.isIncoming(context.account, true)
            for (count, palette) in [whitePalette, dayClassicPalette, nightAccentPalette].enumerated() {
                let look = generateTheme(palette: palette, cloudTheme: nil, bubbled: true, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
                func spans() throws -> ChatTextSpans {
                    try XCTUnwrap(ChatCompactTextItem(CGSize(width: 460, height: 0), entry: .MessageEntry(message, message.index, false, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init(nil, .init(codeSyntaxData: known.values))), interaction: interaction, presentation: look, channelCommentButton: nil)).textSpans
                }
                _ = try spans()
                runMain { loaded > count }
                let shown = try spans(), word = try XCTUnwrap(LoomCaptionContent(shown.captionSpans()).runs.first?.ink)
                XCTAssertEqual(PlatformColor(word).hexString, generateSyntaxThemeParams(look, bubbled: true, isIncoming: isIncoming)["keyword"]?.hexString, palette.name)
                XCTAssertEqual(shown.blockStyle?.codeColors.main.hexString, look.chat.bubble(isIncoming, true).activity.hexString, palette.name)
                XCTAssertEqual(shown.blockStyle?.isDark, look.colors.isDark, palette.name)
            }
        }
    }

    private func shortTexts(of message: EngineRawMessage, pinned: EngineRawMessage, context: any AccountContextProtocol) -> [String] {
        let reply = ReplyModel(message: nil, replyMessageId: message.id, context: context, replyMessage: message)
        let found = InputContextLoomRecordCache().rows([.message(message)], kind: "inline", context: context, appearance: Appearance(language: appCurrentLanguage, presentation: theme), width: 400)
        var detail = ""
        if case let .record(row)? = found.value.asList?.first { detail = row["detail"]?.asString ?? "" }
        return [chatListPreviewText(context: context, for: message).text, reply.messageSpans?.string ?? "", detail, chatListPreviewText(context: context, for: pinned).text]
    }

    func testADateShowsTheTimeOfTheReaderWhereverTheMessageIsQuoted() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            let format = MessageTextEntityType.DateTimeFormat.full(timeFormat: .short, dateFormat: nil, dayOfWeek: false)
            let time = formatDateTimeEntity(format: format, date: 1_700_000_000)
            let entities: [MessageTextEntity] = [.init(range: 0 ..< 4, type: .FormattedDate(format: format, date: 1_700_000_000)), .init(range: 5 ..< 10, type: .Bold)]
            let call = cardMessage(chat: peer, media: []).withUpdatedText("Noon works").withUpdatedAttributes([TextEntitiesMessageAttribute(entities: entities)]).withUpdatedAuthor(peer)
            let pinned = cardMessage(id: 2, chat: peer, media: [TelegramMediaAction(action: .pinnedMessageUpdated)], replyTo: call)
            let texts = shortTexts(of: call, pinned: pinned, context: context)
            XCTAssertEqual(Array(texts.dropLast()), Array(repeating: "\(time) works", count: 3))
            XCTAssertTrue(texts[3].contains("pinned \"\(time)"), texts[3])
            XCTAssertEqual(ChatSelectionCopyLoom.transcript([call], timeDifference: 0, threadId: nil)?.hasSuffix("\n\(time) works"), true)
            let quote = EngineMessageReplyQuote(text: call.text, offset: 0, entities: entities, media: nil)
            let quoted = ReplyModel(message: nil, replyMessageId: call.id, context: context, replyMessage: call, quote: quote).messageSpans
            XCTAssertEqual(quoted?.string, "\(time) works")
            XCTAssertEqual(quoted?.marks.map(\.range), [NSRange(location: time.utf16.count + 1, length: 5)])
        }
    }

    func testATranslationHidesWhatTheMessageHides() throws {
        try cardContext { context, peer, _ in
            let source = "Код 48213, комната 7", text = "Code 48213, room 7", line = 0 ..< 18
            for (original, known, hidden) in [([], [], []), ([4 ..< 9], [5 ..< 10], [5 ..< 10]), ([4 ..< 9], [], [line]), ([4 ..< 9], [30 ..< 35], [line]), ([4 ..< 9, 19 ..< 20], [5 ..< 10], [line])] as [([Range<Int>], [Range<Int>], [Range<Int>])] {
                let marks = [original, known].map { $0.map { MessageTextEntity(range: $0, type: .Spoiler) } }
                let message = cardMessage(chat: peer, media: []).withUpdatedText(source).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: marks[0]), TranslationMessageAttribute(text: text, entities: marks[1], toLang: "en"), TranslationMessageAttribute(text: "", entities: [], toLang: "de")])
                XCTAssertEqual(message.attributes.translatedText(toLang: "en")?.entities.map(\.range), hidden)
                for (language, text, hidden, isPinned) in [("en", text, hidden, false), ("en", text, hidden, true), ("de", source, original, false)] {
                    let reply = ReplyModel(message: nil, replyMessageId: message.id, context: context, replyMessage: message, isPinned: isPinned, translate: .complete(toLang: language))
                    XCTAssertEqual(reply.messageSpans?.string, hidden.reduce(text) { $0.spoiler(NSRange($1)) })
                }
            }
        }
    }

    func testAVanishingPictureIsCalledThatWhereverItIsQuoted() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, interaction in
            let timer = AutoclearTimeoutMessageAttribute(timeout: viewOnceTimeout, countdownBeginTime: nil)
            for (media, line) in [(quotedPhoto as EngineRawMedia, "self-destructing photo"), (TelegramMediaExpiredContent(data: .image), "Expired photo")] {
                let picture = cardMessage(chat: peer, media: [media]).withUpdatedText("Hello").withUpdatedAttributes([timer]).withUpdatedAuthor(peer)
                let pinned = cardMessage(id: 2, chat: peer, media: [TelegramMediaAction(action: .pinnedMessageUpdated)], replyTo: picture)
                let texts = shortTexts(of: picture, pinned: pinned, context: context)
                XCTAssertEqual(Array(texts.dropLast()), Array(repeating: line, count: 3))
                XCTAssertFalse(texts[3].contains("Hello"), texts[3])
                XCTAssertNotNil(ChatLoomHistoryServiceItem.lifetimeMessage(in: bubbleTestEntry(picture, isRead: false)))
                XCTAssertFalse(chatHistoryCanSelect(picture))
            }
        }
    }

    func testABlockedMessageShowsItsReasonWhereverItIsQuoted() throws {
        applyMacEnglishStrings()
        try cardContext { context, peer, _ in
            defer { context.contentSettings = .default }
            let reason = "Not available in your country."
            let rule = RestrictedContentMessageAttribute(rules: [.init(platform: "all", reason: "copyright", text: reason)])
            let blocked = cardMessage(chat: peer, media: [quotedPhoto]).withUpdatedText("Hello").withUpdatedAttributes([rule]).withUpdatedAuthor(peer)
            let pinned = cardMessage(id: 2, chat: peer, media: [TelegramMediaAction(action: .pinnedMessageUpdated)], replyTo: blocked)
            func quoted() -> [String] {
                let reply = ReplyModel(message: nil, replyMessageId: blocked.id, context: context, replyMessage: blocked)
                XCTAssertEqual(reply.updatedMedia == nil, context.contentSettings == .default)
                return shortTexts(of: blocked, pinned: pinned, context: context)
            }
            let texts = quoted()
            XCTAssertEqual(Array(texts.dropLast()), [reason, reason, reason])
            XCTAssertTrue(texts[3].contains("pinned \"Not availabl"), texts[3])
            context.contentSettings = .init(ignoreContentRestrictionReasons: ["copyright"], addContentRestrictionReasons: [])
            XCTAssertEqual(quoted().filter { $0.contains("Hello") }.count, 4)
        }
    }

    func testGroupPreviewInvisibleRankPinnedAndPaidMessages() throws {
        try skipUnlessInvisibleTextHasNoWidth()
        applyMacEnglishStrings()
        let context = try sharedCardAccount()
        let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))
        let groupPeer = makeChatTestGroup(id: peerId, title: "Group", participantCount: 3)
        let author = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(3)), name: "Sender")
        let baseMsg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: [.Incoming], author: author, text: "Hello, group", attributes: [EditedMessageAttribute(date: 1_800_000_010, isHidden: false)], peers: EngineSimpleDictionary([peerId: groupPeer, author.id: author]))
        let history = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .history)
        let preview = ChatInteraction(chatLocation: .peer(peerId), context: context, mode: .preview)
        XCTAssertTrue(preview.disableSelectAbility)
        func describingLinks(_ text: NSAttributedString) -> NSAttributedString {
            let copy = NSMutableAttributedString(attributedString: text)
            text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in value.map { copy.addAttribute(.link, value: "\($0)", range: range) } }
            return copy
        }
        for render: ChatItemRenderType in [.bubble, .list] {
            let entry = ChatHistoryEntry.MessageEntry(baseMsg, baseMsg.index, true, render, .Full(rank: "Admin", rankType: .admin, header: .normal), nil, .init())
            let normalRow = try XCTUnwrap(prepareRows([entry], interaction: history).first as? ChatCompactTextItem)
            let previewRow = try XCTUnwrap(prepareRows([entry], interaction: preview).first as? ChatCompactTextItem)
            let nh = try XCTUnwrap(render == .list ? normalRow.listHeader : normalRow.chrome.header), ph = try XCTUnwrap(render == .list ? previewRow.listHeader : previewRow.chrome.header)
            XCTAssertEqual(describingLinks(ph.author.attributedString), describingLinks(nh.author.attributedString)); XCTAssertEqual(ph.badge?.attributedString, nh.badge?.attributedString)
            XCTAssertTrue(ph.badge != nil && previewRow.edit?.label != nil && previewRow.dateText?.string == normalRow.dateText?.string && previewRow.peer?.id == author.id && previewRow.geometry?.contentFrame == normalRow.geometry?.contentFrame)
            if render == .bubble {
                XCTAssertTrue(previewRow.canHasFloatingPhoto && previewRow.chrome.avatarInset > 0 && previewRow.chrome.avatarInset == normalRow.chrome.avatarInset && previewRow.leftInset == normalRow.leftInset)
            } else {
                XCTAssertEqual(try XCTUnwrap(previewRow.textRowLayout(width: previewRow.width)).chrome?.avatars.map(\.peer.id), [author.id])
            }
            for (rank, rankType, visible) in [("\u{3164}", AdminBadgeType.admin, false), ("\u{3164}", AdminBadgeType.none, false), ("Admin", AdminBadgeType.admin, true)] {
                let row = try XCTUnwrap(prepareRows([.MessageEntry(baseMsg, baseMsg.index, false, render, .Full(rank: rank, rankType: rankType, header: .normal), nil, .init())], interaction: history, width: 460).first as? ChatCompactTextItem)
                let header = try XCTUnwrap(render == .list ? row.listHeader : row.chrome.header)
                XCTAssertEqual(header.badge != nil, visible); XCTAssertEqual(header.badgeBox != nil, visible)
                XCTAssertEqual(try XCTUnwrap(row.textRowLayout(width: 460)).body.layout.attributedString.string, baseMsg.text)
            }
            let unnamed = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(4)), name: "\u{3164}")
            let unnamedMsg = makeChatTestMessage(stableId: 2, id: EngineMessage.Id(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 2), timestamp: 1_800_000_000, flags: [.Incoming], author: unnamed, text: "From a blank name", peers: EngineSimpleDictionary([peerId: groupPeer, unnamed.id: unnamed]))
            let unnamedRow = try XCTUnwrap(prepareRows([.MessageEntry(unnamedMsg, unnamedMsg.index, false, render, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: history, width: 460).first as? ChatCompactTextItem)
            XCTAssertEqual(try XCTUnwrap(unnamedRow.textRowLayout(width: 460)).body.layout.attributedString.string, unnamedMsg.text)
        }

        let pinnedPeerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(5))
        let pinnedPeer = user(pinnedPeerId, name: "Peer")
        let pinnedMsg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: pinnedPeerId, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, tags: [.pinned], author: pinnedPeer, text: "asdf", peers: EngineSimpleDictionary([pinnedPeerId: pinnedPeer]))
        let pinned = ChatInteraction(chatLocation: .peer(pinnedPeerId), context: context, mode: .pinned)
        XCTAssertTrue(ChatCompactChrome.supportsHistory(pinnedMsg, interaction: pinned) && ChatCompactChrome.historyMode(pinned))
        XCTAssertNotNil((prepareRows([.MessageEntry(pinnedMsg, pinnedMsg.index, true, .bubble, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())], interaction: pinned).first as? ChatCompactTextItem)?.dateText)

        let mikhail = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Mikhail"), me = user(context.peerId, name: "Me")
        let stars = StarsAmount(value: 1000, nanos: 0)
        let paidGroup = makeChatTestChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(3)), title: "Group", info: .group(.init(flags: [])), sendPaidMessageStars: stars)
        let intro = String(repeating: "Here is the message. ", count: 28) + "\n", body = intro + "Quoted text"
        let paidAttrs: [EngineMessage.Attribute] = [PaidStarsMessageAttribute(stars: stars, postponeSending: false), EditedMessageAttribute(date: 1_800_000_010, isHidden: false), TextEntitiesMessageAttribute(entities: [.init(range: intro.utf16.count..<body.utf16.count, type: .BlockQuote(isCollapsed: false))])]
        for (peer, sender, notice) in [(mikhail as EngineRawPeer, mikhail, "Mikhail paid 1000 Stars to send a message" as String?), (mikhail, me, "You paid 1000 Stars to send a message"), (paidGroup, mikhail, nil), (paidGroup, me, nil)] {
            var paidPeers: [EnginePeer.Id: EngineRawPeer] = [peer.id: peer]; paidPeers[sender.id] = sender
            let msg = makeChatTestMessage(stableId: 1, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000, flags: sender.id == me.id ? [] : [.Incoming], author: sender, text: body, attributes: paidAttrs, peers: EngineSimpleDictionary(paidPeers))
            let entries = messageEntries([EngineRawMessageHistoryEntry(message: msg, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))], location: .peer(peer.id), renderType: .bubble, timeDifference: 2, chatTheme: theme, accountPeerId: context.peerId)
            XCTAssertEqual(entries.map(\.isFakeMessage), notice == nil ? [false] : [true, false])
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
            for rows in [prepareRows(entries, interaction: interaction), prepareRows(entries, interaction: interaction, visibleRows: NSRange(location: 0, length: entries.count))] {
                let messages = rows.compactMap { $0 as? ChatCompactTextItem }, services = rows.compactMap { $0 as? ChatLoomHistoryServiceItem }
                XCTAssertEqual(services.map { $0.serviceText.attributedString.string }, notice.map { [$0] } ?? [])
                if let service = services.first { XCTAssertEqual(ChatLoomDrawnService.service(service, width: service.width)?.kind, .service) }
                let row = try XCTUnwrap(messages.first)
                let dateStr = try XCTUnwrap(row.date).attributedString.string
                XCTAssertTrue(row.message?.text == body && row.foldedBody != nil && !dateStr.isEmpty && row.edit?.label != nil)
                XCTAssertEqual(row.paid?.count.attributedString.string, notice == nil ? "1000" : nil)
            }
        }
    }

    func testPhotoAndAlbumVisualRowsAcrossHistoryModesAndCaptions() throws {
        let context = try sharedCardAccount()
        context.reactions.installAvailable(AvailableReactions(hash: 0, reactions: []))
        let peer = user(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Recipient"), author = user(context.peerId, name: "Sender")
        let reaction: MessageReaction.Reaction = .custom(1)
        let modeCases: [(ChatMode, Int32, Int32, EngineMessage.Flags)] = [
            (.history, Namespaces.Message.Cloud, 1_800_000_000, []), (.preview, Namespaces.Message.Cloud, 1_800_000_000, []),
            (.pinned, Namespaces.Message.Cloud, 1_800_000_000, []), (.scheduled, Namespaces.Message.ScheduledCloud, 1_800_000_000, []),
            (.scheduled, Namespaces.Message.ScheduledLocal, scheduleWhenOnlineTimestamp, [.Unsent])
        ]
        for (mode, ns, ts, flags) in modeCases {
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: mode)
            let attrs: [EngineMessage.Attribute] = (mode == .history || mode == .preview) ? [ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [.init(value: reaction, count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])] : []
            for render: ChatItemRenderType in [.bubble, .list] {
                let g = EngineMessage.GroupInfo(stableId: 2)
                let rows = prepareRows([photoEntry(1, peer: peer, author: author, namespace: ns, timestamp: ts, flags: flags, renderType: render, attributes: attrs), .groupedPhotos([2, 3].map { photoEntry($0, peer: peer, author: author, namespace: ns, timestamp: ts, flags: flags, renderType: render, group: g, attributes: attrs) }, groupInfo: g)], interaction: interaction).compactMap { $0 as? ChatCompactMediaItem }
                XCTAssertEqual(rows.map { $0.visualCells.count }.sorted(), [1, 2])
                for row in rows {
                    XCTAssertTrue(row.visualCells.allSatisfy { $0.parameters.automaticDownloadFunc($0.message) })
                    if !attrs.isEmpty, render == .bubble || row.visualCells.count == 1 {
                        XCTAssertEqual(row.reactionsLayout?.reactions.map(\.value.value), [reaction])
                        if mode == .preview {
                            row.messages.forEach { context.reactions.react($0.id, reaction: reaction, values: [reaction.toUpdate()]) }
                            row.reactionsLayout?.reactions.first?.action(reaction, false)
                            XCTAssertTrue(row.messages.allSatisfy { context.reactions.takeInteractive($0.id, reaction: reaction) != nil }, "A preview reaction must not change the message")
                        }
                    }
                    if mode == .scheduled { XCTAssertTrue(row.geometry.read == nil && row.sending == flags.contains(.Unsent) && !row.date.attributedString.string.isEmpty) }
                }
            }
        }

        let channelId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(2))
        let channel = makeChatTestChannel(id: channelId, title: "Photo Channel", info: .broadcast(.init(flags: [])))
        let chInteraction = ChatInteraction(chatLocation: .peer(channelId), context: context, mode: .history)
        let g = EngineMessage.GroupInfo(stableId: 12), ids = Array(Int32(1)...7), captions: [Int32: String] = [2: "First caption", 5: "Another caption"]
        for hasViews in [true, false] {
            let attrs: [EngineMessage.Attribute] = hasViews ? [ViewCountMessageAttribute(count: 101)] : []
            for render: ChatItemRenderType in [.bubble, .list] {
                let album = ChatHistoryEntry.groupedPhotos(ids.map { photoEntry($0, peer: channel, author: channel, namespace: Namespaces.Message.Cloud, timestamp: 1_800_000_000, flags: [.Incoming], renderType: render, group: g, attributes: attrs, text: captions[$0] ?? "") }, groupInfo: g)
                let row = try XCTUnwrap(prepareRows([album], interaction: chInteraction).first as? ChatCompactMediaItem)
                XCTAssertEqual(row.visualCells.map { $0.message.id.id }, ids)
                XCTAssertTrue(row.visualCells.allSatisfy { !$0.frame.isEmpty } && row.captionMessage?.id.id == 2 && row.caption?.attributedString.string == captions[2] && row.messages.first { $0.id.id == 5 }?.text == captions[5] && ((row.mediaChrome?.channel ?? row.listChrome?.channel) != nil) == hasViews)
            }
        }
    }

    func prepareRows(_ entries: [ChatHistoryEntry], interaction: ChatInteraction, visibleRows: NSRange? = nil, width: CGFloat = 460) -> [HostedRowItem] {
        let history = ChatHistoryView(originalView: nil, filteredEntries: entries.map { ChatWrappedEntry(appearance: .init(entry: $0, appearance: appAppearance), tag: nil, commentDiscussionGroupId: nil) }, theme: theme, locationInput: .init(content: .Initial(count: entries.count, scrollPosition: nil), chatLocation: interaction.chatLocation, tag: nil, id: 0))
        var rows: [HostedRowItem] = []
        ChatHistoryRowBuilder(from: nil, to: history, change: .init(type: .Initial(fadeIn: false)), opens: true, visible: visibleRows, size: CGSize(width: width, height: 500), interaction: interaction)
            .build { transition, _, _ in rows += transition.inserted.map(\.1) }
        return rows
    }

    func user(_ id: EnginePeer.Id, name: String) -> TelegramUser { makeChatTestUser(id: id, firstName: name) }

    private func photoEntry(_ id: Int32, peer: EngineRawPeer, author: EngineRawPeer, namespace: Int32, timestamp: Int32, flags: EngineMessage.Flags, renderType: ChatItemRenderType, group: EngineMessage.GroupInfo? = nil, attributes: [EngineMessage.Attribute] = [], text: String = "") -> ChatHistoryEntry {
        let image = TelegramMediaImage(imageId: EngineMedia.Id(namespace: Namespaces.Media.LocalImage, id: Int64(id)), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 480, height: 320), resource: LocalFileMediaResource(fileId: Int64(id)), progressiveSizes: [], immediateThumbnailData: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        var peers: [EnginePeer.Id: EngineRawPeer] = [peer.id: peer]; peers[author.id] = author
        let message = makeChatTestMessage(stableId: UInt32(id), id: EngineMessage.Id(peerId: peer.id, namespace: namespace, id: id), groupingKey: group.map { Int64($0.stableId) }, groupInfo: group, timestamp: timestamp, flags: flags, author: author, text: text, attributes: attributes, media: [image], peers: EngineSimpleDictionary(peers))
        return .MessageEntry(message, message.index, true, renderType, .Short(rank: nil, rankType: .none, header: .short), nil, .init())
    }
}

func openAccount(at root: String) throws -> MediaModeTestContext {
    let manager = OfflineAccount.manager(at: root), proxy = ProxyServerSettings(host: "127.0.0.1", port: 9, connection: .socks5(username: nil, password: nil))
    _ = updateProxySettingsInteractively(accountManager: manager, { _ in ProxySettings(enabled: true, servers: [proxy], activeServer: proxy, useForCalls: false) }).start()
    return MediaModeTestContext(account: try OfflineAccount.open(at: root, server: ReportingServer(), manager: manager).account, accountManager: manager)
}

enum OfflineRequests {
    static var received: ((NetworkEngineRequest) -> Void)?
    static var cancelled: ((NetworkEngineRequest) -> Void)?
}

private final class ReportingServer: OfflineServer {
    override func add(_ request: NetworkEngineRequest) -> Disposable {
        OfflineRequests.received?(request)
        guard let cancelled = OfflineRequests.cancelled else { return super.add(request) }
        return ActionDisposable { cancelled(request) }
    }
}

private final class ReadTopic: ChatLocationContextHolder {
    let location: ChatLocation
    init(_ location: ChatLocation) { self.location = location }
}

class MediaModeTestContext: AccountContextProtocol, SharedAccountContextProtocol, ChatThemesContextProviding, CaptureExclusionContextProviding, FetchManagerContextProviding, ReactionsContextProviding, DiceCacheContextProviding, InlineStickersContextProviding {
    let account: Account
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    lazy var engine = TelegramEngine(account: account)
    var chatEnvironment: LoomUIEnvironment {
        ChatLoomScreens.register()
        return LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    }
    var sharedContext: MediaModeTestContext { self }
    var peerId: EnginePeer.Id { account.peerId }
    var myPeer: EngineRawPeer?
    var playbackWindow: TestWindow?
    var hostWindow: PlatformWindow { if let playbackWindow { return playbackWindow }; fatalError() }
    var isPremium: Bool { false }
    var isSupport: Bool { false }
    var isExternal: Bool { true }
    var timeDifference: TimeInterval { 0 }
    var appConfiguration = AppConfiguration.defaultValue
    var limitConfiguration = LimitsConfiguration.defaultValue
    var peerNameColors: PeerNameColors { .defaultValue }
    var meUrlPrefix: String { "https://t.me/" }
    var meUrlDisplayPrefix: String { "t.me/" }
    var meUrlHost: String { "t.me" }
    var layout = LoomSplitState.dual { didSet { layoutHandler.set(layout) } }
    private let layoutHandler = ValuePromise<LoomSplitState>(ignoreRepeated: true)
    var timestamp: Int32 { Int32(Date().timeIntervalSince1970) }
    var contentSettings = ContentSettings.default
    var isCurrent: Bool { true }
    var recentlyUserPeerIds: Signal<[EnginePeer.Id], NoError> { .single([]) }
    let cancelGlobalSearch = ValuePromise<Bool>(false)
    weak var navigation: LoomNavigationHost?
    lazy var bindings = AccountContextBindings(rootNavigation: { [unowned self] in navigation! })
    var isFrozen: Bool { false }; var cloudThemeList: Signal<[TelegramTheme], NoError> { .single([]) }
    lazy var peerChannelMemberCategoriesContextsManager = PeerChannelMemberCategoriesContextsManager(engine, account: account)
    var premiumLimits: PremiumLimitConfig { PremiumLimitConfig(appConfiguration: appConfiguration) }
    var premiumOrder: PremiumPromoOrder { fatalError() }
    lazy var diceCache = DiceCache(engine: engine)
    let captureExclusionManager = CaptureExclusionManager()
    var autoplayMedia = AutoplayMediaPreferences.defaultSettings
    var chatThemes: Signal<[(ChatTheme, TelegramPresentationTheme)], NoError> { .single([]) }
    var layoutValue: Signal<LoomSplitState, NoError> { layoutHandler.get() }
    var isInGlobalSearch = false
    var stickerSettings: StickerSettings { .defaultSettings }
    var emojiGameInfo: EmojiGameInfo { fatalError() }
    var audioTranscriptionTrial: AudioTranscription.TrialState { .defaultValue }
    private let emptyInlinePacksContext = InlineStickersContext(unusedLimit: 0) { _ in .single([:]) }
    var inlinePacksContext: InlineStickersContext { emptyInlinePacksContext }
    var giftAuctionsManager: GiftAuctionsManager { fatalError() }
    var debug: Bool { false }
    var premiumProductsAndPrice: ([PremiumGiftProduct], (Int64, NSDecimalNumber)) { fatalError() }
    var emoticonThemes: [(ChatTheme, TelegramPresentationTheme)] { [] }
    var premiumIsBlocked: Bool { false }
    var contentConfig = ContentSettingsConfiguration.default
    lazy var fetchManager: FetchManager = FetchManagerImpl(engine: engine, storeManager: nil)
    var inAppPurchaseManager: any InAppPurchaseManagerProtocol { fatalError() }
    lazy var starsContext = engine.payments.peerStarsContext()
    lazy var tonContext = engine.payments.peerTonContext()
    var starsSubscriptionsContext: StarsSubscriptionsContext { fatalError() }
    lazy var reactions = Reactions(engine)
    let reactionSettings = ReactionSettings.default
    var activeSessionsContext: ActiveSessionsContext { fatalError() }
    lazy var blockedPeersContext = BlockedPeersContext(account: account, subject: .blocked)
    var webSessions: WebSessionsContext { fatalError() }
    var isKeyWindow: Signal<Bool, NoError> { .single(playbackWindow?.isKeyWindow == true) }
    var lockState = AppLockState() { didSet { lockHandler.set(lockState) } }
    var lockStates: Signal<AppLockState, NoError> { lockHandler.get() }
    private let lockHandler = ValuePromise(AppLockState(), ignoreRepeated: true)
    private(set) var reads: [(location: ChatLocation, index: EngineMessage.Index)] = []
    var appEncryptionValue: AppEncryptionParameters { fatalError() }
    var activeAccounts: Signal<(primary: Account?, accounts: [(AccountRecordId, Account, Int32)], currentAuth: UnauthorizedAccount?), NoError> { .never() }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { .never() }
    var baseSettings: BaseApplicationSettings { .defaultSettings }
    var baseApplicationSettings: Signal<BaseApplicationSettings, NoError> { .single(baseSettings) }
    var hasActiveCall: Bool { false }
    var callStatusBarMenuItems: (() -> [ContextMenuItem])?

    init(account: Account, accountManager: AccountManager<TelegramAccountManagerTypes>) {
        UITestBootstrap.install()
        (self.account, self.accountManager) = (account, accountManager)
    }

    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> EngineChatLocationInput { .peer(peerId: location.peerId, threadId: location.threadId) }
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<EngineMessage.Id?, NoError> { .single(nil) }
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError> { .single(0) }
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index) {
        let holder = location.threadId == nil ? nil : contextHolder.modify { $0 ?? ReadTopic(location) } as? ReadTopic
        reads.append((holder?.location ?? location, messageIndex))
    }
    func addRecentlyUsedPeer(peerId: EnginePeer.Id) {}
    func currencyContext(_ currency: CurrencyAmount.Currency) -> StarsContext { fatalError() }
    func isLite(_ key: LiteModeKey) -> Bool { false }
    func beginNewAuth(testingEnvironment: Bool) {}
    func switchToAccount(id: AccountRecordId, action: LaunchNavigation?) {}
    func dropCrossCall() {}
    func endCurrentCall() -> Signal<Bool, NoError> { .single(false) }
    func endGroupCall(terminate: Bool) -> Signal<Bool, NoError> { .single(false) }
    func updateStatusBarImage(_ image: LoomPixelImage?, isTemplate: Bool) {}
}
