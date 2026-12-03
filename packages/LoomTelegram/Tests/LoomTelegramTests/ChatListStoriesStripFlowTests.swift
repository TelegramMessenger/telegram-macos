import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatListStoriesStripFlowTests: XCTestCase {
    func testCollapsedAndExpandedStoriesKeepTheirOwnInteractionTargets() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/chatlist.stories-strip.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        let story: Value = .record([
            "id": .string("peer"), "title": .string("Maya"), "label": .string("Maya, Story"), "accessibilityValue": .string("Unread"),
            "nameColor": .string("text"), "x": .double(13), "y": .double(3), "width": .double(24), "height": .double(24),
            "opacity": .double(1), "z": .int(257), "avatar": .string("story-strip-avatar:24:peer"),
            "avatarX": .double(2), "avatarY": .double(2), "avatarSize": .double(19), "border": .double(1),
            "ring": .bool(true), "ringZ": .int(-256), "titleX": .double(10), "titleY": .double(24), "badge": .string(""), "live": .string(""),
            "ringState": .string("story-strip-ring:peer:0:1:1:1"),
        ])
        runtime.set("stories", .list([story]))
        runtime.set("stripWidth", .double(380))
        runtime.set("stripHeight", .double(30))
        _ = runtime.flush()

        func find(_ matches: (Element) -> Bool) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { if matches($0) { result = $0 } }
            return result
        }

        func element(_ id: String) -> Element? { find { $0.style.id == id } }
        func avatarImage() -> Element? { find { $0.style.image == "story-strip-avatar:24:peer" } }

        XCTAssertNotNil(element("stories-expand")?.style.onTap)
        XCTAssertEqual(element("story-card-peer")?.style.disabled, true)
        XCTAssertEqual(element("story-ring-peer")?.style.image, "story-strip-ring:peer:0:1:1:1")
        XCTAssertEqual(element("story-avatar-peer")?.style.width, 19)
        XCTAssertEqual(avatarImage()?.style.clip, false)
        XCTAssertEqual(element("story-card-peer")?.style.zIndex, 257)
        XCTAssertEqual(element("story-ring-frame-peer")?.style.zIndex, -256)
        XCTAssertFalse(element("story-card-peer")?.layoutChildren.contains(where: { $0.style.id == "story-ring-peer" }) ?? true)
        XCTAssertEqual(element("stories-expand")?.style.zIndex, 900)
        XCTAssertNil(element("stories-compose-pull"))

        runtime.set("progress", .double(1))
        runtime.set("stripHeight", .double(66))
        runtime.set("composeDistance", .double(40))
        _ = runtime.flush()

        XCTAssertNil(element("stories-expand"))
        XCTAssertEqual(element("story-card-peer")?.style.disabled, false)
        XCTAssertNotNil(element("story-card-peer")?.style.onTap)
        XCTAssertNotNil(element("story-card-peer")?.style.onMenu)
        XCTAssertEqual(avatarImage()?.style.clip, true)
        XCTAssertNil(element("story-ring-frame-peer"))
        XCTAssertTrue(element("story-card-peer")?.layoutChildren.contains(where: { $0.style.id == "story-ring-peer" }) ?? false)
        XCTAssertEqual(element("story-ring-peer")?.style.value, 1)
        XCTAssertEqual(element("stories-compose-pull")?.style.value, 40)
    }
}
