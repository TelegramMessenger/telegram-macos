import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class AboutFeatureFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the header: a sticker (100 pt) or an icon, the title and the description with links; the feature rows (icon, title, description) whose links go to their callbacks",
        "the optional toggle row",
        "the primary button closes, then calls confirmCallback with the toggle's state",
        "the optional cancel button and Return close without confirming",
        "links in the description and the footer run their link callbacks (closing when the callback asks)",
        "the primary button's image and inset come from the document when it appears",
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

    private func about(sticker: Value = .null, tint: Value = .null, footer: Value = .null,
                       toggle: Value = .null, buttonImage: Value = .null) -> Value {
        .record([
            "header": ["name": "about:header", "width": 120, "height": 120],
            "sticker": sticker,
            "headerTint": tint,
            "title": .string("Cocoon"),
            "description": .string("Decentralized [network](https://cocoon.org)"),
            "footer": footer,
            "features": .list((0..<3).map { i in
                .record(["icon": image("about:feature:\(i)"), "title": .string("Title \(i)"), "text": .string("[Link \(i)](https://example.com/\(i))")])
            }),
            "toggle": toggle,
            "buttonImage": buttonImage,
        ])
    }

    private func run(_ about: Value) throws -> (LoomRuntime, Log) {
        let libraries = LoomTelegramLibraries.registry()
        let log = Log()
        libraries.implementAction("aboutFeature.link") { args, _ in
            log.calls.append("link:\(args.map { $0.text }.joined(separator: ","))")
        }
        libraries.implementAction("aboutFeature.accept") { _, _ in log.calls.append("accept") }
        libraries.implementAction("aboutFeature.confirm") { args, _ in log.calls.append("confirm:\(args.first?.isTruthy == true)") }
        libraries.implementAction("ui.done") { _, _ in log.calls.append("done") }
        libraries.implementAction("ui.pass") { _, _ in log.calls.append("pass") }
        let doc = try document(libraries)
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.set("about", about)
        _ = runtime.flush()
        return (runtime, log)
    }

    private final class Log { var calls: [String] = [] }

    func testMetaAndHeaderVariants() throws {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try document(libraries)
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        XCTAssertEqual(doc.meta["analytics"], .string("app.feature_info"))
        XCTAssertNil(doc.meta["closeButton"])
        XCTAssertNil(doc.meta["button"])

        let (image, _) = try run(about())
        XCTAssertEqual(element("header", in: image)?.style.image, "about:header")
        XCTAssertNil(element("sticker", in: image))
        XCTAssertNil(element("footer", in: image))
        XCTAssertNil(element("toggle", in: image))
        XCTAssertNotNil(element("feature-2", in: image))

        XCTAssertEqual(element("dismiss", in: image)?.descendantImage, "icon.glassClose")
        let (tinted, _) = try run(about(tint: [0.8, 0.8, 0.8, 1]))
        XCTAssertEqual(element("dismiss", in: tinted)?.descendantImage, "icon.pipCloseWhite")
        let (light, _) = try run(about(tint: [0.8001, 0.8001, 0.8001, 0.5]))
        XCTAssertEqual(element("dismiss", in: light)?.descendantImage, "icon.pipCloseBlack")

        let (sticker, _) = try run(about(sticker: "diamond", footer: "Footer [link](x)"))
        XCTAssertEqual(element("sticker", in: sticker)?.style.image, "lottie:diamond")
        XCTAssertNil(element("header", in: sticker))
        XCTAssertEqual(element("footer", in: sticker)?.style.text, "Footer [link](x)")
    }

    func testButtonChromeUsesTheOptionalImageOnAppear() throws {
        for (image, expected): (Value, Value) in [
            (.null, ["image": "", "imageInset": 0]),
            ("", ["image": "", "imageInset": -5]),
            ("icon.premiumLock", ["image": "icon.premiumLock", "imageInset": -5]),
            ("icon.unknownAboutFeature", ["image": "icon.unknownAboutFeature", "imageInset": -5]),
        ] {
            let (runtime, _) = try run(about(buttonImage: image))
            XCTAssertTrue(runtime.handle("appear"))
            _ = runtime.flush()
            XCTAssertEqual(runtime.value(of: "button"), expected)
        }
    }

    func testPrimaryAcceptsClosesThenConfirmsWithTheToggle() throws {
        let toggle: Value = .record(["icon": image("about:toggle"), "title": .string("Toggle"), "text": .null, "isOn": .bool(true)])
        let (initial, initialLog) = try run(about(toggle: toggle))
        XCTAssertTrue(initial.handle("primary"))
        XCTAssertEqual(initialLog.calls, ["accept", "done", "confirm:true"])

        let (runtime, log) = try run(about(toggle: toggle))
        let row = try XCTUnwrap(element("toggle", in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "toggleOn"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(log.calls, ["accept", "done", "confirm:false"])

        let (plain, plainLog) = try run(about())
        XCTAssertTrue(plain.handle("primary"))
        XCTAssertEqual(plainLog.calls, ["accept", "done", "confirm:false"])
    }

    func testCancelReturnAndLinkReplies() throws {
        let (runtime, log) = try run(about())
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

    func testLinksPreserveTheOriginalFeaturePositions() throws {
        let (runtime, log) = try run(about(footer: "[Footer](https://example.com/footer)"))
        let description = try XCTUnwrap(element("description", in: runtime))
        runtime.perform(action: try XCTUnwrap(description.style.onLink), on: description, arguments: ["https://cocoon.org"])
        let footer = try XCTUnwrap(element("footer", in: runtime))
        runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: ["https://example.com/footer"])
        _ = runtime.flush()
        XCTAssertEqual(log.calls, ["link:description,0,https://cocoon.org", "link:footer,0,https://example.com/footer"])

        for index in 0..<3 {
            log.calls = []
            let row = try XCTUnwrap(element("feature-\(index)", in: runtime))
            var link: Element?
            row.forEachDescendant { if $0.style.onLink != nil { link = $0 } }
            let text = try XCTUnwrap(link)
            let url = "https://example.com/\(index)"
            XCTAssertEqual(text.style.text, "[Link \(index)](\(url))")
            runtime.perform(action: try XCTUnwrap(text.style.onLink), on: text, arguments: [.string(url)])
            _ = runtime.flush()
            XCTAssertEqual(log.calls, ["link:feature,\(index),\(url)"])
        }
    }
}

private extension Element {
    var descendantImage: String? {
        var result: String?
        forEachDescendant { if result == nil, $0.kind == .image { result = $0.style.image } }
        return result
    }
}
