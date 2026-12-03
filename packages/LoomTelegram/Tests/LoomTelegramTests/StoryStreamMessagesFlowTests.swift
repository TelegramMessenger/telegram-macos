import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class StoryStreamMessagesFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a message bubble is x = 10, 3 pt above and below its row, as wide as its content and 6 pt shorter than its row; a paid message fills it with the star colour and sparkles",
        "an avatar tap and a right click on the bubble ask for the message menu; a tap on a pinned pill focuses its message, a right click on it asks for the menu",
        "pinned paid messages sit in a 30 pt horizontal strip 40 pt above the bottom, behind a 40 pt spacer row at the end of the list",
        "the list starts 35 pt below the top, ends 5 pt above the bottom and hides when a message is being hidden",
        "floating star reactions rise in a 100 pt column at the trailing edge, at most 60 at once",
        "new messages scale in from 0.01 over 0.6 s without a fade, the first batch staggered 0.05 s from the newest; pinned pills scale in from 0.1; a focused message dips to 0.7 opacity for a second",
        "the star-message preview is the same bubble centred in its row at full star colour and takes no menu",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var emitted: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func loomDirectory() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom")
    }

    private func document() throws -> Document {
        let directory = loomDirectory()
        let source = try String(contentsOf: directory.appendingPathComponent("stories.stream.messages.loom"), encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: LoomModules.fileResolver(root: directory))
        return try Document(data: compiled.encoded())
    }

    private func text(_ id: String, x: Double, y: Double, glow: Bool) -> Value {
        .record(["id": .string(id), "s": .list([.record(["text": .string(id)])]), "x": .double(x), "y": .double(y), "glow": .bool(glow)])
    }

    private func message(_ id: Int, width: Double = 120, height: Double = 26, paid: Bool = false, flash: Double = 0, delay: Double = 0, ins: Bool = false, t0: Double = 1000) -> Value {
        .record([
            "id": .string("ssm.\(id)"), "kind": .string("message"), "h": .double(height + 6),
            "bw": .double(width), "bh": .double(height),
            "bg": .string(paid ? "#3E9CDF99" : ""), "blur": .bool(false), "spark": .bool(paid), "ins": .bool(ins), "t0": .double(t0),
            "av": .record(["n": .string("peer:\(id)"), "x": .double(2), "y": .double(2), "label": .string("Photo")]),
            "texts": .list([text("name", x: 32, y: 5, glow: !paid), text("body", x: 32, y: 5, glow: !paid)]),
            "chips": .list([]), "icons": .list([]), "labels": .list([]),
            "label": .string("Alice"), "value": .string("hello"), "d": .double(delay), "flash": .double(flash),
        ])
    }

    private func fixed(_ id: Int, width: Double = 106, container: Double = 92, progress: Double = 40, live: Bool = true, ins: Bool = false) -> Value {
        .record([
            "id": .string("ssf.\(id)"), "w": .double(width), "cw": .double(container), "pw": .double(progress),
            "live": .bool(live), "ins": .bool(ins), "t0": .double(2000), "it0": .double(3000), "remain": .double(30), "color": .string("#E4A20AFF"), "tint": .string("#E4A20A33"), "members": .string("#2C2C2E80"),
            "av": .record(["n": .string("peer:\(id)"), "x": .double(2), "y": .double(4), "label": .string("Photo")]),
            "texts": .list([text("name", x: 32, y: 7, glow: false)]),
            "label": .string("Alice"), "value": .string("250 Stars"),
        ])
    }

    private func spacer() -> Value {
        .record(["id": .string("ssm.-1"), "kind": .string("spacer"), "h": .double(40)])
    }

    private func bubble(_ id: Int) -> Value {
        .record([
            "id": .string("ssr.\(id)"), "n": .string("storyStream:reaction:\(id)"), "w": .double(40), "h": .double(16),
            "x": .double(30), "y": .double(300),
            "dx": .list([.double(0), .double(4), .double(0)]), "dy": .list([.double(0), .double(-150), .double(-300)]),
            "op": .list([.double(0.5), .double(1), .double(0)]), "sc": .list([.double(0.9), .double(1.05), .double(1)]),
            "t": .list([.double(0), .double(0.5), .double(1)]), "dur": .double(6),
        ])
    }

    private func run(rows: [Value], fixed: [Value] = [], bubbles: [Value] = [], hidden: Bool = false, width: Double = 320, height: Double = 400) throws -> (LoomRuntime, Sink) {
        let sink = Sink()
        let runtime = LoomRuntime(document: try document(), libraries: LoomTelegramLibraries.registry(), trust: .app)
        runtime.delegate = sink
        runtime.activateSources()
        let state: Value = .record([
            "w": .double(width), "h": .double(height),
            "rows": .list(rows), "fixed": .list(fixed), "bubbles": .list(bubbles), "hidden": .bool(hidden),
            "stops": .list([.double(0), .double(0.1), .double(0.9), .double(1)]), "endColor": .string("#000000FF"), "animated": .bool(false),
        ])
        XCTAssertTrue(runtime.handle("update", [state]))
        _ = runtime.flush()
        for value in rows + fixed {
            if case let .record(record) = value, let id = record["id"]?.asString {
                _ = runtime.realizeRow(withId: id)
            }
        }
        _ = runtime.flush()
        runtime.root.invalidateSubtreeLayout()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: height))
        return (runtime, sink)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var found: Element? = runtime.root.style.id == id ? runtime.root : nil
        runtime.root.forEachDescendant { if found == nil, $0.style.id == id { found = $0 } }
        return found
    }

    func testBubbleSizeAndPlacementFollowTheRecord() throws {
        let (runtime, _) = try run(rows: [message(1, width: 140, height: 26), message(2, width: 90, height: 52, paid: true)])
        let first = try XCTUnwrap(element("ssm.1", in: runtime), Self.legacyBehaviour[0])
        XCTAssertEqual(first.frame.size, CGSize(width: 140, height: 26), Self.legacyBehaviour[0])
        XCTAssertEqual(first.frame.minX, 10, Self.legacyBehaviour[0])
        let second = try XCTUnwrap(element("ssm.2", in: runtime))
        XCTAssertEqual(second.frame.size, CGSize(width: 90, height: 52))
        XCTAssertEqual(second.frame.minY - first.frame.maxY, 3 + 3, "rows are 3 pt apart above and below each bubble")
    }

    func testInsertedRowsKeepTheGeometryOfSettledRows() throws {
        let (runtime, _) = try run(rows: [message(1, width: 140, height: 26, delay: 0.1, ins: true), message(2, width: 90, height: 52, paid: true, flash: 5000, ins: true)], fixed: [fixed(3, ins: true)])
        XCTAssertEqual(try XCTUnwrap(element("ssm.1", in: runtime)).frame.size, CGSize(width: 140, height: 26), Self.legacyBehaviour[0])
        XCTAssertEqual(try XCTUnwrap(element("ssm.2", in: runtime)).frame.size, CGSize(width: 90, height: 52), Self.legacyBehaviour[0])
        XCTAssertEqual(try XCTUnwrap(element("ssf.3", in: runtime)).frame.size, CGSize(width: 92, height: 30), Self.legacyBehaviour[2])
    }

    func testFirstBatchScalesInWithStaggeredHoldsAndNoFade() throws {
        let rows = [message(1, delay: 0.10, ins: true, t0: 1234), message(2, delay: 0.05, ins: true, t0: 1234), message(3, delay: 0, ins: true, t0: 1234)]
        let (runtime, _) = try run(rows: rows)
        let first = try XCTUnwrap(try XCTUnwrap(element("ssm.1", in: runtime)).style.keyframes, Self.legacyBehaviour[5])
        let second = try XCTUnwrap(try XCTUnwrap(element("ssm.2", in: runtime)).style.keyframes, Self.legacyBehaviour[5])
        let last = try XCTUnwrap(try XCTUnwrap(element("ssm.3", in: runtime)).style.keyframes, Self.legacyBehaviour[5])
        XCTAssertEqual(first.values["scale"], [0.01, 0.01, 1], Self.legacyBehaviour[5])
        XCTAssertEqual(last.values["scale"], [0.01, 1], Self.legacyBehaviour[5])
        XCTAssertNil(first.values["opacity"], Self.legacyBehaviour[5])
        XCTAssertEqual(first.since, 1234)
        XCTAssertEqual(first.duration, 0.7, accuracy: 1e-9, Self.legacyBehaviour[5])
        XCTAssertEqual(second.duration, 0.65, accuracy: 1e-9, Self.legacyBehaviour[5])
        XCTAssertEqual(last.duration, 0.6, accuracy: 1e-9, Self.legacyBehaviour[5])
        let firstHold = try XCTUnwrap(first.times?[1])
        let secondHold = try XCTUnwrap(second.times?[1])
        XCTAssertEqual(firstHold * first.duration, 0.10, accuracy: 1e-9, Self.legacyBehaviour[5])
        XCTAssertEqual(secondHold * second.duration, 0.05, accuracy: 1e-9, Self.legacyBehaviour[5])
    }

    func testSettledRowsCarryNoTimelineAndFlashOnlyWhenFocused() throws {
        let (runtime, _) = try run(rows: [message(1), message(2, flash: 5000)])
        XCTAssertNil(try XCTUnwrap(element("ssm.1", in: runtime)).style.keyframes, Self.legacyBehaviour[5])
        XCTAssertNil(try XCTUnwrap(element("ssm.2", in: runtime)).style.keyframes)
        var flashes = 0
        runtime.root.forEachDescendant { if $0.style.keyframes?.values["opacity"] == [1, 0.7, 0.7, 1] { flashes += 1 } }
        XCTAssertEqual(flashes, 1, Self.legacyBehaviour[1])
    }

    func testPinnedPillDrainsFromItsCreationClock() throws {
        let (runtime, _) = try run(rows: [message(1), spacer()], fixed: [fixed(3, live: true, ins: true)])
        let pill = try XCTUnwrap(element("ssf.3", in: runtime))
        XCTAssertEqual(pill.style.keyframes?.values["scale"], [0.1, 1], Self.legacyBehaviour[2])
        XCTAssertEqual(pill.style.keyframes?.since, 3000, Self.legacyBehaviour[2])
        var drains = 0
        runtime.root.forEachDescendant { if let k = $0.style.keyframes, k.values["width"] != nil { drains += 1; XCTAssertEqual(k.since, 2000, Self.legacyBehaviour[2]) } }
        XCTAssertEqual(drains, 1)
    }

    func testStarMessagePreviewComponentCentresTheBubbleAndTakesNoMenu() throws {
        let directory = loomDirectory()
        let source = "import \"./stories.stream.row.loom\"\nstate r = [\"h\": 0]\nStreamPreview(r: r)\n"
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: LoomModules.fileResolver(root: directory))
        let runtime = LoomRuntime(document: try Document(data: compiled.encoded()), libraries: LoomTelegramLibraries.registry(), trust: .app)
        runtime.activateSources()
        runtime.set("r", message(0, width: 120, height: 26, paid: true))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 300, height: 32))
        var preview: Element? = runtime.root.style.id == "preview" ? runtime.root : nil
        var bubble: Element?
        runtime.root.forEachDescendant {
            if preview == nil, $0.style.id == "preview" { preview = $0 }
            if bubble == nil, $0.frame.size == CGSize(width: 120, height: 26) { bubble = $0 }
        }
        XCTAssertEqual(try XCTUnwrap(preview, Self.legacyBehaviour[6]).frame.height, 32, Self.legacyBehaviour[6])
        XCTAssertEqual(try XCTUnwrap(bubble, Self.legacyBehaviour[6]).frameInRoot.minX, 90, Self.legacyBehaviour[6])
        XCTAssertNil(preview?.style.onMenu, Self.legacyBehaviour[6])
    }

    func testRebuiltRowKeepsItsInsertTimelineSoAnUpdateDoesNotRestartIt() throws {
        let before = try run(rows: [message(1, width: 120, delay: 0.1, ins: true, t0: 1234)]).0
        let after = try run(rows: [message(1, width: 170, paid: true, delay: 0.1, ins: true, t0: 1234)]).0
        let first = try XCTUnwrap(try XCTUnwrap(element("ssm.1", in: before)).style.keyframes, Self.legacyBehaviour[5])
        let second = try XCTUnwrap(try XCTUnwrap(element("ssm.1", in: after)).style.keyframes, Self.legacyBehaviour[5])
        XCTAssertEqual(first, second, Self.legacyBehaviour[5])
    }

    func testTapsAndMenusAskTheHostForTheMessage() throws {
        let (runtime, sink) = try run(rows: [message(7), spacer()], fixed: [fixed(9)])
        let bubble = try XCTUnwrap(element("ssm.7", in: runtime), Self.legacyBehaviour[1])
        XCTAssertNotNil(bubble.style.onMenu, Self.legacyBehaviour[1])
        runtime.perform(action: try XCTUnwrap(bubble.style.onMenu), on: bubble)
        XCTAssertEqual(sink.emitted.last?.0, "menu", Self.legacyBehaviour[1])
        XCTAssertEqual(sink.emitted.last?.1.first?.text, "ssm.7", Self.legacyBehaviour[1])

        let pill = try XCTUnwrap(element("ssf.9", in: runtime), Self.legacyBehaviour[1])
        runtime.perform(action: try XCTUnwrap(pill.style.onTap), on: pill)
        XCTAssertEqual(sink.emitted.last?.0, "focus", Self.legacyBehaviour[1])
        XCTAssertEqual(sink.emitted.last?.1.first?.text, "ssf.9", Self.legacyBehaviour[1])
        runtime.perform(action: try XCTUnwrap(pill.style.onMenu), on: pill)
        XCTAssertEqual(sink.emitted.last?.0, "menu", Self.legacyBehaviour[1])
    }

    func testPinnedStripSitsAboveTheBottomBehindASpacerRow() throws {
        let (runtime, _) = try run(rows: [message(1), spacer()], fixed: [fixed(3), fixed(4)], height: 400)
        let strip = try XCTUnwrap(element("ssm.fixed", in: runtime), Self.legacyBehaviour[2])
        XCTAssertEqual(strip.frame.height, 30, Self.legacyBehaviour[2])
        XCTAssertEqual(strip.frame.minY, 400 - 40, Self.legacyBehaviour[2])
        XCTAssertEqual(try XCTUnwrap(element("ssm.-1", in: runtime)).frame.height, 40, Self.legacyBehaviour[2])
        let first = try XCTUnwrap(element("ssf.3", in: runtime))
        let second = try XCTUnwrap(element("ssf.4", in: runtime))
        XCTAssertEqual(first.frame.height, 30, Self.legacyBehaviour[2])
        XCTAssertEqual(first.frame.width, 92, Self.legacyBehaviour[2])
        XCTAssertEqual(second.frame.minX - first.frame.maxX, 4 + 10, "each pill is inset 10 pt before and 4 pt after")
    }

    func testStripIsAbsentWithoutPinnedMessages() throws {
        let (runtime, _) = try run(rows: [message(1)])
        XCTAssertNil(element("ssm.fixed", in: runtime), Self.legacyBehaviour[2])
    }

    func testListFrameTopInsetAndHiding() throws {
        let (runtime, _) = try run(rows: [message(1)], hidden: true, height: 400)
        let list = try XCTUnwrap(element("ssm.list", in: runtime), Self.legacyBehaviour[3])
        XCTAssertEqual(list.frame.size, CGSize(width: 320, height: 395), Self.legacyBehaviour[3])
        let scroll = try XCTUnwrap(element("ssm.scroll", in: runtime), Self.legacyBehaviour[3])
        XCTAssertEqual(scroll.style.opacity, 0, Self.legacyBehaviour[3])
        let pad = try XCTUnwrap(element("ssm.pad", in: runtime), Self.legacyBehaviour[3])
        XCTAssertEqual(pad.frame.height, 35, Self.legacyBehaviour[3])
    }

    func testShortContentSitsAtTheBottomOfTheList() throws {
        let (runtime, _) = try run(rows: [message(1)], height: 400)
        let scroll = try XCTUnwrap(element("ssm.scroll", in: runtime), Self.legacyBehaviour[3])
        XCTAssertTrue(scroll.anchorsBottom, Self.legacyBehaviour[3])
    }

    func testReactionsRiseInTheTrailingColumn() throws {
        let (runtime, _) = try run(rows: [message(1)], bubbles: [bubble(1), bubble(2)], width: 320)
        let column = try XCTUnwrap(element("ssm.reactions", in: runtime), Self.legacyBehaviour[4])
        XCTAssertEqual(column.frame.width, 100, Self.legacyBehaviour[4])
        XCTAssertEqual(column.frame.minX, 220, Self.legacyBehaviour[4])
        XCTAssertNotNil(element("ssr.1", in: runtime), Self.legacyBehaviour[4])
        XCTAssertNotNil(element("ssr.2", in: runtime), Self.legacyBehaviour[4])
    }
}
