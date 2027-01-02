import Foundation
import PlatformServices
import TelegramCore
import XCTest
@testable import ChatExport

final class ChatExportHtmlWriterTests: XCTestCase {
    func testInitialsKeepTheFirstTwoNamesOrFallbackCharacter() {
        for (name, initials) in [("", ""), ("   ", " "), ("ада", "А"), ("  ana   ángel Clark", "AÁ"), ("👩‍💻 coder", "👩‍💻C")] {
            XCTAssertEqual(initialsFor(name), initials, name)
        }
    }

    func testExportPreservesPaginationGroupingAndEscaping() throws {
        let directory = try makeExportDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "A & <B>", initials: "<A>", subtitle: "2 \"people\"", messagesPerPage: 2)
        let timestamp: Int32 = 1_700_000_000
        let author = EnginePeer.Id(1)
        var message = ExportMessageModel(
            id: 1, timestamp: timestamp, authorId: author, authorName: "{{title}} & <A>",
            colorIndex: 1, initials: "<A>", textHtml: "<b>Rendered text</b>", forwardedFrom: "B & C",
            replyToId: 20, viaBot: "bot<1>", editedSuffix: "<edited>",
            media: [
                .photo(src: "a&b.jpg", width: 640, height: 480),
                .webpage(siteName: "Site & Co", title: "<Preview>", text: nil, url: "invalid:example", photo: nil, accent: nil),
                .poll(question: "Choice <A>?", options: ["A & B", "C"], total: "2 votes", closed: true, anonymous: true),
            ],
            reactions: [("<3", 2)], signature: "Signed & sealed"
        )
        try writer.begin()
        try writer.appendMessage(message)
        message.id = 2
        message.timestamp += 1
        try writer.appendMessage(message)
        try writer.appendService(id: 3, html: "<i>Service text</i>", timestamp: timestamp + 2)
        let firstPage = try writer.finish()

        XCTAssertEqual(firstPage.lastPathComponent, "messages.html")
        let first = try String(contentsOf: firstPage, encoding: .utf8)
        let second = try String(contentsOf: directory.appendingPathComponent("messages2.html"), encoding: .utf8)

        XCTAssertTrue(first.contains("<title>A &amp; &lt;B&gt;</title>"))
        XCTAssertTrue(first.contains("<div class=\"subtitle details\">2 &quot;people&quot;</div>"))
        XCTAssertTrue(first.contains("<bdi>{{title}} &amp; &lt;A&gt;</bdi> <span class=\"details\">via @bot&lt;1&gt;</span>"))
        XCTAssertTrue(first.contains("class=\"message default clearfix joined\" id=\"message2\""))
        XCTAssertTrue(first.contains("href=\"#go_to_message20\" onclick=\"return GoToMessage(20)\""))
        XCTAssertTrue(first.contains("<b>Rendered text</b>"))
        XCTAssertTrue(first.contains("src=\"a&amp;b.jpg\" style=\"width: 320px; height: 240px\""))
        XCTAssertTrue(first.contains("<div class=\"webpage_preview clearfix\">"))
        XCTAssertFalse(first.contains("href=\"invalid:example\""))
        XCTAssertTrue(first.contains("Anonymous poll, Final results"))
        XCTAssertTrue(first.contains("<span class=\"emoji\">&lt;3</span><span class=\"count\">2</span>"))
        XCTAssertTrue(first.contains("<a href=\"messages2.html\">Next messages</a>"))
        XCTAssertTrue(second.contains("<a href=\"messages.html\">Previous messages</a>"))
        XCTAssertTrue(second.contains("class=\"message service\" id=\"message3\""))
        XCTAssertTrue(second.contains("<i>Service text</i>"))
        XCTAssertFalse(second.contains("Next messages"))
    }

    func testEveryPageShowsTheFirstDateInTheAppLanguage() throws {
        defer { SystemLanguage.refresh() }
        SystemLanguage.refresh(SystemLanguage(preferred: ["ru-RU"], hours: "h23"))
        let directory = try makeExportDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat", messagesPerPage: 2)
        var message = ExportMessageModel(id: 1, timestamp: 1_700_000_000, authorName: "A", initials: "A")
        try writer.begin()
        for id in 1 ... 5 {
            message.id = Int32(id)
            try writer.appendMessage(message)
        }
        _ = try writer.finish()
        let day = Calendar(identifier: .gregorian).component(.day, from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))

        for name in ["messages.html", "messages2.html", "messages3.html"] {
            let page = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            XCTAssertEqual(page.components(separatedBy: "\n\(day) November 2023\n").count, 2, name)
            XCTAssertTrue(page.contains("title=\"\(day) November 2023, "), name)
        }
    }

    func testDatesUseTheGivenLocale() throws {
        for (identifier, month) in [("ru-RU", "ноября"), ("de-DE", "November"), ("fr-FR", "novembre"), ("ja-JP", "11月"), ("en-RU@hours=h12", "November")] {
            let directory = try makeExportDirectory()
            let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat", locale: Locale(identifier: identifier))
            try writer.begin()
            try writer.appendMessage(ExportMessageModel(id: 1, timestamp: 1_700_000_000, authorName: "A", initials: "A"))
            let page = try String(contentsOf: writer.finish(), encoding: .utf8)
            let day = Calendar(identifier: .gregorian).component(.day, from: Date(timeIntervalSince1970: 1_700_000_000))

            XCTAssertTrue(page.contains("\n\(day) \(month) 2023\n"), identifier)
            XCTAssertTrue(page.contains("title=\"\(day) \(month) 2023, "), identifier)
            if identifier.hasSuffix("h12") { XCTAssertNotNil(page.range(of: #":\d\d\s*[ap]m""#, options: [.regularExpression, .caseInsensitive])) }
        }
    }

    func testAPollSaysWhetherItIsAnonymous() throws {
        for (publicity, details) in [(TelegramMediaPollPublicity.anonymous, "Anonymous poll"), (.public, "Poll")] {
            let poll = TelegramMediaPoll(
                pollId: EngineMedia.Id(namespace: 0, id: 1), publicity: publicity, kind: .poll(multipleAnswers: false), text: "Lunch?", textEntities: [],
                options: [], correctAnswers: nil,
                results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0
            )
            let page = try String(decoding: exportedPage(textHtml: "", media: [.poll(poll)]), as: UTF8.self)
            XCTAssertTrue(page.contains("<div class=\"question bold\"><bdi>Lunch?</bdi></div>\n<div class=\"details\">\(details)</div>"))
        }
    }

    func testChecklistKeepsTitleItemsAndCompletion() throws {
        let todo = TelegramMediaTodo(
            flags: [], text: "Trip <b>&", textEntities: [],
            items: [.init(text: "Book <b>&", entities: [], id: 5), .init(text: "Pack", entities: [], id: 9)],
            completions: [.init(id: 5, date: 0, completedBy: EnginePeer.Id(1))]
        )
        let media = ExportMediaRender.checklist(todo)
        let page = try String(decoding: exportedPage(textHtml: "", media: [media]), as: UTF8.self)
        XCTAssertTrue(page.contains("<div class=\"question bold\"><bdi>Trip &lt;b&gt;&amp;</bdi></div>\n<div class=\"details\">Checklist</div>"))
        XCTAssertTrue(page.contains("<div class=\"answer\">&#9745; <bdi>Book &lt;b&gt;&amp;</bdi></div>\n<div class=\"answer\">&#9744; <bdi>Pack</bdi></div>"))

        guard case let .checklist(title, items) = media else { return XCTFail() }
        let json = ChatExportHtmlWriter.checklistJSON(title: title, items: items)
        XCTAssertEqual(json as NSDictionary, ["todo_list": ["title": "Trip <b>&", "answers": [
            ["text": "Book <b>&", "completed": true], ["text": "Pack", "completed": false],
        ]]])
    }

    func testMediaWithoutAnExporterLeavesAPlaceholder() throws {
        let messageId = EngineMessage.Id(peerId: EnginePeer.Id(1), namespace: 0, id: 1)
        let media: [EngineMedia] = [
            .paidContent(TelegramMediaPaidContent(amount: 50, extendedMedia: [.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)])),
            .story(TelegramMediaStory(storyId: EngineStoryId(peerId: EnginePeer.Id(1), id: 1), isMention: false)),
            .giveaway(TelegramMediaGiveaway(flags: [], channelPeerIds: [], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 0, prizeDescription: nil)),
            .giveawayResults(TelegramMediaGiveawayResults(flags: [], launchMessageId: messageId, additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: 2, unclaimedCount: 0, prize: .premium(months: 3), untilDate: 0, prizeDescription: nil)),
            .game(TelegramMediaGame(gameId: 1, accessHash: 1, name: "cars", title: "Cars", description: "Race", image: nil, file: nil)),
            .widget(TelegramMediaWidget(width: 0, height: 0, payload: Data())),
            .expiredContent(TelegramMediaExpiredContent(data: .image)),
            .unsupported(TelegramMediaUnsupported()),
        ]
        let placeholders = media.map(chatExportPlaceholder)
        let objects = placeholders.compactMap { render -> NSDictionary? in
            guard case let .unsupported(title, status) = render else { return nil }
            return ChatExportHtmlWriter.unsupportedJSON(title: title, status: status) as NSDictionary
        }
        XCTAssertEqual(objects, [
            ["media_type": "unsupported", "title": "Paid media", "status": "Items: 1, Stars: 50"],
            ["media_type": "unsupported", "title": "Story"],
            ["media_type": "unsupported", "title": "Giveaway", "status": "Winners: 3"],
            ["media_type": "unsupported", "title": "Giveaway results", "status": "Winners: 2"],
            ["media_type": "unsupported", "title": "Cars", "status": "Race"],
            ["media_type": "unsupported", "title": "Widget"],
            ["media_type": "unsupported", "title": "Expired media"],
            ["media_type": "unsupported", "title": "Unsupported media"],
        ])
        let page = try String(decoding: exportedPage(textHtml: "", media: placeholders), as: UTF8.self)
        XCTAssertTrue(page.contains("Paid media"))
        XCTAssertTrue(page.contains("Giveaway results"))
    }

    func testLargeMultibyteMessageKeepsItsExactBytes() throws {
        let marker = "0123456789"
        let text = String(repeating: "Ж字🌍é", count: 200_000)
        let expected = try String(decoding: exportedPage(textHtml: marker), as: UTF8.self)
        XCTAssertEqual(expected.components(separatedBy: marker).count, 2)
        let page = try exportedPage(textHtml: text)
        XCTAssertTrue(page == Data(expected.replacingOccurrences(of: marker, with: text).utf8))
    }

    func testFailedWriteThrowsAndCannotFinishTheExport() throws {
        let directory = try makeExportDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Чат")
        try writer.begin()
        let url = directory.appendingPathComponent("messages.html")
        let written = try Data(contentsOf: url)
        try writer.withReadOnlyOutput(at: url) {
            for attempt in [{ try writer.appendService(id: 1, html: "Ж🌍", timestamp: 0) }, { _ = try writer.finish() }] {
                XCTAssertThrowsError(try attempt()) { assertExportWriteDenied($0) }
            }
        }
        XCTAssertNil(writer.handle)
        XCTAssertEqual(try Data(contentsOf: url), written)
    }

    func testMissingHandleThrows() throws {
        let writer = ChatExportHtmlWriter(baseURL: try makeExportDirectory(), chatName: "Чат")
        XCTAssertThrowsError(try writer.finish()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteUnknown) }
        try writer.begin()
        _ = try writer.finish()
        XCTAssertThrowsError(try writer.finish()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteUnknown) }
    }

    func testLocalLinksEncodeHashAndPercentInNames() throws {
        let directory = try makeExportDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat")
        try writer.begin()
        try writer.appendMessage(ExportMessageModel(id: 1, timestamp: 0, authorName: "A", initials: "A", media: [
            .file(src: "files/1_Invoice #12%20 #️⃣.pdf", thumb: nil, title: "File", status: ""),
            .video(thumb: "thumbs/thumb.jpg", src: "video_files/1_#.mp4", duration: nil, width: nil, height: nil),
            .sticker(src: "stickers/1_#.webp", thumb: nil, width: nil, height: nil, emoji: nil),
            .location(latitude: 1, longitude: 2, title: "Place", address: nil),
        ]))
        let page = try String(contentsOf: writer.finish(), encoding: .utf8)
        XCTAssertTrue(page.contains("href=\"files/1_Invoice %2312%2520 %23\u{fe0f}\u{20e3}.pdf\""))
        XCTAssertTrue(page.contains("href=\"video_files/1_%23.mp4\""))
        XCTAssertTrue(page.contains("src=\"stickers/1_%23.webp\""))
        XCTAssertTrue(page.contains("href=\"https://maps.google.com/?q=1.0,2.0\""))
    }

    func testEntitiesAndInstantPageForwardToRust() {
        XCTAssertEqual(ChatExportHtmlWriter.renderEntities(text: "", entities: []), "")
        XCTAssertEqual(ChatExportHtmlWriter.renderEntities(text: "hi", entities: [MessageTextEntity(range: 0 ..< 2, type: .Bold)]), "<strong>hi</strong>")
        let page = InstantPage(blocks: [.paragraph(.plain("ok"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
        XCTAssertEqual(ChatExportHtmlWriter.renderInstantPage(page) { _ in "" }, "<p>ok</p>\n")
        XCTAssertEqual(ChatExportHtmlWriter.instantPageText(page), "ok")
    }

    func testReplyToAnotherChatDoesNotLinkToAMessageOfThisChat() throws {
        let chat = EnginePeer.Id(1)
        let other = EnginePeer.Id(2)
        for target in [chat, other] {
            let replyTo = EngineMessage.Id(peerId: target, namespace: Namespaces.Message.Cloud, id: 20)
            let writer = ChatExportHtmlWriter(baseURL: try makeExportDirectory(), chatName: "Chat")
            try writer.begin()
            try writer.appendMessage(ExportMessageModel(id: 21, timestamp: 1_700_000_000, authorName: "A", initials: "A", textHtml: "Reply", replyToId: replyTo.id, replyToPeerId: chatExportReplyPeerId(replyTo, in: chat)))
            let html = try String(contentsOf: writer.finish(), encoding: .utf8)
            XCTAssertEqual(html.contains("GoToMessage(20)"), target == chat)
            XCTAssertEqual(html.contains("In reply to a message in another chat"), target == other)
        }
        XCTAssertNil(chatExportReplyPeerId(nil, in: chat))
    }

    func testSameMessageNumberBeforeAndAfterTheGroupUpgradeStaysDistinct() {
        let supergroup = EnginePeer.Id(1)
        let group = EnginePeer.Id(2)
        let current = EngineMessage.Id(peerId: supergroup, namespace: Namespaces.Message.Cloud, id: 20)
        let migrated = EngineMessage.Id(peerId: group, namespace: Namespaces.Message.Cloud, id: 20)
        XCTAssertEqual(chatExportMessageId(current, in: supergroup), 20)
        XCTAssertEqual(chatExportMessageId(migrated, in: supergroup), -20)
    }

    func testJsonPeerIdsAreTelegramIds() {
        let user = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(7_000_000_000))
        let channel = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1_234_567_890))
        XCTAssertEqual(chatExportPeerId(user), 7_000_000_000)
        XCTAssertEqual(chatExportPeerId(channel), 1_234_567_890)
        let mention = MessageTextEntity(range: 0 ..< 3, type: .TextMention(peerId: user))
        let runs = ChatExportHtmlWriter.textEntitiesJSON(text: "Ann", entities: [mention])
        XCTAssertEqual(runs.first?["user_id"] as? Int64, 7_000_000_000)
    }

    func testExportKeepsTheAuthorSignatureAndInlineBot() throws {
        let botId = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(7))
        let bot = TelegramUser(id: botId, accessHash: nil, firstName: "Bot", lastName: nil, username: "gif", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let attributes: [EngineMessage.Attribute] = [InlineBotMessageAttribute(peerId: botId, title: nil), AuthorSignatureMessageAttribute(signature: "Editor")]
        let viaBot = chatExportViaBot(attributes, peers: EngineSimpleDictionary([botId: bot]))
        XCTAssertEqual(viaBot, "gif")
        XCTAssertEqual(chatExportSignature(attributes), "Editor")

        let writer = ChatExportHtmlWriter(baseURL: try makeExportDirectory(), chatName: "Chat")
        try writer.begin()
        for (index, via) in [nil, viaBot].enumerated() {
            try writer.appendMessage(ExportMessageModel(id: Int32(index + 1), timestamp: 1_700_000_000, authorId: EnginePeer.Id(1), authorName: "A", initials: "A", textHtml: "Text", viaBot: via))
        }
        let html = try String(contentsOf: writer.finish(), encoding: .utf8)
        XCTAssertTrue(html.contains("via @gif"))
    }

    private func exportedPage(textHtml: String, media: [ExportMediaRender] = []) throws -> Data {
        let writer = ChatExportHtmlWriter(baseURL: try makeExportDirectory(), chatName: "Чат")
        try writer.begin()
        try writer.appendMessage(ExportMessageModel(id: 1, timestamp: 1_700_000_000, authorName: "A", initials: "A", textHtml: textHtml, media: media))
        return try Data(contentsOf: writer.finish())
    }
}
