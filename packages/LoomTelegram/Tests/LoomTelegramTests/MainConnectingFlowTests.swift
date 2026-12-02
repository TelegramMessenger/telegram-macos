import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class MainConnectingFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Hide the pill while online (status nil) and show it for connecting, proxy, waiting for network, updating, connected and updated",
        "Show the spinner only for statuses that add progress",
        "Collapsed pill is a 40 pt circle with the spinner at 10 pt; the text is clipped away",
        "Hovering expands the pill to 10 + 20 + 8 + text + 14 with the text clipped to its width; leaving collapses it",
        "A status change while expanded resizes the pill to the new text",
        "Glass with tint alpha 0.5, shadow and border, radius 20; 0.3 s spring for the size change",
    ]

    private func runtime(_ statuses: @escaping (@escaping (Value) -> Void) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/main.connecting.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("mainShell.connecting") { _, _, update in
            statuses(update)
            return {}
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func layout(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 340, height: 80))
    }

    private func status(_ text: String, progress: Bool, width: Double) -> Value {
        .record(["visible": .bool(true), "text": .string(text), "progress": .bool(progress), "width": .double(width)])
    }

    func testVisibilityAndSpinner() throws {
        var push: ((Value) -> Void)?
        let runtime = try runtime { push = $0 }
        layout(runtime)
        XCTAssertNil(element("connecting", in: runtime.root), legacyBehaviors[0])
        XCTAssertNil(element("progress", in: runtime.root), legacyBehaviors[1])

        push?(status("Connecting...", progress: true, width: 140))
        layout(runtime)
        let pill = try XCTUnwrap(element("connecting", in: runtime.root), legacyBehaviors[0])
        let indicator = try XCTUnwrap(element("progress", in: runtime.root), legacyBehaviors[1])
        XCTAssertNotNil(element("progress", in: pill), "The spinner is part of the glass pill")
        XCTAssertEqual(indicator.style.opacity, 1, legacyBehaviors[1])

        push?(status("Updating...", progress: true, width: 140))
        layout(runtime)
        XCTAssertTrue(element("progress", in: runtime.root) === indicator, "A text change keeps the spinner animating")

        push?(status("Connected", progress: false, width: 120))
        layout(runtime)
        XCTAssertNotNil(element("connecting", in: runtime.root), legacyBehaviors[0])
        XCTAssertNil(element("progress", in: runtime.root), legacyBehaviors[1])

        push?(.record(["visible": .bool(false), "text": .string(""), "progress": .bool(false), "width": .int(40)]))
        layout(runtime)
        XCTAssertNil(element("connecting", in: runtime.root), legacyBehaviors[0])
        XCTAssertNil(element("progress", in: runtime.root), legacyBehaviors[1])

        push?(status("Connecting...", progress: true, width: 140))
        layout(runtime)
        XCTAssertNotNil(element("progress", in: runtime.root), legacyBehaviors[1])
    }

    func testHoverExpandsAndCollapses() throws {
        var push: ((Value) -> Void)?
        let runtime = try runtime { push = $0 }
        push?(status("Waiting for network", progress: true, width: 180))
        layout(runtime)
        let pill = try XCTUnwrap(element("connecting", in: runtime.root))
        XCTAssertEqual(frameInRoot(pill), CGRect(x: 20, y: 20, width: 40, height: 40), legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("progress", in: runtime.root))).origin, CGPoint(x: 30, y: 30), legacyBehaviors[2])
        XCTAssertEqual(pill.style.animation, 0.3, legacyBehaviors[5])
        XCTAssertTrue(runtime.handle("hover", [.bool(true)]))
        layout(runtime)
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("connecting", in: runtime.root))).width, 180, legacyBehaviors[3])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("progress", in: runtime.root))).origin, CGPoint(x: 30, y: 30), legacyBehaviors[3])
        push?(status("Connecting...", progress: true, width: 130))
        layout(runtime)
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("connecting", in: runtime.root))).width, 130, legacyBehaviors[4])
        XCTAssertTrue(runtime.handle("hover", [.bool(false)]))
        layout(runtime)
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("connecting", in: runtime.root))).width, 40, legacyBehaviors[3])
    }

    func testHiddenStatusRetainsDisclosureUntilVisibleLeave() throws {
        var push: ((Value) -> Void)?
        let runtime = try runtime { push = $0 }
        push?(status("Connecting...", progress: true, width: 136))
        XCTAssertTrue(runtime.handle("hover", [.bool(true)]))
        layout(runtime)

        push?(.record(["visible": .bool(false), "text": .string(""), "progress": .bool(false), "width": .int(40)]))
        layout(runtime)
        XCTAssertNil(element("connecting", in: runtime.root))
        XCTAssertTrue(runtime.handle("hover", [.bool(false)]))
        layout(runtime)

        push?(status("Updated", progress: false, width: 106))
        layout(runtime)
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("connecting", in: runtime.root))).width, 106)

        XCTAssertTrue(runtime.handle("hover", [.bool(false)]))
        layout(runtime)
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("connecting", in: runtime.root))).width, 40)
    }
}
