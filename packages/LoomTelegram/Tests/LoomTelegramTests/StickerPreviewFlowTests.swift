import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class StickerPreviewFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "A key window and an initial media hit are required to open and track a press.",
        "Show the initial native preview at the supplied size, without taking focus.",
        "A drag with new media changes the preview. A drag with the same media or no hit keeps it.",
        "The native preview serves stickers, animated stickers, custom emoji, premium effects, GIFs, photos and videos.",
        "Release over a view requests the scale-to-target close. Release elsewhere requests the regular close.",
        "A release ends the preview once. Later drags and releases are ignored.",
    ]

    private final class Calls {
        var tracking: [[Value]] = []
        var results: [[Value]] = []
        var send: ((String, [Value]) -> Void)?
    }

    private func make(preview: Value, width: Int = 500, height: Int = 500) throws -> (LoomRuntime, Calls) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = try String(contentsOf: packages.appendingPathComponent(
            "TelegramMediaUtils/Sources/TelegramMediaUtils/Loom/media.stickerpreview.loom"
        ), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementAction("quickPreview.track") { args, call in
            calls.tracking.append(args)
            calls.send = call.send
        }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["acceptsFocus"], .bool(false), legacyBehaviors[1])
        XCTAssertEqual(document.meta["background"], .string("clear"), legacyBehaviors[1])
        let runtime = LoomRuntime(document: document, initialState: ["preview": preview, "width": .int(width), "height": .int(height)], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func media(_ runtime: LoomRuntime) -> Element? {
        var preview: Element?
        runtime.root.forEachDescendant { if $0.style.id == "preview" { preview = $0 } }
        return preview
    }

    private func reply(_ calls: Calls, eventAt index: Int, value: Value, runtime: LoomRuntime) throws {
        let tracking = try XCTUnwrap(calls.tracking.first)
        try XCTUnwrap(calls.send)(tracking[index].text, [value])
        let delivered = expectation(description: tracking[index].text)
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
        _ = runtime.flush()
    }

    func testMissingInitialTargetDoesNotTrackOrRender() throws {
        let (runtime, calls) = try make(preview: .null)
        XCTAssertNil(media(runtime), legacyBehaviors[0])
        XCTAssertTrue(calls.tracking.isEmpty, legacyBehaviors[0])
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testInitialPreviewAndDragUpdates() throws {
        let (runtime, calls) = try make(preview: .int(0), width: 300, height: 350)
        let initial = try XCTUnwrap(media(runtime))
        XCTAssertEqual(initial.kind, .media, legacyBehaviors[1])
        XCTAssertEqual(initial.style.image, "quickPreview:0", legacyBehaviors[1])
        XCTAssertEqual(initial.style.width, 300, legacyBehaviors[1])
        XCTAssertEqual(initial.style.height, 350, legacyBehaviors[1])
        XCTAssertEqual(calls.tracking, [[.string("previewDragged"), .string("previewReleased")]], legacyBehaviors[0])

        for revision in 1...7 {
            try reply(calls, eventAt: 0, value: .int(revision), runtime: runtime)
            XCTAssertEqual(runtime.value(of: "preview"), .int(revision), legacyBehaviors[2])
            XCTAssertTrue(media(runtime) === initial, legacyBehaviors[3])
            XCTAssertEqual(media(runtime)?.kind, .media, legacyBehaviors[3])
            XCTAssertEqual(media(runtime)?.style.image, "quickPreview:\(revision)", legacyBehaviors[3])
        }
        let current = media(runtime)
        try reply(calls, eventAt: 0, value: .int(7), runtime: runtime)
        XCTAssertTrue(media(runtime) === current, legacyBehaviors[2])
        try reply(calls, eventAt: 0, value: .null, runtime: runtime)
        XCTAssertTrue(media(runtime) === current, legacyBehaviors[2])
        XCTAssertEqual(runtime.value(of: "preview"), .int(7), legacyBehaviors[2])
        XCTAssertTrue(calls.results.isEmpty)
    }

    func testReleaseReturnsEachAnimationChoiceAndStopsUpdates() throws {
        for hasTarget in [true, false] {
            let (runtime, calls) = try make(preview: .int(0))
            try reply(calls, eventAt: 1, value: .bool(hasTarget), runtime: runtime)
            XCTAssertEqual(calls.results, [[.bool(hasTarget)]], legacyBehaviors[4])
            XCTAssertEqual(runtime.value(of: "released"), .bool(true), legacyBehaviors[5])
            try reply(calls, eventAt: 0, value: .int(1), runtime: runtime)
            try reply(calls, eventAt: 1, value: .bool(!hasTarget), runtime: runtime)
            XCTAssertEqual(calls.results, [[.bool(hasTarget)]], legacyBehaviors[5])
            XCTAssertEqual(media(runtime)?.style.image, "quickPreview:0", legacyBehaviors[5])
        }
    }
}
