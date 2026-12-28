import Foundation
import XCTest
@testable import ChatExport

final class ExportOverviewWriterTests: XCTestCase {
    func testOverviewPagesLoadThemedAssetsAndRespectEscaping() throws {
        let directory = try makeExportDirectory()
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

    func testMonospacedTextKeepsItsLineBreaksAndIndentation() throws {
        let directory = try makeExportDirectory()
        try ExportHTMLAssets.write(to: directory, colors: nil)
        let css = try String(contentsOf: directory.appendingPathComponent("css/style.css"), encoding: .utf8)
        XCTAssertFalse(css.utf8.contains(0x0D))
        for selector in [".text pre", ".text code"] {
            let rule = try XCTUnwrap(css.components(separatedBy: "\n\(selector) {").dropFirst().first?.components(separatedBy: "}").first, selector)
            XCTAssertTrue(rule.contains("white-space: pre-wrap;"), selector)
        }
    }

    func testOverviewEncodesLocalFilenames() throws {
        let directory = try makeExportDirectory()
        let overview = ExportOverviewWriter(baseURL: directory)
        let folder = "chats/Чат #️⃣"
        let encodedFolder = "chats/Чат %23\u{fe0f}\u{20e3}"
        overview.writeChatsPane(
            fileName: "chats.html", title: "Chats",
            chats: [.init(colorIndex: 0, initials: "C", title: "Чат #️⃣", subtitle: nil,
                          messagesHref: "\(folder)/messages.html", photoSrc: "\(folder)/photos/avatar.jpg")]
        )
        overview.writeListPage(fileName: "other_data.html", title: "Other", about: nil, entries: [.init(colorIndex: 0, initials: "G", title: "GIF", subtitle: nil, href: "other/1_#%\u{301}.mp4")])
        let chats = try String(contentsOf: directory.appendingPathComponent("chats.html"), encoding: .utf8)
        let other = try String(contentsOf: directory.appendingPathComponent("other_data.html"), encoding: .utf8)

        XCTAssertTrue(chats.contains("data-src=\"\(encodedFolder)/messages.html\""))
        XCTAssertTrue(chats.contains("name=\"chat_frame\" src=\"\(encodedFolder)/messages.html\""))
        XCTAssertTrue(chats.contains("src=\"\(encodedFolder)/photos/avatar.jpg\""))
        XCTAssertTrue(other.contains("href=\"other/1_%23%25\u{301}.mp4\""))
    }

    func testProfileAndStoryTextRespectEscaping() throws {
        let directory = try makeExportDirectory()
        let writer = ExportOverviewWriter(baseURL: directory)
        writer.writePersonalInfo(fileName: "profile.html", title: "Profile", colorIndex: 2, initials: "A&B", photoSrcs: [],
                                 rows: [.init(label: "About", value: "A < B\nC & D")])
        writer.writeStoriesGrid(fileName: "stories.html", title: "Stories", about: nil,
                                items: [.init(mediaSrc: "story.mp4", thumbSrc: "cover.jpg", isVideo: true,
                                              caption: "A & \"B\"", dateBadge: "Today", colorIndex: 2)])
        XCTAssertNil(writer.writeError)
        let profile = try String(contentsOf: directory.appendingPathComponent("profile.html"), encoding: .utf8)
        let stories = try String(contentsOf: directory.appendingPathComponent("stories.html"), encoding: .utf8)
        XCTAssertTrue(profile.contains("A&amp;B"))
        XCTAssertTrue(profile.contains("A &lt; B<br>C &amp; D"))
        XCTAssertTrue(stories.contains("data-caption=\"A &amp; &quot;B&quot;\""))
    }

    func testOverviewKeepsTheFirstPageWriteError() throws {
        let directory = try makeExportDirectory()
        let writer = ExportOverviewWriter(baseURL: directory)
        writer.writeListPage(fileName: "contacts.html", title: "Contacts", about: nil, entries: [])
        XCTAssertNil(writer.writeError)
        try FileManager.default.createDirectory(at: directory.appendingPathComponent("export_results.html"), withIntermediateDirectories: false)
        writer.writeIndex(fileName: "export_results.html", title: "Export", accountName: nil, accountAvatarSrc: nil, accountColorIndex: 0, accountInitials: "", menu: [], chatsHeader: nil, chats: [])
        let first = try XCTUnwrap(writer.writeError as? CocoaError)
        let path = try XCTUnwrap(first.filePath)
        XCTAssertTrue(path.hasSuffix("export_results.html"))
        writer.writeListPage(fileName: "missing/contacts.html", title: "Contacts", about: nil, entries: [])
        let retained = try XCTUnwrap(writer.writeError as? CocoaError)
        XCTAssertEqual(retained.code, first.code)
        XCTAssertEqual(retained.filePath, path)
    }
}

extension XCTestCase {
    func makeExportDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }
}
