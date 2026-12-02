import AppKit
import XCTest
@testable import LoomUI
import LoomCompiler
import LoomCore
import LoomTelegram

final class ChatHistoryDrawnTopicFlowTests: XCTestCase {
    private func screen() throws -> Document {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.history.list.drawn")
        let source = try String(contentsOf: file.appendingPathExtension("loom"), encoding: .utf8)
        let path = file.appendingPathExtension("loom").standardizedFileURL.resolvingSymlinksInPath()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                                modules: LoomModules.fileResolver(root: path.deletingLastPathComponent()), sourceID: path.path)
        XCTAssertEqual(document.encoded(), try LoomScreenBuild.binary(at: file.appendingPathExtension("loomb"), profile: .telegram))
        return document
    }

    private func span(_ part: String) -> Value {
        .list([.record(["host": .string("scope/3.1.\(part)"), "gen": .int(19), "text": .string(part)])])
    }

    private func chrome(chip: CGPoint) -> Value {
        .record([
            "sx": .double(0), "av": .list([]), "boxes": .list([]), "lines": .list([]), "marks": .list([]), "dots": .list([]),
            "spins": .list([]), "media": .list([]), "op": .list([]),
            "parts": .list([.record(["s": span("c.ct"), "x": .double(Double(chip.x)), "y": .double(Double(chip.y)), "ps": .double(1.03), "id": .string("ct3")])]),
            "clock": .null, "share": .null, "overlay": .null, "ospin": .null, "fc": .null
        ])
    }

    private func topicBubble(chip: CGPoint, list: Bool = false) -> Value {
        .record([
            "fill": .string("fill"), "fm": .string("stretch"), "mask": .string("mask"),
            "direct": .bool(false), "slice": .string("slice 16 21 15 16"), "assetScale": .double(2),
            "x": .int(31), "y": .int(3), "w": .int(160), "h": .int(66),
            "text": span("t"), "tx": .int(42), "ty": .int(33),
            "time": span("d"), "dx": .int(135), "dy": .int(52),
            "edit": .null, "ex": .int(0), "ey": .int(0),
            "state": .null, "sx": .int(0), "sy": .int(0), "sw": .int(0), "sh": .int(0),
            "read": .null, "rx": .int(0), "ry": .int(0), "rw": .int(0), "rh": .int(0),
            "chrome": chrome(chip: chip), "list": .bool(list)
        ])
    }

    private func row(_ key: Int, _ height: Double) -> Value {
        .record(["h": .double(height), "k": .int(key), "r": .int(1)])
    }

    private func drawn(_ payload: Value, height: Double = 72) throws -> Element {
        let document = try screen()
        let libraries = LoomLibraries([LoomTelegramLibraries.chatHistoryDrawn])
        libraries.implement("chatHistoryDrawn.presentation") { arguments in
            guard arguments.count == 2, arguments[0] == .int(3) else { return .null }
            return payload
        }
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.set("rows", .list([row(3, height)]))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let realized = try XCTUnwrap(runtime.realize(list, row: 0))
        return try XCTUnwrap(firstChildPath(from: realized, to: "m3"), "the drawn row is not reachable through first children")
    }

    private func firstChildPath(from row: Element, to id: String) -> Element? {
        var element = row
        for _ in 0 ..< 4 {
            if element.style.id == id { return element }
            guard let child = element.children.first else { return nil }
            element = child
        }
        return element.style.id == id ? element : nil
    }

    private func placed(_ element: Element, in row: Element) -> CGPoint {
        var point = CGPoint.zero
        var current: Element? = element
        while let node = current, node !== row {
            if !node.kind.isTransparent {
                point.x += node.style.offsetX
                point.y += node.style.offsetY
            }
            current = node.parent
        }
        return point
    }

    private func leaves(_ row: Element) -> [Element] {
        var result: [Element] = []
        row.forEachDescendant { if $0.kind == .image || $0.kind == .text || $0.kind == .media { result.append($0) } }
        return result
    }

    func testTopicChipIsOneChromeTextAtTheSideAccessoryOriginOverTheBubbleAndAboveTheBody() throws {
        let chip = CGPoint(x: 43, y: 9)
        let row = try drawn(topicBubble(chip: chip))
        let parts = leaves(row)
        let chipIndex = try XCTUnwrap(parts.firstIndex { $0.style.spans == span("c.ct") })
        let bodyIndex = try XCTUnwrap(parts.firstIndex { $0.style.spans == span("t") })
        let maskIndex = try XCTUnwrap(parts.firstIndex { $0.style.image == "mask" })
        XCTAssertEqual(parts.filter { $0.style.spans == span("c.ct") }.count, 1)
        XCTAssertEqual(placed(parts[chipIndex], in: row), chip)
        XCTAssertEqual(placed(parts[bodyIndex], in: row), CGPoint(x: 42, y: 33))
        XCTAssertLessThan(maskIndex, chipIndex)
        XCTAssertLessThan(bodyIndex, chipIndex)
        XCTAssertNil(parts[chipIndex].style.width)
        XCTAssertNil(parts[chipIndex].style.height)
        XCTAssertFalse(parts[chipIndex].style.clip)
    }

    func testTopicChipPressScalesLikeLegacyAndLeavesTheTapToTheDrawnRowRegionRoute() throws {
        let row = try drawn(topicBubble(chip: CGPoint(x: 43, y: 9)))
        let chip = try XCTUnwrap(leaves(row).first { $0.style.spans == span("c.ct") })
        XCTAssertEqual(chip.style.pressScale, 1.03, accuracy: 0.0001)
        XCTAssertEqual(chip.style.id, "ct3")
        var current: Element? = chip
        while let node = current, node !== row {
            XCTAssertNil(node.style.onTap, "\(node.kind) on the chip path takes the tap away from the native topic region")
            if node !== chip { XCTAssertEqual(node.style.pressScale, 1) }
            current = node.parent
        }
        var taps = 0
        row.forEachDescendant { if $0.style.onTap != nil { taps += 1 } }
        XCTAssertEqual(taps, 0)
    }

    func testListRowsKeepTheChipWithoutTheBubbleBackdrop() throws {
        let chip = CGPoint(x: 68, y: 24)
        let row = try drawn(topicBubble(chip: chip, list: true))
        let parts = leaves(row)
        XCTAssertFalse(parts.contains { $0.style.image == "mask" })
        let text = try XCTUnwrap(parts.first { $0.style.spans == span("c.ct") })
        XCTAssertEqual(placed(text, in: row), chip)
    }
}
