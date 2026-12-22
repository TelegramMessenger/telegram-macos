import Foundation
import Postbox
import TelegramCore
import XCTest
@testable import ChatExportUI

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
        let output = try OpenOutput(url)
        output.makeUnwritable()
        for attempt in [{ try writer.appendService(id: 1, html: "Ж🌍", timestamp: 0) }, { _ = try writer.finish() }] {
            XCTAssertThrowsError(try attempt()) { error in
                XCTAssertEqual((error as NSError).domain, NSPOSIXErrorDomain)
                XCTAssertEqual((error as NSError).code, Int(EBADF))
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

    func testOverviewPagesLoadThemedAssetsAndRespectEscaping() throws {
        let directory = try makeDirectory()
        let colors = ExportThemeColors(
            background: "#010101", text: "#020202", secondaryText: "#030303", accent: "#040404",
            link: "#050505", surface: "#060606", border: "#070707"
        )
        let writer = ExportOverviewWriter(baseURL: directory, themeColors: colors)
        try writer.writeAssets()
        writer.writeIndex(
            fileName: "export_results.html", title: "Export <", accountName: "A & B",
            accountAvatarSrc: nil, accountColorIndex: 2, accountInitials: "A &",
            menu: [.init(title: "Chats", counter: "1", href: "chats.html?a=1&b=2")],
            chatsHeader: "Recent <", chats: [.init(colorIndex: 2, initials: "A", title: "{{body}}", subtitle: "Private", info: ["1 message"])]
        )
        writer.writeChatsPane(
            fileName: "chats.html", title: "Chats <",
            chats: [.init(colorIndex: 1, initials: "C", title: "Chat & test", subtitle: nil, messagesHref: "chat/messages.html", photoSrc: nil)]
        )

        let index = try String(contentsOf: directory.appendingPathComponent("export_results.html"), encoding: .utf8)
        let chats = try String(contentsOf: directory.appendingPathComponent("chats.html"), encoding: .utf8)
        let css = try String(contentsOf: directory.appendingPathComponent("css/style.css"), encoding: .utf8)
        let script = try String(contentsOf: directory.appendingPathComponent("js/script.js"), encoding: .utf8)
        XCTAssertTrue(index.contains("<title>Export &lt;</title>"))
        XCTAssertTrue(index.contains("chats.html?a=1&amp;b=2"))
        XCTAssertTrue(index.contains("<div class=\"name bold\">{{body}}</div>"))
        XCTAssertTrue(chats.contains("class=\"dialog clearfix active\""))
        XCTAssertTrue(chats.contains("name=\"chat_frame\" src=\"chat/messages.html\""))
        XCTAssertTrue(chats.contains("Chat &amp; test"))
        XCTAssertTrue(css.contains("html, body { background-color: #010101; }"))
        XCTAssertTrue(css.contains(".webpage_preview { border-left-color: #040404; }"))
        XCTAssertTrue(script.contains("function GoToMessage("))
        XCTAssertTrue(script.contains("a.photo_wrap, a.sticker_wrap, a.video_file_wrap, a.animated_wrap"))
    }

    func testLocalLinksEncodeHashAndPercentInNames() throws {
        let directory = try makeDirectory()
        let writer = ChatExportHtmlWriter(baseURL: directory, chatName: "Chat")
        try writer.begin()
        try writer.appendMessage(ExportMessageModel(
            id: 1, timestamp: 0, authorId: nil, authorName: "A", colorIndex: 0, initials: "A", textHtml: "",
            forwardedFrom: nil, replyToId: nil, viaBot: nil, editedSuffix: nil,
            media: [
                .file(src: "files/1_Invoice #12%20.pdf", thumb: nil, title: "File", status: ""),
                .video(thumb: "thumbs/thumb.jpg", src: "video_files/1_#.mp4", duration: nil, width: nil, height: nil),
                .sticker(src: "stickers/1_#.webp", thumb: nil, width: nil, height: nil, emoji: nil),
                .location(latitude: 1, longitude: 2, title: "Place", address: nil),
            ],
            reactions: [], signature: nil
        ))
        let page = try String(contentsOf: writer.finish(), encoding: .utf8)
        let overview = ExportOverviewWriter(baseURL: directory)
        overview.writeChatsPane(
            fileName: "chats.html", title: "Chats",
            chats: [.init(colorIndex: 0, initials: "C", title: "C#", subtitle: nil, messagesHref: "chats/C#/messages.html", photoSrc: "chats/C#/photos/avatar.jpg")]
        )
        overview.writeListPage(fileName: "other_data.html", title: "Other", about: nil, entries: [.init(colorIndex: 0, initials: "G", title: "GIF", subtitle: nil, href: "other/1_#.mp4")])
        let chats = try String(contentsOf: directory.appendingPathComponent("chats.html"), encoding: .utf8)
        let other = try String(contentsOf: directory.appendingPathComponent("other_data.html"), encoding: .utf8)

        XCTAssertTrue(page.contains("href=\"files/1_Invoice %2312%2520.pdf\""))
        XCTAssertTrue(page.contains("href=\"video_files/1_%23.mp4\""))
        XCTAssertTrue(page.contains("src=\"stickers/1_%23.webp\""))
        XCTAssertTrue(page.contains("href=\"https://maps.google.com/?q=1.0,2.0\""))
        XCTAssertTrue(chats.contains("data-src=\"chats/C%23/messages.html\""))
        XCTAssertTrue(chats.contains("name=\"chat_frame\" src=\"chats/C%23/messages.html\""))
        XCTAssertTrue(chats.contains("src=\"chats/C%23/photos/avatar.jpg\""))
        XCTAssertTrue(other.contains("href=\"other/1_%23.mp4\""))
    }

    func testOverviewKeepsTheFirstPageWriteError() throws {
        let directory = try makeDirectory()
        let writer = ExportOverviewWriter(baseURL: directory)
        writer.writeListPage(fileName: "contacts.html", title: "Contacts", about: nil, entries: [])
        XCTAssertNil(writer.writeError)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("export_results.html"), withIntermediateDirectories: false)
        writer.writeIndex(fileName: "export_results.html", title: "Export", accountName: nil, accountAvatarSrc: nil, accountColorIndex: 0, accountInitials: "", menu: [], chatsHeader: nil, chats: [])
        let first = try XCTUnwrap(writer.writeError as NSError?)
        XCTAssertEqual(first.domain, NSCocoaErrorDomain)
        writer.writeListPage(fileName: "missing/contacts.html", title: "Contacts", about: nil, entries: [])
        XCTAssertTrue(writer.writeError as NSError? === first)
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
