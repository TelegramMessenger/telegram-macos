import InputDataUI
import LoomTelegram
@testable import ChatUI

final class ChatLiveRowsScene: LoomListHost {
    let root: LoomView
    @_implements(LoomListHost, root) var page: any LoomPageView { root }
    init(_ view: LoomView) { root = view }
    func rowLocation(key: Int) -> (index: Int, count: Int, id: String)? {
        let rows = root.renderedRows()
        return rows.first { $0.key == .int(key) }.map { ($0.index, rows.count, "m\(key)") }
    }

    static func status(_ key: Int, _ state: String, _ action: String, generation: Int = 1) -> Value {
        .record(["g": .string("scope/\(key).\(generation)"), "st": .string(state), "p": .double(0.25), "ic": .string("file"), "a": .string(action), "at": .string("12 KB / 48 KB")])
    }

    static func fileRow(_ key: Int) -> Value {
        .record([
            "audio": .record([
                "kind": .string("file"), "k": .int(key), "id": .string("\(key)"), "g": .string("scope/\(key).1"),
                "cx": .int(41), "cy": .int(9), "cw": .int(170), "ch": .int(40),
                "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "cut": .bool(false), "thumb": .bool(false), "ts": .string(""), "top": .int(0),
                "nm": .string("name"), "nx": .int(50), "ny": .int(1), "nw": .int(90), "nh": .int(16), "ax": .int(50), "ay": .int(20), "gc": .string("#888888ff"),
                "fd": .list([.record(["text": .string("48 KB - Download")])]), "ff": .list([.record(["text": .string("48 KB - Show in Finder")])]), "l": .record([:])
            ]),
            "texts": .list([]), "marks": .list([]), "boxes": .list([]), "media": .list([])
        ])
    }

    static func document() throws -> Document {
        try LoomScreenSource.bundled(id: "chat.history.list.drawn", bundle: ChatUIResources.bundle).bundledDocument()
    }

    static func open(_ keys: [Int]) throws -> LoomView {
        let document = try document(), libraries = LoomLibraries([LoomTelegramLibraries.app])
        libraries.implement("app.rowData") { args in args.first?.asInt.map(fileRow) ?? .null }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 180), trust: .app, startsSources: false)
        view.structuralAnimation = 0
        view.runtime.set("rows", .list(keys.map { .record(["h": .int(60), "k": .int($0), "r": .int(1)]) }))
        view.updateNow()
        view.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        return view
    }

    static func publish(_ live: [String: Value], on view: LoomView) {
        ChatLoomLiveRows.publish(live, name: ChatLoomDrawnAudioLive.stateName, on: view, continues: ChatLoomLiveRows.sameGeneration)
    }

    static func circles(_ view: LoomView) -> [Int: Element] {
        let list = ChatLiveRowsScene(view)
        return view.renderedRows().reduce(into: [:]) { result, row in
            if let key = row.key.asInt { result[key] = list.realizedRowPart(key: key, last: true) { $0.kind == .radialProgress } }
        }
    }
}

final class ChatLoomLiveRowsTests: XCTestCase {
    private let status = ChatLiveRowsScene.status

    func testOnlyAnotherGenerationShowsItsFirstState() {
        let shown: Value = .record(["3": status(3, "remote", "download", 1), "4": status(4, "remote", "download", 1)])
        let next: [String: Value] = ["3": status(3, "fetching", "text", 1), "4": status(4, "remote", "download", 2), "5": status(5, "icon", "finder", 1)]
        XCTAssertEqual(ChatLoomLiveRows.firstShown(next, shown: shown, continues: ChatLoomLiveRows.sameGeneration),
                       ["3": status(3, "remote", "download", 1), "4": status(4, "remote", "download", 2), "5": status(5, "icon", "finder", 1)])
        XCTAssertNil(ChatLoomLiveRows.firstShown(["3": status(3, "fetching", "text", 1)], shown: shown, continues: ChatLoomLiveRows.sameGeneration))
        XCTAssertEqual(ChatLoomLiveRows.firstShown(["3": status(3, "remote", "download", 1)], shown: .record([:]), continues: ChatLoomLiveRows.sameGeneration),
                       ["3": status(3, "remote", "download", 1)])
    }

    func testAPublishedStateShowsItsCircle() throws {
        let view = try ChatLiveRowsScene.open([3, 4, 5])
        XCTAssertTrue(ChatLiveRowsScene.circles(view).isEmpty)
        var live = ["3": status(3, "remote", "download", 1), "4": status(4, "remote", "download", 1)]
        ChatLiveRowsScene.publish(live, on: view)
        XCTAssertEqual(Set(ChatLiveRowsScene.circles(view).keys), [3, 4])
        XCTAssertEqual(view.structuralAnimation, 0.2)
        live["4"] = status(4, "fetching", "text", 1)
        live["5"] = status(5, "remote", "download", 1)
        ChatLiveRowsScene.publish(live, on: view)
        XCTAssertEqual(Set(ChatLiveRowsScene.circles(view).keys), [3, 4, 5])
        XCTAssertEqual(view.runtime.value(of: ChatLoomDrawnAudioLive.stateName), .record(live))
        XCTAssertTrue(view.runtime.applyListOps("rows", [.patch(key: .int(4), fields: ["4": .record(["g": .string("scope/4.1")])])]))
        view.updateNow()
        XCTAssertEqual(Set(ChatLiveRowsScene.circles(view).keys), [3, 5])
    }
}
