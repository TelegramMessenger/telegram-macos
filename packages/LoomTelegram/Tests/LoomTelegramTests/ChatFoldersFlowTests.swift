import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatFoldersFlowTests: XCTestCase {
    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String { key }
    }

    private func folder(_ id: String, all: Bool = false, shared: Bool = false, count: Int = 0) -> Value {
        .record(["id": .string(id), "all": .bool(all), "title": .string("F\(id)"), "spans": .list([.record(["text": .string("F\(id)")])]), "icon": .string("folders:icon:0:\(id)"), "iconWidth": .int(24), "count": .int(count), "tag": .string(""), "tagWidth": .int(0), "tagHeight": .int(0), "shared": .bool(shared)])
    }

    private func data(filters: [Value], premium: Bool = true, limit: Int = 10, maxLimit: Int = 20, suggested: [Value] = [], showTags: Bool = false) -> Value {
        .record(["ready": .bool(true), "premium": .bool(premium), "limit": .int(limit), "maxLimit": .int(maxLimit), "sidebar": .bool(false), "showTags": .bool(showTags), "filters": .list(filters), "suggested": .list(suggested), "thumbTop": .string("folders:visTop:0"), "thumbLeft": .string("folders:visLeft:0"), "thumbWidth": .int(100), "thumbHeight": .int(70)])
    }

    private func make(_ value: Value, calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { directory.deleteLastPathComponent() }
        let source = try String(contentsOf: directory.appendingPathComponent("SidebarUI/Sources/SidebarUI/Loom/settings.folders.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("folders.list") { _, _, update in update(value); return {} }
        for name in ["open", "create", "limitReached", "addRecommended", "move", "setSidebar", "setTags", "tagsPremium", "addChats", "share", "deleteShared", "remove"] {
            libraries.implementAction("folders.\(name)") { args, _ in calls(name, args) }
        }
        for name in ["menu", "confirm"] {
            libraries.implementAction("ui.\(name)") { args, _ in calls("ui." + name, args) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["analytics"], .string("settings.folders"))
        XCTAssertEqual(document.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(document.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("ignoreReturn"))
        let runtime = LoomRuntime(document: document, environment: Localization(), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ e: Element) -> [Element] { [e] + e.children.flatMap(elements) }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id && $0.style.onTap != nil }, "no tappable \(id)")
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    func testPaintsSkeletonRowsBeforeReady() throws {
        var log: [String] = []
        let loading: Value = .record(["ready": .bool(false), "premium": .bool(false), "limit": .int(10), "maxLimit": .int(20), "sidebar": .bool(false), "showTags": .bool(false), "filters": .list([]), "suggested": .list([]), "thumbTop": .string(""), "thumbLeft": .string(""), "thumbWidth": .int(0), "thumbHeight": .int(0)])
        let runtime = try make(loading) { name, _ in log.append(name) }
        XCTAssertNil(runtime.document.meta["ready"])
        let ids = elements(runtime.root).map(\.style.id)
        XCTAssertTrue(ids.contains("folder-skeleton-0"))
        XCTAssertTrue(ids.contains("folder-skeleton-1"))
        XCTAssertTrue(ids.contains("folder-skeleton-2"))
        XCTAssertTrue(elements(runtime.root).contains { if case let .record(r) = $0.style.gradient { return r["type"] == .string("shimmer") }; return false })
        XCTAssertTrue(try XCTUnwrap(elements(runtime.root).first { $0.style.id == "tags" }).style.disabled)
        try tap(runtime, "tags")
        XCTAssertEqual(log, [])
    }

    func testAddNewRespectsTheLimitAndHidesAtTheMaximum() throws {
        var log: [String] = []
        var runtime = try make(data(filters: [folder("1"), folder("2")], limit: 2, maxLimit: 3)) { name, _ in log.append(name) }
        try tap(runtime, "add")
        XCTAssertEqual(log, ["limitReached"])
        log = []
        runtime = try make(data(filters: [folder("1")], limit: 2, maxLimit: 3)) { name, _ in log.append(name) }
        try tap(runtime, "add")
        XCTAssertEqual(log, ["create"])
        runtime = try make(data(filters: [folder("1"), folder("2"), folder("3")], limit: 3, maxLimit: 3)) { _, _ in }
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "add" })
    }

    func testOpenFolderButNotAllChats() throws {
        var log: [[String]] = []
        let runtime = try make(data(filters: [folder("-1", all: true), folder("7", count: 3)])) { name, args in log.append([name] + args.map(\.text)) }
        let allChats = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "-1" })
        XCTAssertEqual(allChats.style.accessibilityLabel, "ChatList.Filter.AllChats")
        XCTAssertTrue(elements(allChats).contains { $0.kind == .text && $0.style.text == "ChatList.Filter.AllChats" })
        XCTAssertEqual(elements(runtime.root).first { $0.style.id == "7" }?.style.accessibilityLabel, "F7")
        try tap(runtime, "-1")
        try tap(runtime, "7")
        XCTAssertEqual(log, [["open", "7"]])
    }

    func testMenuAndDeleteConfirmation() throws {
        var log: [String] = []
        var menus: [Value] = []
        let runtime = try make(data(filters: [folder("-1", all: true), folder("7"), folder("8", shared: true)])) { name, args in
            log.append(name)
            if name == "ui.menu" { menus.append(args[1]) }
        }
        XCTAssertTrue(runtime.handle("menu", [.string("-1")]))
        XCTAssertTrue(menus.isEmpty)
        XCTAssertTrue(runtime.handle("menu", [.string("7")]))
        XCTAssertTrue(runtime.handle("menu", [.string("8")]))
        guard menus.count == 2, case let .list(plain) = menus[0], case let .list(shared) = menus[1] else { return XCTFail() }
        XCTAssertEqual(plain.count, 4)
        XCTAssertEqual(shared.count, 5)
        log = []
        XCTAssertTrue(runtime.handle("folderMenu", [.list([.string("delete"), .string("7")])]))
        XCTAssertEqual(log, ["ui.confirm"])
        XCTAssertTrue(runtime.handle("removeConfirmed"))
        XCTAssertTrue(runtime.handle("folderMenu", [.list([.string("delete"), .string("8")])]))
        XCTAssertTrue(runtime.handle("folderMenu", [.list([.string("addChats"), .string("7")])]))
        XCTAssertEqual(log, ["ui.confirm", "remove", "deleteShared", "addChats"])
    }

    func testTagsNeedPremium() throws {
        var log: [String] = []
        var runtime = try make(data(filters: [folder("7")], premium: false)) { name, _ in log.append(name) }
        try tap(runtime, "tags")
        runtime = try make(data(filters: [folder("7")], premium: true)) { name, _ in log.append(name) }
        try tap(runtime, "tags")
        XCTAssertEqual(log, ["tagsPremium", "setTags"])
    }

    func testReorderRecommendedAndTabs() throws {
        var log: [[String]] = []
        let runtime = try make(data(filters: [folder("1"), folder("2"), folder("3")], suggested: [.record(["index": .int(0), "title": .string("Unread"), "text": .string("New messages")])])) { name, args in log.append([name] + args.map(\.text)) }
        XCTAssertTrue(runtime.handle("reordered", [.int(0), .int(2)]))
        XCTAssertTrue(runtime.handle("recommended", [.int(0)]))
        try tap(runtime, "left")
        XCTAssertEqual(log, [["move", "0", "2"], ["addRecommended", "0"], ["setSidebar", "true"]])
    }

    func testTabPlacementStacksBelowTheLegacyWidthThreshold() throws {
        let runtime = try make(data(filters: [folder("1")])) { _, _ in }
        let layout = LayoutEngine(measurer: FixedMeasurer())
        for width in [320, 381, 382, 640] {
            runtime.set("viewportWidth", .int(width))
            _ = runtime.flush()
            layout.layout(runtime.root, in: CGSize(width: width, height: 900))
            let choices = elements(runtime.root)
            let top = try XCTUnwrap(choices.first { $0.style.id == "top" }).frame
            let left = try XCTUnwrap(choices.first { $0.style.id == "left" }).frame
            XCTAssertEqual(top.width, 150)
            XCTAssertEqual(left.width, 150)
            if width < 382 {
                XCTAssertEqual(top.midX, left.midX)
                XCTAssertEqual(left.minY - top.maxY, 12)
            } else {
                XCTAssertEqual(top.minY, left.minY)
                XCTAssertEqual(left.minX - top.maxX, (CGFloat(width) - 340) / 3, accuracy: 1)
            }
        }
    }

    func testLegacySectionsKeysRecommendedCapAndEmptyTabPlacement() throws {
        let suggested: [Value] = [.record(["index": .int(0), "title": .string("Unread"), "text": .string("New messages")])]
        let runtime = try make(data(filters: [folder("1")], suggested: suggested)) { _, _ in }
        let texts = elements(runtime.root).compactMap { $0.kind == .text ? $0.style.text : nil }
        XCTAssertTrue(texts.contains("ChatList.Filter.Header"))
        XCTAssertTrue(texts.contains("ChatList.Filter.List.Header"))
        XCTAssertTrue(texts.contains("ChatList.Filter.List.AddNew"))
        XCTAssertTrue(texts.contains("ChatList.Filter.List.Desc"))
        XCTAssertTrue(texts.contains("ChatList.Filter.Recommended.Header"))
        let add = try XCTUnwrap(elements(runtime.root).first { $0.kind == .text && $0.style.text == "ChatList.Filter.Recommended.Add" })
        XCTAssertEqual(add.style.foreground, .token("accentText"))
        XCTAssertTrue(texts.contains("ChatList.Folder.Tags"))
        XCTAssertTrue(texts.contains("ChatList.Folder.Tags.Info"))
        XCTAssertTrue(texts.contains("ChatList.Filter.TabBar.Header"))
        XCTAssertTrue(texts.contains("ChatList.Filter.TabBar.OnTheTop"))
        XCTAssertTrue(texts.contains("ChatList.Filter.TabBar.OnTheLeft"))
        XCTAssertTrue(texts.contains("ChatList.Filter.TabBar.Desc"))

        let ten = (1...10).map { folder("\($0)") }
        let capped = try make(data(filters: ten, suggested: suggested)) { _, _ in }
        let cappedTexts = elements(capped.root).compactMap { $0.kind == .text ? $0.style.text : nil }
        XCTAssertFalse(cappedTexts.contains("ChatList.Filter.Recommended.Header"))

        let empty = try make(data(filters: [], suggested: [])) { _, _ in }
        let emptyIds = elements(empty.root).map(\.style.id)
        XCTAssertFalse(emptyIds.contains("top"))
        XCTAssertFalse(emptyIds.contains("left"))
    }
}
