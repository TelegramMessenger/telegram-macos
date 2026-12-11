// Legacy behaviour (ChatListEmptyRowItem and ChatListLoadingRowItem in the chat list), each asserted below:
// 1. An empty list shows the sticker (chiken_born for All Chats, folder_empty for a folder) and the markdown text; its "filter" link opens the folder's settings (empty).
// 2. An empty forum shows Create New Topic, and Show as Messages for the creator; each runs its action (forum).
// 3. Hidden content (minimised layout, hidden chats) shows neither sticker nor text (hidden).
// 4. Loading All Chats shows a spinner; loading a folder shows the new_folder sticker and its text, hidden when compact (loading).
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatListStatesFlowTests: XCTestCase {
    private final class Calls {
        var links: [[String]] = []
        var topics: [String] = []
        var forumsOff: [String] = []
    }

    private func makeRuntime(_ calls: Calls, rows: [Value]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.list.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatList.rows") { _, _, update in
            update(.record(["head": .list(rows), "pinned": .list([]), "rest": .list([])]))
            return {}
        }
        libraries.implementAction("chatListChrome.emptyLink") { args, _ in calls.links.append(args.map(\.text)) }
        libraries.implementAction("chatListChrome.createTopic") { args, _ in calls.topics.append(args[0].text) }
        libraries.implementAction("chatListChrome.disableForum") { args, _ in calls.forumsOff.append(args[0].text) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                     modules: LoomScreenBuild.moduleFiles(root: url.deletingLastPathComponent()))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: try EnglishFlowEnvironment(), libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        func visit(_ element: Element) {
            result.append(element)
            for index in 0..<element.rowCount {
                _ = runtime.realize(element, row: index)
            }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }

    private func empty(isFolder: Bool = false, hideContent: Bool = false, isForum: Bool = false, isCreator: Bool = false) -> Value {
        .record([
            "id": "empty", "kind": "empty", "height": 500,
            "isFolder": .bool(isFolder), "hideContent": .bool(hideContent), "compactLayout": false,
            "isForum": .bool(isForum), "isCreator": .bool(isCreator),
            "spokenText": isFolder ? "**No chats currently match this folder.**\n\nEdit Folder" : "No Topics here yet",
        ])
    }

    private func loading(folder: Bool, compact: Bool = false) -> Value {
        .record([
            "id": .string("loading"), "kind": .string("loading"), "height": .double(500), "isFolder": .bool(folder), "compact": .bool(compact),
        ])
    }

    func testEmptyShowsStickerAndTextAndTheFilterLinkOpensSettings() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, rows: [empty(isFolder: true)])
        let all = elements(runtime)
        XCTAssertTrue(all.contains { $0.kind == .media && $0.style.image == "lottie:folder_empty" })
        let text = try XCTUnwrap(all.first { $0.kind == .text && $0.style.text.hasPrefix("**No chats currently match this folder.") })
        var node: Element? = text
        while let current = node, current.style.onLink == nil { node = current.parent }
        let link = try XCTUnwrap(node?.style.onLink)
        runtime.perform(action: link, on: text, arguments: [.string("filter")])
        XCTAssertEqual(calls.links, [["empty", "filter"]])
        XCTAssertTrue(calls.topics.isEmpty)
    }

    func testHostedFolderCaptionKeepsTheEditFolderAction() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, rows: [empty(isFolder: true)])
        runtime.set("emptyCaption", .record([
            "source": "**No chats currently match this folder.**\n\n[Edit Folder](filter)", "width": 124, "height": 34, "hasLinks": true,
            "spans": .list([.record(["text": "**No chats currently match this folder.**\n\nEdit Folder", "host": "chatListEmpty", "gen": 1])])
        ]))
        let text = try XCTUnwrap(elements(runtime).first { $0.style.id == "empty-text" })
        XCTAssertEqual(text.style.width, 124)
        XCTAssertEqual(text.style.height, 34)
        XCTAssertEqual(text.style.accessibilityRole, "")
        runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: ["filter"])
        XCTAssertEqual(calls.links, [["empty", "filter"]])
    }

    func testForumButtonsRunTheirActions() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, rows: [empty(isForum: true, isCreator: true)])
        let buttons = elements(runtime).filter { $0.style.onTap != nil }
        XCTAssertEqual(buttons.count, 2)
        for button in buttons { runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button) }
        XCTAssertEqual(calls.topics, ["empty"])
        XCTAssertEqual(calls.forumsOff, ["empty"])
    }

    func testHostedForumActionsPreserveIntrinsicGeometryAndHideOnlyAccessibility() throws {
        let calls = Calls()
        let runtime = try makeRuntime(calls, rows: [empty(hideContent: true, isForum: true, isCreator: true)])
        runtime.set("emptyForumActions", .record([
            "available": .int(220),
            "create": .record(["title": .string("Create New Topic"), "width": .int(258), "height": .int(19)]),
            "disable": .record(["title": .string("Show as Messages"), "width": .int(111), "height": .int(19)]),
        ]))
        runtime.set("smoothText", .bool(true))
        let hidden = elements(runtime)
        let create = try XCTUnwrap(hidden.first { $0.style.id == "empty-create-topic" })
        let disable = try XCTUnwrap(hidden.first { $0.style.id == "empty-disable-forum" })
        XCTAssertEqual(create.style.width, 338)
        XCTAssertEqual(create.style.height, 39)
        XCTAssertEqual(create.style.offsetX, -59)
        XCTAssertEqual(create.style.anchor, .record(["x": .double(0.5), "y": .double(19.0 / 39.0)]))
        XCTAssertEqual(disable.style.width, 131)
        XCTAssertEqual(disable.style.height, 29)
        XCTAssertEqual(disable.style.offsetX, 0)
        XCTAssertEqual(disable.style.anchor, .record(["x": .double(65.0 / 131.0), "y": .double(14.0 / 29.0)]))
        XCTAssertEqual(create.style.accessibilityRole, "none")
        XCTAssertEqual(disable.style.accessibilityRole, "none")
        runtime.perform(action: try XCTUnwrap(create.style.onTap), on: create)
        runtime.perform(action: try XCTUnwrap(disable.style.onTap), on: disable)
        XCTAssertEqual(calls.topics, ["empty"])
        XCTAssertEqual(calls.forumsOff, ["empty"])
    }

    func testHiddenContentShowsNothing() throws {
        let runtime = try makeRuntime(Calls(), rows: [empty(hideContent: true)])
        let all = elements(runtime)
        XCTAssertFalse(all.contains { $0.kind == .media })
        XCTAssertFalse(all.contains { $0.kind == .text })
    }

    func testLoadingShowsSpinnerOrFolderSticker() throws {
        let allChats = elements(try makeRuntime(Calls(), rows: [loading(folder: false)]))
        XCTAssertTrue(allChats.contains { $0.kind == .spinner })
        XCTAssertFalse(allChats.contains { $0.kind == .media })
        XCTAssertFalse(allChats.contains { $0.kind == .text })
        let folder = elements(try makeRuntime(Calls(), rows: [loading(folder: true)]))
        XCTAssertTrue(folder.contains { $0.kind == .media && $0.style.image == "lottie:new_folder" })
        XCTAssertTrue(folder.contains { $0.kind == .text && $0.style.text == "**Adding Chats**\nPlease wait a few moments while\nwe fill this folder for you..." })
        let compact = elements(try makeRuntime(Calls(), rows: [loading(folder: true, compact: true)]))
        XCTAssertFalse(compact.contains { $0.kind == .media })
    }

    func testHostedFolderLoadingCaptionTracksFractionalViewportWidth() throws {
        let runtime = try makeRuntime(Calls(), rows: [loading(folder: true, compact: true)])
        runtime.set("loadingCaption", .record([
            "source": "**Adding Chats**\nPlease wait a few moments while\nwe fill this folder for you...", "width": 30, "height": 32, "hasLinks": false,
            "spans": .list([.record(["text": "**Adding Chats**\nPlease wait a few moments while\nwe fill this folder for you...", "host": "chatListLoading", "gen": 1])])
        ]))
        runtime.set("smoothText", .bool(true))
        runtime.set("viewportWidth", .double(70.5))
        let visible = elements(runtime)
        let text = try XCTUnwrap(visible.first { $0.style.id == "loading-text" })
        XCTAssertEqual(text.style.width, 30)
        XCTAssertEqual(text.style.height, 32)
        XCTAssertEqual(text.style.accessibilityRole, "none")
        let sticker = try XCTUnwrap(visible.first { $0.style.id == "loading-sticker" })
        XCTAssertEqual(sticker.style.offsetX, -41)
        let border = try XCTUnwrap(visible.first { $0.kind == .rect && $0.style.width == 1 })
        XCTAssertEqual(border.style.offsetX, -0.5)
        let row = try XCTUnwrap(visible.first { $0.style.id == "loading" })
        XCTAssertEqual(row.style.accessibilityRole, "group")
        XCTAssertEqual(row.style.accessibilityLabel, "**Adding Chats**\nPlease wait a few moments while\nwe fill this folder for you...")

        runtime.set("viewportWidth", .double(70))
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "loading-sticker" || $0.style.id == "loading-text" })
    }
}
