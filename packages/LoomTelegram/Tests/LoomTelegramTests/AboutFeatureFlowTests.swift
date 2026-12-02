import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AboutFeatureFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header: a sticker (100 pt) or an icon, the title and the description with links; the feature rows (icon, title, description) whose links go to their callbacks",
        "the optional toggle row",
        "the primary button closes, then calls confirmCallback with the toggle's state",
        "the optional cancel button closes without confirming; Return confirms",
        "links in the description and the footer run their link callbacks (closing when the callback asks)",
    ]

    private func document(_ libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = "AboutFeatureUI/Sources/AboutFeatureUI/Loom/about.feature.loom"
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        return try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func image(_ name: String) -> Value {
        .record(["name": .string(name), "width": .int(24), "height": .int(24)])
    }

    private func about(sticker: String = "", headerColor: String = "", footer: String = "", toggle: Value = .null) -> Value {
        .record([
            "header": sticker.isEmpty ? .record(["name": .string("about:header"), "width": .int(120), "height": .int(120)]) : image(""),
            "sticker": .string(sticker),
            "headerColor": .string(headerColor),
            "headerLight": .bool(headerColor == "#ffffffff"),
            "title": .string("Cocoon"),
            "description": .string("Decentralized [network](https://cocoon.org)"),
            "footer": .string(footer),
            "features": .list((0..<3).map { i in
                .record(["index": .int(i), "icon": image("about:feature:\(i)"), "title": .string("Title \(i)"), "text": .string("Text \(i)")])
            }),
            "toggle": toggle,
        ])
    }

    private func run(_ about: Value, toggleOn: Bool = false, calls: inout [String]) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let log = Log()
        libraries.implementAction("aboutFeature.link") { args, call in
            log.calls.append("link:\(args.map { $0.text }.joined(separator: ","))")
            call.send("linked", [.bool(args[0].asString == "feature")])
        }
        libraries.implementAction("aboutFeature.accept") { _, _ in log.calls.append("accept") }
        libraries.implementAction("aboutFeature.confirm") { args, _ in log.calls.append("confirm:\(args.first?.isTruthy == true)") }
        libraries.implementAction("ui.done") { _, _ in log.calls.append("done") }
        libraries.implementAction("ui.pass") { _, _ in log.calls.append("pass") }
        let doc = try document(libraries)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.set("about", about)
        runtime.set("toggleOn", .bool(toggleOn))
        _ = runtime.flush()
        logs.append(log)
        calls = log.calls
        return runtime
    }

    private final class Log { var calls: [String] = [] }
    private var logs: [Log] = []

    func testMetaAndHeaderVariants() throws {
        var calls: [String] = []
        let libraries = LoomTelegramLibraries.registry()
        let doc = try document(libraries)
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        XCTAssertEqual(doc.meta["analytics"], .string("app.feature_info"))
        XCTAssertNil(doc.meta["closeButton"])
        XCTAssertNil(doc.meta["button"])

        let image = try run(about(), calls: &calls)
        XCTAssertEqual(element("header", in: image)?.style.image, "about:header")
        XCTAssertNil(element("sticker", in: image))
        XCTAssertNil(element("footer", in: image))
        XCTAssertNil(element("toggle", in: image))
        XCTAssertNotNil(element("feature-2", in: image))

        XCTAssertEqual(element("dismiss", in: image)?.descendantImage, "icon.glassClose")
        let tinted = try run(about(headerColor: "#2481ccff"), calls: &calls)
        XCTAssertEqual(element("dismiss", in: tinted)?.descendantImage, "icon.pipCloseWhite")
        let light = try run(about(headerColor: "#ffffffff"), calls: &calls)
        XCTAssertEqual(element("dismiss", in: light)?.descendantImage, "icon.pipCloseBlack")

        let sticker = try run(about(sticker: "lottie:diamond", footer: "Footer [link](x)"), calls: &calls)
        XCTAssertEqual(element("sticker", in: sticker)?.style.image, "lottie:diamond")
        XCTAssertNil(element("header", in: sticker))
        XCTAssertEqual(element("footer", in: sticker)?.style.text, "Footer [link](x)")
    }

    func testPrimaryAcceptsClosesThenConfirmsWithTheToggle() throws {
        var calls: [String] = []
        let toggle: Value = .record(["icon": image("about:toggle"), "title": .string("Toggle"), "text": .string("")])
        let runtime = try run(about(toggle: toggle), toggleOn: true, calls: &calls)
        let row = try XCTUnwrap(element("toggle", in: runtime))
        let log = logs.last!
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "toggleOn"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(log.calls, ["accept", "done", "confirm:false"])

        let plain = try run(about(), toggleOn: true, calls: &calls)
        let plainLog = logs.last!
        XCTAssertTrue(plain.handle("primary"))
        XCTAssertEqual(plainLog.calls, ["accept", "done", "confirm:false"])
    }

    func testCancelReturnAndLinks() throws {
        var calls: [String] = []
        let runtime = try run(about(footer: "f"), calls: &calls)
        let log = logs.last!
        XCTAssertTrue(runtime.handle("cancel"))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertEqual(log.calls, ["done", "done", "pass"])
        log.calls = []
        XCTAssertTrue(runtime.handle("linked", [.bool(false)]))
        XCTAssertEqual(log.calls, [])
        XCTAssertTrue(runtime.handle("linked", [.bool(true)]))
        XCTAssertEqual(log.calls, ["done"])
    }
}

private extension Element {
    var descendantImage: String? {
        var result: String?
        forEachDescendant { if result == nil, $0.kind == .image { result = $0.style.image } }
        return result
    }
}
