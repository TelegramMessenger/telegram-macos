import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class PeerInfoVerifyFlowTests: XCTestCase {
    static let behaviors = [
        "1. Nothing is drawn until the verification emoji file has loaded (legacy PeerView stays .zero until inlinePacksContext.load delivers)",
        "2. The chip is 26 pt tall with a 13 pt radius and the grayForeground fill, at y 0 of the 40 pt row, centred with round((width - chip) / 2)",
        "3. The chip is the name width plus 66 pt wide (avatar 26 + 10 + name + sticker 20 + 10)",
        "4. The avatar is 26x26 at the chip's leading edge",
        "5. The verification emoji is 20x20, 6 pt after the avatar, centred vertically (round((26 - 20) / 2))",
        "6. The name starts 2 pt after the emoji, centred vertically 1 pt up (round((26 - h) / 2) - 1), one line at its measured size",
        "7. The chip is one static text labelled with the peer title (legacy accessibilityLabel / .staticText / no children)",
        "8. A document without the verifyChip marker is refused, so a stale bundle keeps the legacy chip",
    ]

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: min(40, maxWidth), height: 17) }
        func imageSize(_ element: Element) -> CGSize { CGSize(width: 10, height: 10) }
    }

    private static func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom/peer.info.verify.loom"), encoding: .utf8)
    }

    private struct Input {
        var w: Double = 300
        var ready = true
        var nameW: Double = 87
        var nameH: Double = 17
        var title = "Durov's Channel"

        var record: Value {
            .record([
                "w": .double(w), "h": .double(40), "ready": .bool(ready),
                "avatar": .string("peer:42"), "emoji": .string(ready ? "peerVerify:emoji:7" : ""),
                "spans": .list([.record(["text": .string(title), "color": .string("#000000"), "size": .double(14), "weight": .string("regular")])]),
                "label": .string(title),
                "nameW": .double(nameW), "nameH": .double(nameH),
                "fill": .string("#F1F1F4"),
            ])
        }
    }

    private func libraries(_ record: Value) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("peerActions.state") { _, _, update in
            update(record)
            return {}
        }
        libraries.implementAction("peerActions.tap") { _, _ in }
        return libraries
    }

    private func runtime(_ input: Input) throws -> (LoomRuntime, Document) {
        let libraries = libraries(input.record)
        let document = try Document(data: LoomCompiler.compile(Self.source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: input.w, height: 40))
        return (runtime, document)
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func frame(_ runtime: LoomRuntime, _ id: String) throws -> CGRect {
        let e = try XCTUnwrap(element(runtime, id), id)
        var r = e.frame
        var p = e.layoutParent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            p = x.layoutParent
        }
        return r
    }

    func testDocumentMarker() throws {
        let (_, document) = try runtime(Input())
        XCTAssertEqual(document.meta["verifyChip"]?.isTruthy, true, Self.behaviors[7])
        XCTAssertEqual(document.meta["background"]?.asString, "clear", Self.behaviors[1])
    }

    func testNothingIsDrawnBeforeTheEmojiLoads() throws {
        var input = Input()
        input.ready = false
        let (r, _) = try runtime(input)
        XCTAssertNil(element(r, "chip"), Self.behaviors[0])
        XCTAssertNil(element(r, "emoji"), Self.behaviors[0])
        XCTAssertEqual(r.root.frame.height, 40, Self.behaviors[1])
    }

    func testChipGeometry() throws {
        for (w, nameW) in [(300.0, 87.0), (301.0, 87.0), (300.0, 40.5), (260.0, 220.0)] {
            var input = Input()
            input.w = w
            input.nameW = nameW
            let (r, _) = try runtime(input)
            let chipW = nameW + 66
            let chip = try frame(r, "chip")
            XCTAssertEqual(chip, CGRect(x: ((w - chipW) / 2).rounded(), y: 0, width: chipW, height: 26), "\(w) \(nameW) " + Self.behaviors[1] + " " + Self.behaviors[2])
            XCTAssertEqual(element(r, "chip")?.style.cornerRadius, 13, Self.behaviors[1])
            XCTAssertEqual(try frame(r, "avatar"), CGRect(x: chip.minX, y: 0, width: 26, height: 26), Self.behaviors[3])
            XCTAssertEqual(try frame(r, "emoji"), CGRect(x: chip.minX + 32, y: 3, width: 20, height: 20), Self.behaviors[4])
            XCTAssertEqual(try frame(r, "name"), CGRect(x: chip.minX + 54, y: ((26 - 17) / 2.0).rounded() - 1, width: nameW, height: 17), Self.behaviors[5])
        }
    }

    func testNameVerticalPlacementFollowsItsHeight() throws {
        var input = Input()
        input.nameH = 18
        let (r, _) = try runtime(input)
        XCTAssertEqual(try frame(r, "name").minY, 3, Self.behaviors[5])
        XCTAssertEqual(element(r, "name")?.style.lineLimit, 1, Self.behaviors[5])
    }

    func testAccessibility() throws {
        let (r, _) = try runtime(Input())
        XCTAssertEqual(element(r, "chip")?.style.accessibilityLabel, "Durov's Channel", Self.behaviors[6])
        XCTAssertEqual(element(r, "chip")?.style.accessibilityRole, "text", Self.behaviors[6])
        XCTAssertEqual(element(r, "name")?.style.accessibilityRole, "none", Self.behaviors[6])
    }
}
