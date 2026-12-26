import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
@testable import ChatCompactRows
@testable import ChatUI

enum ChatLiveRowsScene {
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

    static func open(_ keys: [Int]) throws -> LoomView {
        var directory = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 3 { directory.deleteLastPathComponent() }
        let document = try Document(data: try LoomScreenBuild.binary(at: directory.appendingPathComponent("Sources/ChatUI/Loom/chat.history.list.drawn.loomb"), profile: .telegram), limits: .bundled)
        let libraries = LoomLibraries([LoomTelegramLibraries.app])
        let rows = Dictionary(uniqueKeysWithValues: keys.map { ($0, fileRow($0)) })
        libraries.implement("app.rowData") { args in args.first?.asInt.flatMap { rows[$0] } ?? .null }
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 400, height: 180), trust: .app, startsSources: false)
        let structural = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        view.structuralAnimation = 0
        view.runtime.set("rows", .list(keys.map { .record(["h": .int(60), "k": .int($0), "r": .int(1)]) }))
        view.updateNow()
        view.structuralAnimation = structural
        return view
    }

    static func publish(_ live: [String: Value], on view: LoomView) {
        ChatLoomLiveRows.publish(live, name: ChatLoomDrawnAudioLive.stateName, on: view, continues: ChatLoomLiveRows.sameGeneration)
    }

    static func circles(_ view: LoomView) -> [Int: Element] {
        var result: [Int: Element] = [:]
        for case let row? in view.runtime.lazyForEaches.first?.lazyRows ?? [] {
            var key: Int?
            row.forEachDescendant { if key == nil, $0.style.id.hasPrefix("m") { key = Int($0.style.id.dropFirst()) } }
            row.forEachDescendant { if $0.kind == .radialProgress, let key { result[key] = $0 } }
        }
        return result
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
    }
}
