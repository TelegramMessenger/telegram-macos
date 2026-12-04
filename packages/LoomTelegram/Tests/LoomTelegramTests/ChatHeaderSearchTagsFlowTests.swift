import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderSearchTagsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Each tag is a 26 pt chip centred in a 40 pt column 10 pt wider than the chip (HorizontalTableView row: height = badge width + 10, TagView centred)",
        "The chip draws the 16 pt emoji 5 pt in, the label 5 pt after it and the count 5 pt after the label (SearchEmojiTagBadge.layout)",
        "A click on a tag toggles it through the search header callback; without Premium the chips are dimmed to 0.8 and a click does nothing",
        "Right click or a long press on a tag opens the Edit Tag / Add Label menu, also without Premium",
        "Without Premium an Unlock chip comes first and opens Premium (callback(nil))",
        "With Premium and no tags the strip shows Add tags + the grey second line + chevron, and a click opens Premium",
    ]

    private final class Calls {
        var taps: [String] = []
        var push: ((Value) -> Void)?
    }

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func chip(_ key: String, kind: String, width: Double, title: String, count: String, enabled: Bool) -> Value {
        .record([
            "key": .string(key), "kind": .string(kind), "w": .double(width), "bg": .string("bg"),
            "lock": .string(kind == "unlock" ? "lock" : ""), "lockW": .double(10), "lockH": .double(12), "lockY": .double(7),
            "title": .string(title), "titleX": .double(kind == "unlock" ? 18 : 26), "textY": .double(5),
            "count": .string(count), "countX": .double(26 + Double(title.count * 7) + 5),
            "emoji": .string(kind == "unlock" ? "" : "searchtag:\(key)"), "emojiY": .double(5),
            "selected": .bool(false), "enabled": .bool(enabled), "label": .string(title), "value": .string(count),
        ])
    }

    private func make(_ calls: Calls, chips: [Value], premium: Value = .record(["shown": .bool(false)])) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.searchtags.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            calls.push = push
            push(.record(["chips": .list(chips), "premium": premium]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(356))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 356, height: 40))
        return runtime
    }

    func testChipsSitInTheirColumns() throws {
        let runtime = try make(Calls(), chips: [chip("1", kind: "tag", width: 60, title: "Work", count: "3", enabled: true), chip("2", kind: "tag", width: 40, title: "", count: "", enabled: true)])
        let first = try XCTUnwrap(element("tag.1", in: runtime.root))
        let second = try XCTUnwrap(element("tag.2", in: runtime.root))
        XCTAssertEqual(frameInRoot(first), CGRect(x: 5, y: 7, width: 60, height: 26), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(second).minX, 5 + 60 + 10, legacyBehaviors[0])
        var emoji: Element?
        first.forEachDescendant { if emoji == nil, $0.kind == .media { emoji = $0 } }
        let media = try XCTUnwrap(emoji)
        XCTAssertEqual(frameInRoot(media), CGRect(x: 10, y: 12, width: 16, height: 16), legacyBehaviors[1])
    }

    func testTagTapAndMenu() throws {
        let calls = Calls()
        let runtime = try make(calls, chips: [chip("1", kind: "tag", width: 60, title: "Work", count: "3", enabled: true)])
        let tag = try XCTUnwrap(element("tag.1", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(tag.style.onTap), on: tag)
        runtime.perform(action: try XCTUnwrap(tag.style.onMenu), on: tag)
        runtime.perform(action: try XCTUnwrap(tag.style.onLongPress), on: tag)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["selectSearchTag.1", "searchTagMenu.1", "searchTagMenu.1"], legacyBehaviors[2] + " / " + legacyBehaviors[3])
    }

    func testWithoutPremiumUnlockComesFirstAndTagsAreInert() throws {
        let calls = Calls()
        let runtime = try make(calls, chips: [chip("unlock", kind: "unlock", width: 80, title: "Unlock", count: "", enabled: true), chip("1", kind: "tag", width: 60, title: "Work", count: "", enabled: false)])
        let unlock = try XCTUnwrap(element("unlock", in: runtime.root))
        XCTAssertEqual(frameInRoot(unlock).minX, 5, legacyBehaviors[4])
        let tag = try XCTUnwrap(element("tag.1", in: runtime.root))
        XCTAssertEqual(frameInRoot(tag).minX, 5 + 80 + 10, legacyBehaviors[4])
        runtime.perform(action: try XCTUnwrap(unlock.style.onTap), on: unlock)
        runtime.perform(action: try XCTUnwrap(tag.style.onTap), on: tag)
        runtime.perform(action: try XCTUnwrap(tag.style.onMenu), on: tag)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["unlockSearchTags", "searchTagMenu.1"], legacyBehaviors[2])
    }

    func testPremiumWithoutTagsShowsTheAddTagsRow() throws {
        let calls = Calls()
        let premium: Value = .record([
            "shown": .bool(true), "title": .string("Add tags"), "titleY": .double(12), "bg": .string("bg"), "bgW": .double(62), "bgY": .double(9),
            "second": .string("to messages"), "secondX": .double(102), "secondY": .double(12), "chevron": .string("chevron"),
            "chevronX": .double(190), "chevronY": .double(15), "chevronW": .double(6), "chevronH": .double(10), "label": .string("Add tags to messages"),
        ])
        let runtime = try make(calls, chips: [], premium: premium)
        let row = try XCTUnwrap(element("premium", in: runtime.root))
        XCTAssertEqual(row.frame.size, CGSize(width: 356, height: 40), legacyBehaviors[5])
        var texts: [Element] = []
        row.forEachDescendant { if $0.kind == .text { texts.append($0) } }
        XCTAssertEqual(texts.first?.frame.minX, 30, legacyBehaviors[5])
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["searchTagsPremium"], legacyBehaviors[5])
    }
}
