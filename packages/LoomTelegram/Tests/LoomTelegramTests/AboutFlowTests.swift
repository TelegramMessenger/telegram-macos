import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class AboutFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the name (appName), the version (APP_VERSION_STRING) and About.Description, the copyright line with the current year",
        "a click on the name or the version (the copy link) copies APP_VERSION_STRING and shows Share.Link.Copied: about.copyVersion() + ui.toast",
        "a fixed 300 x 190 modal without a header bar, one at a time (opening it again replaces it)",
        "legacy's other link branch (AboutInAppLink -> executeInAppLink and close) is unreachable: the texts carry no in-app links",
        "legacy's Copy in the selectable description copies the version instead of the selection: Loom Text has no copy override (noted in notes/polish/S-242.md)",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.about.loom"), encoding: .utf8)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    func testInfoStateFillsTheTextsAndTheVersionLinkCopiesWithANotice() throws {
        let source = try source()
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("about.copyVersion") { args, _ in
            XCTAssertTrue(args.isEmpty)
            calls.append("copyVersion")
        }
        libraries.implementAction("ui.toast") { args, _ in calls.append("toast:" + args[0].text) }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "about needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"]?.asString, "modal")
        XCTAssertEqual(doc.meta["size"]?.asString, "fixed")
        XCTAssertEqual(doc.meta["width"]?.asInt, 300)
        XCTAssertEqual(doc.meta["height"]?.asInt, 190)
        XCTAssertEqual(doc.meta["border"]?.isTruthy, true)
        XCTAssertEqual(doc.meta["background"]?.asString, "clear")
        XCTAssertEqual(doc.meta["modalBackground"]?.asString, "card")
        XCTAssertEqual(doc.meta["single"]?.isTruthy, true)
        XCTAssertEqual(doc.meta["analytics"]?.asString, "app.about")
        XCTAssertNil(doc.meta["button"])
        XCTAssertNil(doc.meta["closeButton"])

        let info: Value = .record(["name": .string("Telegram"), "shortVersion": .string("12.3.1"),
                                  "buildNumber": .string("283598"), "channel": .string("Beta"), "year": .string("2026")])
        let runtime = LoomRuntime(document: doc, initialState: ["info": info], libraries: libraries, trust: .app)
        _ = runtime.flush()
        let copyright = try XCTUnwrap(element("copyright", in: runtime))
        XCTAssertEqual(copyright.style.text, "Copyright © 2016 - 2026 TELEGRAM MESSENGER")
        let description = try XCTUnwrap(element("description", in: runtime))
        guard case let .list(spans) = description.style.spans else { return XCTFail("no spans") }
        func field(_ key: String) -> [String] { spans.map { span in if case let .record(r) = span { return r[key]?.asString ?? "" }; return "" } }
        XCTAssertEqual(field("text"), ["Telegram", "\n12.3.1.283598 Beta", "\n\n", "About.Description"])
        XCTAssertEqual(field("link"), ["copy", "copy", "", ""])

        runtime.perform(action: try XCTUnwrap(description.style.onLink), on: description, arguments: [.string("copy")])
        XCTAssertEqual(calls, ["copyVersion", "toast:Share.Link.Copied"])
    }
}
