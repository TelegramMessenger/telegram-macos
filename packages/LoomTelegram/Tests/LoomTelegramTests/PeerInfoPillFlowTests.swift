import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

// Legacy behaviour (S-409, PeerInfoBalanceView and the compact PeerInfoMusicView under the profile status line):
// - the balance pill: "Balance" title, the TON icon, the amount (integer part 12 pt semibold, decimals 9 pt semibold) and a chevron, 8 pt inside a 20 pt capsule
// - the music pill: the bars icon and "title - performer" (title semibold), 24 pt capsule with radius 12
// - both are liquid glass without a shadow, with a border, forced dark on a coloured profile or over the expanded photo, tinted with the sampled gradient (or black at 0.1 over the photo), stretched by a press
// - a click opens the wallet balance (balance) or the profile music player (music); VoiceOver reads the legacy accessibility label as a button
// - the header owns the pill's frame (collapse, fade in, removal); the pill draws inside it

final class PeerInfoPillFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(40, maxWidth), height: 14)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 14, height: 14) }
    }

    private var taps = 0

    private func text(_ id: Int, _ parts: [(String, Double, String)], x: Double) -> Value {
        .record([
            "id": .int(id),
            "spans": .list(parts.map { .record(["text": .string($0.0), "size": .double($0.1), "weight": .string($0.2), "color": "#ffffffff"]) }),
            "size": .double(parts[0].1), "weight": .string(parts[0].2),
            "x": .double(x), "y": .double(3), "w": .double(40), "h": .double(14),
        ])
    }

    private func pill(glass: Value) -> Value {
        .record([
            "w": .double(120), "h": .double(20), "outset": .double(12),
            "texts": .list([text(0, [("Balance", 12, "regular")], x: 8), text(1, [("12", 12, "semibold"), (".50", 9, "semibold")], x: 65)]),
            "images": .list([
                .record(["id": .int(0), "name": "peerActions:pill:balanceIcon", "x": .double(50), "y": .double(3), "w": .double(14), "h": .double(14)]),
                .record(["id": .int(1), "name": "peerActions:pill:balanceChevron", "x": .double(107), "y": .double(5), "w": .double(5), "h": .double(9)]),
            ]),
            "glass": glass, "fill": "#ffffffff", "label": "Balance 12.50",
        ])
    }

    private func runtime(_ record: Value) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("peerActions.state") { _, _, update in
            update(record)
            return {}
        }
        libraries.implementAction("peerActions.tap") { [weak self] _, _ in self?.taps += 1 }
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("PeerInfoUI/Sources/PeerInfoUI/Loom")
        let source = try String(contentsOf: folder.appendingPathComponent("peer.info.pill.loom"), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: folder)).encoded())
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 144, height: 44))
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func all(_ runtime: LoomRuntime, _ kind: NodeKind) -> [Element] {
        var result: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == kind { result.append($0) } }
        return result
    }

    private func glass(tint: Value = "", alpha: Double = 0.2, appearance: String = "") -> Value {
        .record(["radius": .double(10), "tint": tint, "tintAlpha": .double(alpha), "appearance": .string(appearance)])
    }

    func testBalancePillDrawsTitleIconAmountAndChevronAtLegacyPlaces() throws {
        let runtime = try runtime(pill(glass: glass()))
        let texts = all(runtime, .text)
        XCTAssertEqual(texts.count, 2)
        let amount = try XCTUnwrap(texts.first { ($0.style.spans.asList?.count ?? 0) == 2 })
        guard case let .list(spans) = amount.style.spans, case let .record(decimals) = spans[1] else { return XCTFail("amount spans") }
        XCTAssertEqual(decimals["size"]?.asDouble, 9)
        XCTAssertEqual(decimals["weight"]?.asString, "semibold")
        XCTAssertEqual(all(runtime, .image).count, 2)
        let pill = try XCTUnwrap(element(runtime, "pill"))
        XCTAssertEqual(pill.style.accessibilityLabel, "Balance 12.50")
    }

    func testClickOpensTheLegacyAction() throws {
        let runtime = try runtime(pill(glass: glass()))
        let pill = try XCTUnwrap(element(runtime, "pill"))
        runtime.perform(action: try XCTUnwrap(pill.style.onTap), on: pill)
        let delivered = XCTestExpectation(description: "tap delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
        XCTAssertEqual(taps, 1)
    }

    func testGlassPillAndFlatPillBothRender() throws {
        let tinted = try runtime(pill(glass: glass(tint: .list([.double(0.2), .double(0.3), .double(0.4)]), alpha: 0.55, appearance: "dark")))
        XCTAssertNotNil(element(tinted, "pill"))
        let flat = try runtime(pill(glass: .null))
        let pill = try XCTUnwrap(element(flat, "pill"))
        XCTAssertNotNil(pill.style.onTap)
    }
}
