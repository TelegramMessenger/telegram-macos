import CoreGraphics
import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class StoryRecordingFlowTests: XCTestCase {
    private func runtime() throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.viewer.recording.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: [:]), lazy: false, trust: .app)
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
        return element.frame.offsetBy(dx: origin.x + element.style.offsetX, dy: origin.y + element.style.offsetY)
    }

    private func image(_ w: Double, _ h: Double, x: Double = 0, y: Double = 0) -> Value {
        .record(["name": .string("storyRecording:n"), "w": .double(w), "h": .double(h), "x": .double(x), "y": .double(y)])
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) throws -> Element {
        _ = runtime.flush()
        let root = try XCTUnwrap(runtime.root)
        LayoutEngine(measurer: FixedMeasurer()).layout(root, in: size)
        return root
    }

    func testHudLaysOutDotTimerAndHintOnTheBetaGrid() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [.record([
            "part": .string("hud"), "w": .double(326), "h": .double(50),
            "hud": .record([
                "accent": .string("#0088ffff"), "text": .string("#ffffffff"), "timer": .string("0:03,25"), "hint": .string("Release outside this box to cancel"),
                "hintX": .double(125), "hintW": .double(107), "hintWrap": .double(116),
            ]),
        ])])
        let root = try layout(runtime, size: CGSize(width: 326, height: 50))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("recording.bg", in: root))), CGRect(x: 0, y: 0, width: 326, height: 50))
        let dot = frameInRoot(try XCTUnwrap(element("recording.dot", in: root)))
        XCTAssertEqual(dot, CGRect(x: 20, y: 18, width: 14, height: 14))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("recording.timer", in: root))).minX, 44)
        let hint = frameInRoot(try XCTUnwrap(element("recording.hint", in: root)))
        XCTAssertEqual(hint.midX, 125 + 107 / 2, accuracy: 1)
        XCTAssertNil(element("recording.status", in: root))
    }

    func testLockCapsuleStaysTopAnchoredWhileItShrinks() throws {
        func capsule(height: Double) throws -> CGRect {
            let runtime = try self.runtime()
            _ = runtime.handle("update", [.record([
                "part": .string("lock"), "w": .double(26), "h": .double(50),
                "lock": .record([
                    "h": .double(height), "percent": .double(1), "bg": .string("#282e33ff"), "border": .string("#0088ffff"),
                    "head": image(14, 10, x: 6, y: 4), "body": image(14, 12, x: 6, y: 8), "arrow": image(10, 6, x: 8),
                ]),
            ])])
            let root = try layout(runtime, size: CGSize(width: 26, height: 50))
            return frameInRoot(try XCTUnwrap(element("recording.lock", in: root)))
        }
        XCTAssertEqual(try capsule(height: 50), CGRect(x: 0, y: 0, width: 26, height: 50))
        XCTAssertEqual(try capsule(height: 30), CGRect(x: 0, y: 0, width: 26, height: 30))
    }

    func testOverlayHostsTheBlobUnderTheCircleAndStateIcon() throws {
        let runtime = try runtime()
        _ = runtime.handle("update", [.record([
            "part": .string("overlay"), "w": .double(120), "h": .double(120),
            "overlay": .record(["circle": .string("#ec6657ff"), "label": .string("Send"), "icon": image(30, 30)]),
        ])])
        let root = try layout(runtime, size: CGSize(width: 120, height: 120))
        let blob = try XCTUnwrap(element("overlay.blob", in: root))
        XCTAssertEqual(blob.kind, .media)
        XCTAssertEqual(blob.style.image, "storyRecording:blob")
        let top = try XCTUnwrap(element("overlay.top", in: root))
        XCTAssertTrue(top.style.aboveNatives)
        XCTAssertFalse(blob.style.aboveNatives)
        XCTAssertTrue(top.parent === blob.parent)
        XCTAssertEqual(top.children.map { $0.style.id }, ["overlay.circle", "overlay.state"])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("overlay.circle", in: root))), CGRect(x: 20, y: 20, width: 80, height: 80))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("overlay.state", in: root))), CGRect(x: 45, y: 45, width: 30, height: 30))
    }
}
