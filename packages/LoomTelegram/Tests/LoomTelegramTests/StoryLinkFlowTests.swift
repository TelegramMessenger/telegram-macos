import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StoryLinkFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a 340 x 240 modal titled StoriesHooksInstall.StoryLink with a close button and a Done button: the address field (limit 4096) and the optional label field (limit 80), filled from the link being edited",
        "Done is enabled only while the address is a valid link (EditImageCanvasLink(address:)); Done or Return with a valid address hands the link with its label and preview options back and closes: storyLink.done + ui.done",
        "Done or Return with an invalid address shakes the address field: ui.shake(address)",
        "a new valid address shows Loading webpage preview… until the preview arrives; an address without a preview shows nothing below the fields: storyLink.preview(url)",
        "a loaded preview shows the Show Webpage Preview switch; while it is on, the rendered preview card above it and the Preview Below Link switch, plus Large Thumbnail when the preview has an image",
        "the switches start from the preview's own options (an edited link keeps its saved options) and survive the thumbnail update of the same preview; a changed address drops them",
        "the preview card is rendered by Swift for the address, label and options: storyLink.image",
        "the preview lookup (0.45 s debounce, 8 s limit, thumbnail decode) and the link validation stay in StoryLinkLoomLibrary",
    ]

    private final class Calls {
        var pushPreview: [String: (Value) -> Void] = [:]
        var previewURLs: [String] = []
        var images: [[Value]] = []
        var done: [[Value]] = []
        var shakes: [String] = []
        var closed = 0
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ImageCanvasUI/Sources/ImageCanvasUI/Loom/media.story_link.loom"), encoding: .utf8)
    }

    private static func normalize(_ address: String) -> String {
        let value = address.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty, !value.contains(" "), value.contains(".") else { return "" }
        return value.contains("://") ? value : "https://" + value
    }

    private func preview(_ url: String, found: Bool = true, hasImage: Bool = false, visible: Bool = true, below: Bool = false, large: Bool = true, revision: Int = 1) -> Value {
        let page: Value = found ? .record([
            "hasImage": .bool(hasImage),
            "visible": .bool(visible),
            "below": .bool(below),
            "large": .bool(large),
        ]) : .null
        return .record(["url": .string(url), "page": page, "revision": .int(revision)])
    }

    private func make(_ calls: Calls, state: [String: Value] = [:]) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("storyLink.url") { args in .string(Self.normalize(args.first?.text ?? "")) }
        libraries.implementSource("storyLink.preview") { args, _, update in
            let url = args.first?.text ?? ""
            calls.previewURLs.append(url)
            if url.isEmpty { update(.null) } else { calls.pushPreview[url] = update }
            return {}
        }
        libraries.implement("storyLink.image") { args in
            calls.images.append(args)
            return .record([
                "name": .string("storylink:\(calls.images.count)"),
                "pixelWidth": .int(568),
                "pixelHeight": .int(240),
                "site": .string("Telegram"),
                "headline": .string("Blog"),
                "summary": .string("News"),
            ])
        }
        libraries.implementAction("storyLink.done") { args, _ in calls.done.append(args) }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.closed += 1 }

        let src = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user))
        let doc = try Document(data: LoomCompiler.compile(src, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("Modal.Done"))
        XCTAssertEqual(doc.meta["buttonEnabled"], .string("valid"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["width"], .int(340))
        XCTAssertEqual(doc.meta["height"], .int(240))

        let runtime = LoomRuntime(document: doc, environment: DefaultEnvironment(strings: [:]), initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        runtime.handle("appear")
        _ = runtime.flush()
        return runtime
    }

    private func element(_ root: Element, id: String) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element($0, id: id) }.first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let target = try XCTUnwrap(element(runtime.root, id: id), id)
        runtime.perform(action: try XCTUnwrap(target.style.onTap, id), on: target)
        _ = runtime.flush()
    }

    private func type(_ runtime: LoomRuntime, _ id: String, _ text: String) {
        runtime.set(id == "address" ? "address" : "label", .string(text))
        XCTAssertTrue(runtime.handle("input", [.string(id), .string(text)]))
        _ = runtime.flush()
    }

    func testEmptyFormValidatesAndShakes() throws {
        let calls = Calls()
        let runtime = try make(calls)
        XCTAssertNotNil(element(runtime.root, id: "address"))
        XCTAssertNotNil(element(runtime.root, id: "label"))
        XCTAssertNil(element(runtime.root, id: "loading"))
        XCTAssertEqual(runtime.value(of: "valid"), .bool(false))

        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.shakes, ["address"])
        XCTAssertTrue(calls.done.isEmpty)
        XCTAssertEqual(calls.closed, 0)

        type(runtime, "address", "not a link")
        XCTAssertEqual(runtime.value(of: "valid"), .bool(false))
        XCTAssertNil(element(runtime.root, id: "loading"))
    }

    func testNewAddressLoadsPreviewAndToggles() throws {
        let calls = Calls()
        let runtime = try make(calls)
        type(runtime, "address", "telegram.org")
        XCTAssertEqual(runtime.value(of: "valid"), .bool(true))
        XCTAssertEqual(calls.previewURLs.last, "https://telegram.org")
        XCTAssertNotNil(element(runtime.root, id: "loading"))
        XCTAssertNil(element(runtime.root, id: "visibility"))

        try XCTUnwrap(calls.pushPreview["https://telegram.org"])(preview("https://telegram.org"))
        _ = runtime.flush()
        XCTAssertNil(element(runtime.root, id: "loading"))
        XCTAssertNotNil(element(runtime.root, id: "preview"))
        XCTAssertNotNil(element(runtime.root, id: "visibility"))
        XCTAssertNotNil(element(runtime.root, id: "position"))
        XCTAssertNil(element(runtime.root, id: "media"))
        XCTAssertEqual(calls.images.last?.map { $0.text }, ["telegram.org", "", "true", "false", "true", "1"])

        try tap(runtime, "position")
        XCTAssertEqual(runtime.value(of: "below"), .bool(true))
        try XCTUnwrap(calls.pushPreview["https://telegram.org"])(preview("https://telegram.org", hasImage: true, revision: 2))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "below"), .bool(true))
        XCTAssertNotNil(element(runtime.root, id: "media"))
        try tap(runtime, "media")
        XCTAssertEqual(runtime.value(of: "large"), .bool(false))

        try tap(runtime, "visibility")
        XCTAssertEqual(runtime.value(of: "visible"), .bool(false))
        XCTAssertNil(element(runtime.root, id: "preview"))
        XCTAssertNil(element(runtime.root, id: "position"))
        XCTAssertNotNil(element(runtime.root, id: "visibility"))

        type(runtime, "label", "Blog")
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.done.last?.map { $0.text }, ["telegram.org", "Blog", "false", "true", "false"])
        XCTAssertEqual(calls.closed, 1)
    }

    func testChangedAddressDropsPreviewAndOptions() throws {
        let calls = Calls()
        let runtime = try make(calls)
        type(runtime, "address", "a.org")
        try XCTUnwrap(calls.pushPreview["https://a.org"])(preview("https://a.org"))
        _ = runtime.flush()
        try tap(runtime, "position")
        XCTAssertEqual(runtime.value(of: "below"), .bool(true))

        type(runtime, "address", "b.org")
        XCTAssertNotNil(element(runtime.root, id: "loading"))
        XCTAssertNil(element(runtime.root, id: "visibility"))
        try XCTUnwrap(calls.pushPreview["https://b.org"])(preview("https://b.org", found: false))
        _ = runtime.flush()
        XCTAssertNil(element(runtime.root, id: "loading"))
        XCTAssertNil(element(runtime.root, id: "visibility"))

        type(runtime, "address", "a.org")
        try XCTUnwrap(calls.pushPreview["https://a.org"])(preview("https://a.org"))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "below"), .bool(false))
    }

    func testEditingExistingLinkKeepsSavedOptions() throws {
        let calls = Calls()
        let runtime = try make(calls, state: ["address": .string("https://telegram.org/blog"), "label": .string("Blog")])
        XCTAssertEqual(runtime.value(of: "valid"), .bool(true))
        try XCTUnwrap(calls.pushPreview["https://telegram.org/blog"])(preview("https://telegram.org/blog", hasImage: true, visible: false, below: true, large: false))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "visible"), .bool(false))
        XCTAssertEqual(runtime.value(of: "below"), .bool(true))
        XCTAssertEqual(runtime.value(of: "large"), .bool(false))
        XCTAssertNil(element(runtime.root, id: "preview"))
        XCTAssertNil(element(runtime.root, id: "media"))
        try tap(runtime, "visibility")
        XCTAssertNotNil(element(runtime.root, id: "preview"))
        XCTAssertNotNil(element(runtime.root, id: "media"))
        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls.done.last?.map { $0.text }, ["https://telegram.org/blog", "Blog", "true", "true", "false"])
    }
}
