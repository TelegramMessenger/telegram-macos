import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import ChatExport

final class ChatExportHtmlWriterTests: XCTestCase {
    func testExportPreservesPaginationGroupingAndEscaping() throws {
        let directory = try makeDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "A & <B>", initials: "<A>", subtitle: "2 \"people\"", messagesPerPage: 2)
        let timestamp: Int32 = 1_700_000_000
        let author = PeerId(1)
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
        XCTAssertTrue(first.contains("{{title}} &amp; &lt;A&gt; <span class=\"details\">via @bot&lt;1&gt;</span>"))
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

    func testReplyLinkOpensThePageOfTheTargetMessage() throws {
        let directory = try makeDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat", messagesPerPage: 2)
        var message = ExportMessageModel(
            id: 2, timestamp: 1_700_000_000, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "",
            forwardedFrom: nil, replyToId: 1, viaBot: nil, editedSuffix: nil, media: [], reactions: [], signature: nil
        )
        try writer.begin()
        try writer.appendService(id: 1, html: "Service", timestamp: message.timestamp)
        try writer.appendMessage(message)
        message.id = 3
        try writer.appendMessage(message)
        let first = try String(contentsOf: writer.finish(), encoding: .utf8)
        let second = try String(contentsOf: directory.appendingPathComponent("messages2.html"), encoding: .utf8)

        XCTAssertTrue(first.contains("<a href=\"#go_to_message1\" onclick=\"return GoToMessage(1)\">this message</a>"))
        XCTAssertTrue(second.contains("<a href=\"messages.html#go_to_message1\">this message</a>"))
    }

    func testEveryPageShowsTheDateOfItsFirstMessage() throws {
        let directory = try makeDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat", messagesPerPage: 2, locale: Locale(identifier: "en_US"))
        var message = ExportMessageModel(
            id: 1, timestamp: 1_700_000_000, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "",
            forwardedFrom: nil, replyToId: nil, viaBot: nil, editedSuffix: nil, media: [], reactions: [], signature: nil
        )
        try writer.begin()
        for id in 1 ... 5 {
            message.id = Int32(id)
            try writer.appendMessage(message)
        }
        _ = try writer.finish()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "d MMMM yyyy"
        let date = formatter.string(from: Date(timeIntervalSince1970: TimeInterval(message.timestamp)))

        for name in ["messages.html", "messages2.html", "messages3.html"] {
            let page = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            XCTAssertEqual(page.components(separatedBy: "\n\(date)\n").count, 2, name)
        }
    }

    func testDatesUseTheLanguageOfTheSystem() throws {
        for (identifier, month) in [("ru-RU", "ноября"), ("de-DE", "November"), ("fr-FR", "novembre"), ("ja-JP", "11月")] {
            let directory = try makeDirectory()
            let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat", locale: Locale(identifier: identifier))
            try writer.begin()
            try writer.appendMessage(ExportMessageModel(
                id: 1, timestamp: 1_700_000_000, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "",
                forwardedFrom: nil, replyToId: nil, viaBot: nil, editedSuffix: nil, media: [], reactions: [], signature: nil
            ))
            let page = try String(contentsOf: writer.finish(), encoding: .utf8)
            let day = Calendar(identifier: .gregorian).component(.day, from: Date(timeIntervalSince1970: 1_700_000_000))

            XCTAssertTrue(page.contains("\n\(day) \(month) 2023\n"), identifier)
            XCTAssertTrue(page.contains("title=\"\(day) \(month) 2023, "), identifier)
        }
    }

    func testAnimatedStickersShowTheirPreviewImage() throws {
        let writer = ChatExportHtmlWriter(baseURL: try makeDirectory(), chatName: "Chat")
        try writer.begin()
        try writer.appendMessage(ExportMessageModel(
            id: 1, timestamp: 1_700_000_000, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "",
            forwardedFrom: nil, replyToId: nil, viaBot: nil, editedSuffix: nil,
            media: [
                .sticker(src: "stickers/a.tgs", thumb: "thumbs/a.jpg", width: 512, height: 512, emoji: nil),
                .sticker(src: "stickers/b.webm", thumb: "thumbs/b.jpg", width: 512, height: 512, emoji: nil),
                .sticker(src: "stickers/c.webp", thumb: "thumbs/c.jpg", width: 512, height: 512, emoji: nil),
                .sticker(src: "stickers/d.tgs", thumb: nil, width: 512, height: 512, emoji: nil),
            ],
            reactions: [], signature: nil
        ))
        let page = try String(contentsOf: writer.finish(), encoding: .utf8)

        XCTAssertTrue(page.contains("<a class=\"sticker_file_wrap clearfix pull_left\" href=\"stickers/a.tgs\"><img class=\"sticker\" src=\"thumbs/a.jpg\""))
        XCTAssertTrue(page.contains("<a class=\"sticker_wrap clearfix pull_left\" href=\"stickers/b.webm\"><img class=\"sticker\" src=\"thumbs/b.jpg\""))
        XCTAssertTrue(page.contains("<a class=\"sticker_wrap clearfix pull_left\" href=\"stickers/c.webp\"><img class=\"sticker\" src=\"stickers/c.webp\""))
        XCTAssertTrue(page.contains("href=\"stickers/d.tgs\""))
        XCTAssertFalse(page.contains("src=\"stickers/d.tgs\""))
    }

    func testAPollSaysWhetherItIsAnonymous() throws {
        for (publicity, details) in [(TelegramMediaPollPublicity.anonymous, "Anonymous poll"), (.public, "Poll")] {
            let poll = TelegramMediaPoll(
                pollId: MediaId(namespace: 0, id: 1), publicity: publicity, kind: .poll(multipleAnswers: false), text: "Lunch?", textEntities: [],
                options: [], correctAnswers: nil,
                results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false),
                isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0
            )
            let page = try String(decoding: exportedPage(textHtml: "", media: [.poll(poll)]), as: UTF8.self)
            XCTAssertTrue(page.contains("<div class=\"question bold\">Lunch?</div>\n<div class=\"details\">\(details)</div>"))
        }
    }

    func testChecklistKeepsTitleItemsAndCompletion() throws {
        let todo = TelegramMediaTodo(
            flags: [], text: "Trip <b>&", textEntities: [],
            items: [.init(text: "Book <b>&", entities: [], id: 5), .init(text: "Pack", entities: [], id: 9)],
            completions: [.init(id: 5, date: 0, completedBy: PeerId(1))]
        )
        let media = ExportMediaRender.checklist(todo)
        let page = try String(decoding: exportedPage(textHtml: "", media: [media]), as: UTF8.self)
        XCTAssertTrue(page.contains("<div class=\"question bold\">Trip &lt;b&gt;&amp;</div>\n<div class=\"details\">Checklist</div>"))
        XCTAssertTrue(page.contains("<div class=\"answer\">&#9745; Book &lt;b&gt;&amp;</div>\n<div class=\"answer\">&#9744; Pack</div>"))

        guard case let .checklist(title, items) = media else { return XCTFail() }
        let json = ChatExportHtmlWriter.checklistJSON(title: title, items: items)
        XCTAssertEqual(json as NSDictionary, ["todo_list": ["title": "Trip <b>&", "answers": [
            ["text": "Book <b>&", "completed": true], ["text": "Pack", "completed": false],
        ]]])
    }

    func testMediaWithoutAnExporterLeavesAPlaceholder() throws {
        let messageId = MessageId(peerId: PeerId(1), namespace: 0, id: 1)
        let media: [Media] = [
            TelegramMediaPaidContent(amount: 50, extendedMedia: [.preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)]),
            TelegramMediaStory(storyId: StoryId(peerId: PeerId(1), id: 1), isMention: false),
            TelegramMediaGiveaway(flags: [], channelPeerIds: [], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 0, prizeDescription: nil),
            TelegramMediaGiveawayResults(flags: [], launchMessageId: messageId, additionalChannelsCount: 0, winnersPeerIds: [], winnersCount: 2, unclaimedCount: 0, prize: .premium(months: 3), untilDate: 0, prizeDescription: nil),
            TelegramMediaGame(gameId: 1, accessHash: 1, name: "cars", title: "Cars", description: "Race", image: nil, file: nil),
            TelegramMediaWidget(width: 0, height: 0, payload: Data()),
            TelegramMediaExpiredContent(data: .image),
            TelegramMediaUnsupported(),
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
        let directory = try makeDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Чат")
        try writer.begin()
        let url = directory.appendingPathComponent("messages.html")
        let written = try Data(contentsOf: url)
        let output = try OpenOutput(url, writer: writer)
        try output.makeUnwritable()
        for attempt in [{ try writer.appendService(id: 1, html: "Ж🌍", timestamp: 0) }, { _ = try writer.finish() }] {
            XCTAssertThrowsError(try attempt()) { error in
                #if os(Windows)
                XCTAssertEqual((error as? CocoaError)?.code, .fileWriteNoPermission)
                #else
                XCTAssertEqual((error as NSError).domain, NSPOSIXErrorDomain)
                XCTAssertEqual((error as NSError).code, Int(EBADF))
                #endif
            }
        }
        XCTAssertEqual(try Data(contentsOf: url), written)
    }

    func testMissingHandleThrows() throws {
        let writer = ChatExportHtmlWriter(baseURL: try makeDirectory(), chatName: "Чат")
        XCTAssertThrowsError(try writer.finish()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteUnknown) }
        try writer.begin()
        _ = try writer.finish()
        XCTAssertThrowsError(try writer.finish()) { XCTAssertEqual(($0 as? CocoaError)?.code, .fileWriteUnknown) }
    }

    func testLocalLinksEncodeHashAndPercentInNames() throws {
        let directory = try makeDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat")
        try writer.begin()
        try writer.appendMessage(ExportMessageModel(
            id: 1, timestamp: 0, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "",
            forwardedFrom: nil, replyToId: nil, viaBot: nil, editedSuffix: nil,
            media: [
                .file(src: "files/1_Invoice #12%20 #️⃣.pdf", thumb: nil, title: "File", status: ""),
                .video(thumb: "thumbs/thumb.jpg", src: "video_files/1_#.mp4", duration: nil, width: nil, height: nil),
                .sticker(src: "stickers/1_#.webp", thumb: nil, width: nil, height: nil, emoji: nil),
                .location(latitude: 1, longitude: 2, title: "Place", address: nil),
            ],
            reactions: [], signature: nil
        ))
        let page = try String(contentsOf: writer.finish(), encoding: .utf8)
        XCTAssertTrue(page.contains("href=\"files/1_Invoice %2312%2520 %23\u{fe0f}\u{20e3}.pdf\""))
        XCTAssertTrue(page.contains("href=\"video_files/1_%23.mp4\""))
        XCTAssertTrue(page.contains("src=\"stickers/1_%23.webp\""))
        XCTAssertTrue(page.contains("href=\"https://maps.google.com/?q=1.0,2.0\""))
    }

    func testEntitiesHtmlAndJsonSegmentationAndEscaping() {
        XCTAssertEqual(ChatExportHtmlWriter.renderEntities(text: "", entities: []), "")
        XCTAssertTrue(ChatExportHtmlWriter.textEntitiesJSON(text: "", entities: []).isEmpty)

        let text = "Hi <b>\n@user #tag'\" /cmd\\x example.com\nlet x = 1\n"
        let entities: [MessageTextEntity] = [
            MessageTextEntity(range: 0 ..< 6, type: .Bold),
            MessageTextEntity(range: 3 ..< 6, type: .Italic),
            MessageTextEntity(range: 7 ..< 12, type: .Mention),
            MessageTextEntity(range: 13 ..< 19, type: .Hashtag),
            MessageTextEntity(range: 20 ..< 26, type: .BotCommand),
            MessageTextEntity(range: 27 ..< 38, type: .Url),
            MessageTextEntity(range: 39 ..< 48, type: .Pre(language: "swift\"1")),
        ]
        let html = ChatExportHtmlWriter.renderEntities(text: text, entities: entities)
        XCTAssertTrue(html.contains("<strong>Hi </strong><strong><em>&lt;b&gt;</em></strong><br>"))
        XCTAssertTrue(html.contains("<a href=\"https://t.me/user\">@user</a>"))
        XCTAssertTrue(html.contains("ShowHashtag('tag\\&#39;\\&quot;')"))
        XCTAssertTrue(html.contains("ShowBotCommand('cmd\\\\x')"))
        XCTAssertTrue(html.contains("<a href=\"http://example.com\">example.com</a>"))
        XCTAssertTrue(html.contains("<pre><code class=\"language-swift&quot;1\">let x = 1</code></pre>"))

        let runs = ChatExportHtmlWriter.textEntitiesJSON(text: text, entities: entities)
        XCTAssertEqual(runs.count, 13)
        XCTAssertEqual(runs[0]["type"] as? String, "bold")
        XCTAssertEqual(runs[1]["type"] as? String, "italic")
        XCTAssertEqual(runs[3]["type"] as? String, "mention")
        XCTAssertEqual(runs[11]["type"] as? String, "pre")
        XCTAssertEqual(runs[11]["language"] as? String, "swift\"1")

        XCTAssertEqual(ChatExportHtmlWriter.escapePlain("a&b<c>\"d\r\ne", convertNewlines: true), "a&amp;b&lt;c&gt;&quot;d<br>e")
        XCTAssertEqual(ChatExportHtmlWriter.escapeAttribute("a&\"'<"), "a&amp;&quot;&#39;&lt;")
        XCTAssertEqual(Array(ChatExportHtmlWriter.escapeAttribute("\"\u{301}'\u{338}<\u{338}").unicodeScalars), Array("&quot;\u{301}&#39;\u{338}&lt;\u{338}".unicodeScalars))
        XCTAssertEqual(ChatExportHtmlWriter.escapeJavaScriptString("'\u{301}\r\n"), "\\'\u{301}\\r\\n")
        XCTAssertNil(ChatExportHtmlWriter.safeHref("javascript:\u{E33}=1"))
        XCTAssertEqual(ChatExportHtmlWriter.escapeJavaScriptString("a'\"\\\n\r<>\u{2028}\u{2029}"), "a\\'\\\"\\\\\\n\\r\\x3C\\x3E\\u2028\\u2029")
        XCTAssertEqual(ChatExportHtmlWriter.safeHref("https://t.me/a"), "https://t.me/a")
        XCTAssertNil(ChatExportHtmlWriter.safeHref("javascript:alert(1)"))
        XCTAssertEqual(ChatExportHtmlWriter.safeHref("relative/path.html"), "relative/path.html")
    }

    func testFormattedQuoteStaysInOneBlockquote() {
        let entities: [MessageTextEntity] = [
            MessageTextEntity(range: 0 ..< 13, type: .BlockQuote(isCollapsed: false)),
            MessageTextEntity(range: 4 ..< 8, type: .Bold),
            MessageTextEntity(range: 9 ..< 13, type: .TextUrl(url: "https://t.me/a")),
            MessageTextEntity(range: 13 ..< 17, type: .BlockQuote(isCollapsed: false)),
        ]
        XCTAssertEqual(
            ChatExportHtmlWriter.renderEntities(text: "see this pagenext end", entities: entities),
            "<blockquote>see <strong>this</strong> <a href=\"https://t.me/a\">page</a></blockquote><blockquote>next</blockquote> end"
        )
    }

    func testInstantPageBlocksAndRichTextHtml() {
        let page = InstantPage(
            blocks: [
                .title(.plain("T & <1>")),
                .subtitle(.bold(.plain("Sub"))),
                .subheader(.italic(.plain("Sub2"))),
                .heading(text: .plain("H"), level: 9),
                .thinking(.plain("Think")),
                .footer(.plain("Foot")),
                .authorDate(author: .plain("Author"), date: 0),
                .authorDate(author: .empty, date: 0),
                .preformatted(text: .plain("a < b"), language: nil),
                .formula(latex: "x > y"),
                .divider,
                .paragraph(.concat([
                    .url(text: .plain("ok"), url: "https://t.me/\"x", webpageId: nil),
                    .url(text: .plain("bad"), url: "javascript:x", webpageId: nil),
                    .anchor(text: .plain("A"), name: "n"),
                    .textBankCard(text: .plain("B")),
                    .textHashtag(text: .plain("#h")),
                    .textMentionName(text: .plain("M"), peerId: 7),
                    .textDate(text: .plain("D"), date: 1, format: nil),
                ])),
            ],
            media: [:], isComplete: true, rtl: false, url: "", views: nil
        )
        let html = ChatExportHtmlWriter.renderInstantPage(page)
        XCTAssertTrue(html.contains("<h1>T &amp; &lt;1&gt;</h1>\n"))
        XCTAssertTrue(html.contains("<h3><strong>Sub</strong></h3>\n<h3><em>Sub2</em></h3>\n"))
        XCTAssertTrue(html.contains("<h6>H</h6>\n"))
        XCTAssertTrue(html.contains("<p class=\"details\">Think</p>\n<p class=\"details\">Foot</p>\n<p class=\"details\">Author</p>\n"))
        XCTAssertTrue(html.contains("<pre>a &lt; b</pre>\n<pre>x &gt; y</pre>\n<hr>\n"))
        XCTAssertTrue(html.contains("<a href=\"https://t.me/&quot;x\">ok</a>badAB#hMD"))
    }

    func testInstantPageTextKeepsEveryTextBlock() {
        func text(_ blocks: [InstantPageBlock]) -> String {
            return ChatExportHtmlWriter.instantPageText(InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil))
        }
        func cell(_ text: RichText?) -> InstantPageTableCell {
            return InstantPageTableCell(text: text, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)
        }
        XCTAssertEqual(text([
            .paragraph(.concat([.plain("One "), .bold(.plain("two"))])), .paragraph(.empty), .divider,
            .preformatted(text: .plain("a\n  b"), language: "c"),
            .blockQuote(blocks: [.paragraph(.plain("Q1")), .paragraph(.plain("Q2"))], caption: .empty, collapsed: nil),
        ]), "One two\na\n  b\nQ1\nQ2")
        XCTAssertEqual(text([
            .cover(.title(.plain("Title"))), .subtitle(.plain("Subtitle")), .header(.plain("Header")), .subheader(.plain("Subheader")),
            .kicker(.plain("Kicker")), .heading(text: .plain("Heading"), level: 2), .thinking(.plain("Thinking")), .footer(.plain("Footer")),
            .authorDate(author: .plain("Author"), date: 0), .formula(latex: "x^2"),
        ]), "Title\nSubtitle\nHeader\nSubheader\nKicker\nHeading\nThinking\nFooter\nAuthor\nx^2")
        XCTAssertEqual(text([
            .list(items: [
                .text(.plain("Milk"), nil, true), .text(.plain("Eggs"), nil, false), .unknown,
                .blocks([.paragraph(.plain("Plan")), .list(items: [.text(.plain("A"), nil, nil), .text(.plain("B"), "7", nil)], ordered: true)], nil, nil),
            ], ordered: false),
        ]), "- ☑ Milk\n- ☐ Eggs\n- Plan\n  1. A\n  7. B")
        XCTAssertEqual(text([
            .blockQuote(blocks: [.paragraph(.plain("Quote"))], caption: .plain("Source"), collapsed: nil),
            .pullQuote(text: .plain("Pull"), caption: .plain("Editor")),
            .table(title: .plain("Prices"), rows: [
                InstantPageTableRow(cells: [cell(.plain("Item")), cell(.plain("Cost\nEUR"))]), InstantPageTableRow(cells: [cell(nil), cell(.plain("5"))]),
            ], bordered: true, striped: false, compact: false),
            .details(title: .plain("More"), blocks: [.paragraph(.plain("Hidden"))], expanded: false),
        ]), "Quote\nSource\nPull\nEditor\nPrices\nItem\tCost EUR\n\t5\nMore\nHidden")
    }

    func testOrderedListsKeepTheirOwnNumbers() {
        func html(_ items: [InstantPageListItem], ordered: Bool = true) -> String {
            return ChatExportHtmlWriter.renderInstantPage(InstantPage(blocks: [.list(items: items, ordered: ordered)], media: [:], isComplete: true, rtl: false, url: "", views: nil))
        }
        XCTAssertEqual(html([.text(.plain("A"), "5", nil), .blocks([.paragraph(.plain("B"))], "6", nil)]), "<ol>\n<li value=\"5\">A</li>\n<li value=\"6\"><p>B</p>\n</li>\n</ol>\n")
        XCTAssertEqual(html([.text(.plain("A"), nil, nil), .text(.plain("B"), "b", true)]), "<ol>\n<li>A</li>\n<li>&#9745; B</li>\n</ol>\n")
        XCTAssertEqual(html([.text(.plain("A"), "5", nil)], ordered: false), "<ul>\n<li>A</li>\n</ul>\n")
    }

    func testAutoDetectedLinksWithoutASchemeGetOne() {
        let page = InstantPage(
            blocks: [.paragraph(.concat([
                .textAutoUrl(text: .plain("example.com/x")),
                .textAutoUrl(text: .plain("example.com:8080/x")),
                .textAutoUrl(text: .plain("https://t.me/a")),
            ]))],
            media: [:], isComplete: true, rtl: false, url: "", views: nil
        )
        let html = ChatExportHtmlWriter.renderInstantPage(page)
        XCTAssertTrue(html.contains("<a href=\"http://example.com/x\">example.com/x</a>"))
        XCTAssertTrue(html.contains("<a href=\"http://example.com:8080/x\">example.com:8080/x</a>"))
        XCTAssertTrue(html.contains("<a href=\"https://t.me/a\">https://t.me/a</a>"))
    }

    func testReplyToAnotherChatDoesNotLinkToAMessageOfThisChat() throws {
        let chat = PeerId(1)
        let other = PeerId(2)
        for target in [chat, other] {
            let replyTo = MessageId(peerId: target, namespace: Namespaces.Message.Cloud, id: 20)
            let writer = ChatExportHtmlWriter(baseURL: try makeDirectory(), chatName: "Chat")
            try writer.begin()
            try writer.appendMessage(ExportMessageModel(
                id: 21, timestamp: 1_700_000_000, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "Reply",
                forwardedFrom: nil, replyToId: replyTo.id, replyToPeerId: chatExportReplyPeerId(replyTo, in: chat),
                viaBot: nil, editedSuffix: nil, media: [], reactions: [], signature: nil
            ))
            let html = try String(contentsOf: writer.finish(), encoding: .utf8)
            XCTAssertEqual(html.contains("GoToMessage(20)"), target == chat)
            XCTAssertEqual(html.contains("In reply to a message in another chat"), target == other)
        }
        XCTAssertNil(chatExportReplyPeerId(nil, in: chat))
    }

    func testSameMessageNumberBeforeAndAfterTheGroupUpgradeStaysDistinct() {
        let supergroup = PeerId(1)
        let group = PeerId(2)
        let current = MessageId(peerId: supergroup, namespace: Namespaces.Message.Cloud, id: 20)
        let migrated = MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: 20)
        XCTAssertEqual(chatExportMessageId(current, in: supergroup), 20)
        XCTAssertEqual(chatExportMessageId(migrated, in: supergroup), -20)
    }

    func testJsonPeerIdsAreTelegramIds() {
        let user = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7_000_000_000))
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1_234_567_890))
        XCTAssertEqual(chatExportPeerId(user), 7_000_000_000)
        XCTAssertEqual(chatExportPeerId(channel), 1_234_567_890)
        let mention = MessageTextEntity(range: 0 ..< 3, type: .TextMention(peerId: user))
        let runs = ChatExportHtmlWriter.textEntitiesJSON(text: "Ann", entities: [mention])
        XCTAssertEqual(runs.first?["user_id"] as? Int64, 7_000_000_000)
    }

    func testExportKeepsTheAuthorSignatureAndInlineBot() throws {
        let botId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))
        let bot = TelegramUser(id: botId, accessHash: nil, firstName: "Bot", lastName: nil, username: "gif", phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let attributes: [MessageAttribute] = [InlineBotMessageAttribute(peerId: botId, title: nil), AuthorSignatureMessageAttribute(signature: "Editor")]
        let viaBot = chatExportViaBot(attributes, peers: SimpleDictionary([botId: bot]))
        XCTAssertEqual(viaBot, "gif")
        XCTAssertEqual(chatExportSignature(attributes), "Editor")

        let writer = ChatExportHtmlWriter(baseURL: try makeDirectory(), chatName: "Chat")
        try writer.begin()
        for (index, via) in [nil, viaBot].enumerated() {
            try writer.appendMessage(ExportMessageModel(
                id: Int32(index + 1), timestamp: 1_700_000_000, authorId: PeerId(1), authorName: "A", colorIndex: 0, initials: "A", textHtml: "Text",
                forwardedFrom: nil, replyToId: nil, viaBot: via, editedSuffix: nil, media: [], reactions: [], signature: nil
            ))
        }
        let html = try String(contentsOf: writer.finish(), encoding: .utf8)
        XCTAssertTrue(html.contains("via @gif"))
    }

    private func exportedPage(textHtml: String, media: [ExportMediaRender] = []) throws -> Data {
        let writer = ChatExportHtmlWriter(baseURL: try makeDirectory(), chatName: "Чат")
        try writer.begin()
        try writer.appendMessage(ExportMessageModel(
            id: 1, timestamp: 1_700_000_000, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: textHtml,
            forwardedFrom: nil, replyToId: nil, viaBot: nil, editedSuffix: nil, media: media, reactions: [], signature: nil
        ))
        return try Data(contentsOf: writer.finish())
    }

    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}
