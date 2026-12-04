import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class BusinessIntroFlowTests: XCTestCase {
    private final class Flow {
        let runtime: LoomRuntime
        var calls: [[Value]] { log.calls }
        private let log = CallLog()

        private final class CallLog {
            var calls: [[Value]] = []
            var updateData: ((Value) -> Void)?
        }

        init() throws {
            let libraries = LoomTelegramLibraries.registry()
            let log = self.log
            libraries.implementSource("businessIntro.state") { _, _, update in
                log.updateData = update
                return {}
            }
            libraries.implementSource("businessIntro.thumbnail") { args, _, update in
                let sticker = args[0].text
                update(sticker.isEmpty ? .null : .record([
                    "sticker": .string(sticker), "name": .string("thumbnail:" + sticker), "width": .int(25), "height": .int(25),
                ]))
                return {}
            }
            for name in ["businessIntro.openStickers", "businessIntro.save", "ui.shake", "ui.toast", "ui.done"] {
                libraries.implementAction(name) { args, _ in
                    log.calls.append([.string(name)] + args)
                }
            }

            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("BusinessUI/Sources/BusinessUI/Loom/business.intro.loom")
            let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func pushData(title: String? = nil, message: String? = nil, sticker: String? = nil, random: String? = nil) {
            let intro: Value = if title == nil && message == nil && sticker == nil {
                .null
            } else {
                .record(["title": .string(title ?? ""), "text": .string(message ?? ""), "sticker": sticker.map(Value.string) ?? .null])
            }
            log.updateData?(.record([
                "ready": .bool(true), "intro": intro,
                "random": random.map(Value.string) ?? .null, "titleLimit": .int(32), "messageLimit": .int(70),
            ]))
            _ = runtime.flush()
        }

        func edit(_ id: String, _ text: String) throws {
            let field = try XCTUnwrap(element(id))
            runtime.writeBinding(field, .string(text))
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            var result: Element?
            runtime.root.forEachDescendant { element in
                if element.style.id == id { result = element }
            }
            return result
        }

        func previewMedia() -> String? {
            var result: String?
            element("preview")?.forEachDescendant { element in
                if element.kind == .media { result = element.style.image }
            }
            return result
        }
    }

    func testLateGreetingKeepsDraftAndDoneSaves() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("preview"))
        XCTAssertTrue(flow.runtime.handle("done"))
        XCTAssertTrue(flow.calls.isEmpty)

        flow.pushData(title: "Hello", message: "Welcome")
        XCTAssertNil(flow.previewMedia())
        XCTAssertEqual(flow.runtime.value(of: "canSave"), .bool(false))
        try flow.edit("title", "")
        try flow.edit("message", "Updated message")

        flow.pushData(title: "Hello", message: "Welcome", random: "sticker:1")
        XCTAssertEqual(flow.runtime.value(of: "title"), .string(""))
        XCTAssertEqual(flow.runtime.value(of: "message"), .string("Updated message"))
        XCTAssertEqual(flow.previewMedia(), "sticker:1")
        XCTAssertEqual(flow.runtime.value(of: "canSave"), .bool(true))

        try flow.tap("message")
        XCTAssertTrue(flow.runtime.handle("done"))
        XCTAssertEqual(flow.calls, [
            ["businessIntro.save", "", "Updated message", ""],
            ["ui.toast", "Business.Updated"],
            ["ui.done"],
        ])
    }

    func testPickerUsesCustomStickerAndResetSavesWithoutClosing() throws {
        let flow = try Flow()
        flow.pushData(random: "sticker:1")
        XCTAssertNotNil(flow.element("stickerAnchor"))
        XCTAssertNil(flow.element("sticker_reset"))
        try flow.tap("sticker")
        XCTAssertEqual(flow.calls, [["businessIntro.openStickers", "stickerAnchor", "picked"]])

        XCTAssertTrue(flow.runtime.handle("picked", ["sticker:2"]))
        _ = flow.runtime.flush()
        XCTAssertEqual(flow.previewMedia(), "sticker:2")
        XCTAssertEqual(flow.runtime.value(of: "canSave"), .bool(true))
        try flow.edit("title", "Hi")
        try flow.edit("message", "Welcome")
        try flow.tap("sticker_reset")
        XCTAssertEqual(flow.calls, [
            ["businessIntro.openStickers", "stickerAnchor", "picked"],
            ["businessIntro.save", "", "", ""],
            ["ui.toast", "Business.Updated"],
        ])
        XCTAssertEqual(flow.runtime.value(of: "title"), .string(""))
        XCTAssertEqual(flow.runtime.value(of: "message"), .string(""))
        XCTAssertEqual(flow.runtime.value(of: "sticker"), .string(""))
        XCTAssertEqual(flow.runtime.value(of: "canSave"), .bool(false))
        XCTAssertEqual(flow.previewMedia(), "sticker:1")
        XCTAssertNil(flow.element("sticker_reset"))
        XCTAssertTrue(flow.runtime.handle("done"))
        XCTAssertEqual(flow.calls.count, 3)
    }

    func testSavedStickerAndRevertedEditsKeepDoneDisabled() throws {
        let flow = try Flow()
        flow.pushData(title: "Hello", sticker: "sticker:1", random: "sticker:1")
        XCTAssertEqual(flow.previewMedia(), "sticker:1")
        XCTAssertNotNil(flow.element("sticker_reset"))
        XCTAssertEqual(flow.runtime.value(of: "thumbnail"), .record([
            "sticker": "sticker:1", "name": "thumbnail:sticker:1", "width": .int(25), "height": .int(25),
        ]))
        try flow.edit("title", "Welcome")
        XCTAssertEqual(flow.runtime.value(of: "canSave"), .bool(true))
        try flow.edit("title", "Hello")
        XCTAssertEqual(flow.runtime.value(of: "canSave"), .bool(false))
        XCTAssertTrue(flow.runtime.handle("done"))
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testDoneRejectsOverLimitText() throws {
        let flow = try Flow()
        flow.pushData()
        try flow.edit("title", String(repeating: "🚀", count: 17))
        try flow.edit("message", String(repeating: "x", count: 71))
        XCTAssertTrue(flow.runtime.handle("done"))
        XCTAssertEqual(flow.calls, [["ui.shake", "title"]])
        try flow.edit("title", "Hello")
        XCTAssertTrue(flow.runtime.handle("done"))
        XCTAssertEqual(flow.calls, [["ui.shake", "title"], ["ui.shake", "message"]])
    }
}
