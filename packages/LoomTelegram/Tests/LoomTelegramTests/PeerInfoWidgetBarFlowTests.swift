import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

// Legacy behaviour (S-409, BotProfileWidgetTitleBar: the navigation pill over a bot profile that shows its widget):
// - a 40 pt liquid glass capsule (radius 20, shadow, border, tint alpha 0.4) starting at the back button, as wide as its text up to the available space
// - the bot's 32 pt avatar 4 pt in, the title (medium 13, text colour) with the premium / verified status after it, and "@username" or the status (11 pt, grey) under it, both truncated
// - a click (press scale) opens the bot's chat; VoiceOver reads the title as a button
// - the bar owns the pill's frame (centre bar layout, resize); the pill draws inside it

final class PeerInfoWidgetBarFlowTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(60, maxWidth), height: 16)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 32, height: 32) }
    }

    private var taps = 0

    private func text(_ id: Int, _ value: String, size: Double, y: Double) -> Value {
        .record([
            "id": .int(id), "spans": .list([.record(["text": .string(value), "size": .double(size), "weight": "medium", "color": "#000000ff"])]),
            "size": .double(size), "weight": "medium", "x": .double(44), "y": .double(y), "w": .double(60), "h": .double(16),
        ])
    }

    private func runtime() throws -> LoomRuntime {
        let record: Value = .record([
            "w": .double(150), "h": .double(40), "outset": .double(12),
            "texts": .list([text(0, "Widget Bot", size: 13, y: 4), text(1, "@widgetbot", size: 11, y: 20)]),
            "images": .list([.record(["id": .int(0), "name": "peer:42", "x": .double(4), "y": .double(4), "w": .double(32), "h": .double(32)])]),
            "media": .list([.record(["id": .int(0), "name": "peerStatus:42", "x": .double(106), "y": .double(5), "w": .double(16), "h": .double(16)])]),
            "glass": .record(["radius": .double(20), "tint": "", "tintAlpha": .double(0.4), "appearance": "", "shadow": .bool(true)]),
            "fill": "#00000000", "label": "Widget Bot", "radius": .double(20),
        ])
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
        LayoutEngine(measurer: Measurer()).layout(runtime.root, in: CGSize(width: 174, height: 64))
        return runtime
    }

    private func all(_ runtime: LoomRuntime, _ kind: NodeKind) -> [Element] {
        var result: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == kind { result.append($0) } }
        return result
    }

    func testPillShowsAvatarTitleStatusAndBadge() throws {
        let runtime = try runtime()
        XCTAssertTrue(all(runtime, .image).contains { $0.style.image == "peer:42" })
        XCTAssertEqual(all(runtime, .media).map(\.style.image), ["peerStatus:42"])
        XCTAssertEqual(all(runtime, .text).count, 2)
    }

    func testClickOpensTheBotChat() throws {
        let runtime = try runtime()
        var pill: Element?
        runtime.root.forEachDescendant { if $0.style.id == "pill" { pill = $0 } }
        let element = try XCTUnwrap(pill)
        XCTAssertEqual(element.style.accessibilityLabel, "Widget Bot")
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        let delivered = XCTestExpectation(description: "tap delivered")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
        XCTAssertEqual(taps, 1)
    }
}
