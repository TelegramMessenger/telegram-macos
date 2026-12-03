import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputAccessoryMediaFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ReplyModel and EditMessageModel put a 30 pt TransformImageView at (leftInset 8, mediaTopInset 4) inside the panel, which starts 10 pt in",
        "With media the header moves by mediaInset (36) and the message layout's cutout moves its first line 36 pt in",
        "ChatInputAccessory.updateProgress: a 20 pt ProgressIndicator in the text colour while the edit is loading, a 20 pt RadialProgressView (clear disc, accent ring, twist) with .ImpossibleFetching(progress) while it uploads; both sit at the accessory's origin, on top, and a click on them clicks the dismiss button",
        "No thumbnail or progress without media or an edit in flight",
    ]

    private func runtime(calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.accessory.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["chatAccessory.tap", "chatAccessory.dismiss", "chatAccessory.pick", "ui.menu"] {
            libraries.implementAction(name) { args, _ in calls(name, args) }
        }
        libraries.implement("chatAccessory.menu") { _ in .list([]) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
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

    private func all(in root: Element, _ matches: (Element) -> Bool) -> [Element] {
        (matches(root) ? [root] : []) + root.children.flatMap { all(in: $0, matches) }
    }

    private func content() -> Value {
        .record(LoomRecord([
            "line": .string("chatAccessory:line:1:76"), "lineX": .double(10), "lineY": .double(0), "lineH": .double(38),
            "header": .list([.record(LoomRecord(["text": .string("Edit Message"), "size": .double(13), "weight": .string("medium"), "color": .string("#3e88f7ff")]))]),
            "headerX": .double(54), "headerY": .double(2), "headerW": .double(90),
            "message": .list([.record(LoomRecord(["text": .string("Photo"), "size": .double(13), "weight": .string("regular"), "color": .string("#000000ff")]))]),
            "messageX": .double(54), "messageY": .double(19), "messageW": .double(40),
            "quote": .string(""), "quoteX": .double(0), "quoteY": .double(0), "quoteW": .double(0), "quoteH": .double(0),
            "poll": .string(""), "pollX": .double(0), "pollY": .double(0), "pollW": .double(0), "pollH": .double(0),
            "label": .string("Edit Message. Photo"),
        ]))
    }

    private func update(_ runtime: LoomRuntime, content: Value, thumb: String = "", progress: Value = .string("")) {
        let value: Value = .record(LoomRecord([
            "width": .double(380), "height": .double(38), "dismiss": .string("chatAccessory:dismiss:1"),
            "dismissX": .double(350), "dismissY": .double(7), "dismissW": .double(24), "dismissH": .double(24),
            "hasTap": .bool(false), "dismissLabel": .string("Discard prepared content"), "content": content,
            "thumb": .string(thumb), "thumbX": .double(18), "thumbY": .double(4), "progress": progress,
        ]))
        XCTAssertTrue(runtime.handle("update", [value]))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 380, height: 38))
    }

    func testThumbnailSitsAtTheLegacyImageFrame() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, content: content(), thumb: "chatAccessory:thumb:e:1:0:5:0:7:p")
        let thumb = try XCTUnwrap(element("thumb", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(thumb.kind, .image, legacyBehaviors[0])
        XCTAssertEqual(thumb.style.image, "chatAccessory:thumb:e:1:0:5:0:7:p", legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(thumb), CGRect(x: 18, y: 4, width: 30, height: 30), legacyBehaviors[0])
        let texts = all(in: runtime.root) { $0.kind == .text }
        XCTAssertEqual(frameInRoot(texts[0]).origin, CGPoint(x: 54, y: 2), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(texts[1]).origin, CGPoint(x: 54, y: 19), legacyBehaviors[1])
    }

    func testLoadingEditShowsTheSpinnerAtTheOrigin() throws {
        var calls: [String] = []
        let runtime = try runtime(calls: { name, _ in calls.append(name) })
        let progress: Value = .record(LoomRecord(["kind": .string("loading"), "color": .string("#000000ff"), "value": .double(0)]))
        update(runtime, content: content(), progress: progress)
        let spinner = try XCTUnwrap(element("progressSpinner", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(spinner.kind, .spinner, legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(spinner), CGRect(x: 0, y: 0, width: 20, height: 20), legacyBehaviors[2])
        XCTAssertNil(element("progressRadial", in: runtime.root), legacyBehaviors[2])
        let control = try XCTUnwrap(element("progress", in: runtime.root), legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(control.style.onTap), on: control)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["chatAccessory.dismiss"], legacyBehaviors[2])
    }

    func testUploadingEditShowsTheImpossibleFetchingRing() throws {
        let runtime = try runtime(calls: { _, _ in })
        let progress: Value = .record(LoomRecord(["kind": .string("radial"), "color": .string("#3390ecff"), "value": .double(0.4)]))
        update(runtime, content: content(), progress: progress)
        let ring = try XCTUnwrap(element("progressRadial", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(ring.kind, .radialProgress, legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(ring), CGRect(x: 0, y: 0, width: 20, height: 20), legacyBehaviors[2])
        XCTAssertNil(element("progressSpinner", in: runtime.root), legacyBehaviors[2])
    }

    func testNoThumbnailOrProgressWithoutThem() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, content: content())
        XCTAssertNil(element("thumb", in: runtime.root), legacyBehaviors[3])
        XCTAssertNil(element("progress", in: runtime.root), legacyBehaviors[3])
        XCTAssertTrue(all(in: runtime.root) { $0.kind == .media }.isEmpty, legacyBehaviors[3])
    }
}
