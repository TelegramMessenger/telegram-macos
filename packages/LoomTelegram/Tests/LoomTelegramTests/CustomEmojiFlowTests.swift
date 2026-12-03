import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CustomEmojiFlowTests: XCTestCase {
    private final class Screen {
        let runtime: LoomRuntime
        var updatePacks: ((Value) -> Void)?
        var confirmRemoval: (() -> Void)?
        var dismiss: (() -> Void)?
        var calls: [[Value]] = []

        init(suggest: Bool) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let url = root.appendingPathComponent("StickerSettingsUI/Sources/StickerSettingsUI/Loom/stickers.customEmoji.loom")
            let libraries = LoomTelegramLibraries.registry()
            let source = try String(contentsOf: url, encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(document.meta["backKeyPassThrough"], .bool(true))
            XCTAssertEqual(document.meta["swipeBackUsesDistanceThreshold"], .bool(true))
            runtime = LoomRuntime(document: document, lazy: false, trust: .app)
            libraries.implementSource("customEmoji.packs") { [weak self] _, _, update in
                self?.updatePacks = update
                return {}
            }
            libraries.implementSource("customEmoji.suggestion") { _, _, update in
                update(.bool(suggest))
                return {}
            }
            for name in ["customEmoji.setSuggestion", "customEmoji.openPack", "customEmoji.removePack", "customEmoji.movePack", "stickerPreview.openBot"] {
                libraries.implementAction(name) { [weak self] args, _ in
                    self?.calls.append([.string(name)] + args)
                }
            }
            libraries.implementAction("ui.done") { [weak self] _, _ in
                self?.calls.append(["ui.done"])
                self?.dismiss?()
            }
            libraries.implementAction("ui.confirm") { [weak self] args, call in
                self?.calls.append(["ui.confirm"] + args)
                self?.confirmRemoval = { call.send(args[0].text, []) }
            }
            runtime.libraries = libraries
            runtime.activateSources()
            _ = runtime.flush()
        }

        func publish(_ ids: [String]) throws {
            let updatePacks = try XCTUnwrap(updatePacks)
            let items: [Value] = ids.map { id in
                .record(["id": .string(id), "title": .string("Pack \(id)"), "shortName": .string("pack_\(id)"), "count": .int(12), "thumbnail": .string("sticker:\(id)")])
            }
            updatePacks(.record(["ready": .bool(true), "items": .list(items)]))
            _ = runtime.flush()
        }

        var packIDs: [String]? {
            guard case let .record(packs)? = runtime.value(of: "packs") else { return nil }
            return packs["items"]?.asList?.compactMap { value in
                guard case let .record(item) = value else { return nil }
                return item["id"]?.asString
            }
        }

        func find(_ matches: (Element) -> Bool) -> Element? {
            func visit(_ element: Element) -> Element? {
                if matches(element) { return element }
                for child in element.children {
                    if let match = visit(child) { return match }
                }
                return nil
            }
            return visit(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(find { $0.style.id == id }, id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func acceptRemoval() throws {
            let confirm = try XCTUnwrap(confirmRemoval)
            confirmRemoval = nil
            confirm()
            let processed = XCTestExpectation(description: "Confirmation handled")
            DispatchQueue.main.async { processed.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [processed], timeout: 1), .completed)
        }
    }

    private func expectDismissal(_ screen: Screen) -> XCTestExpectation {
        let dismissed = expectation(description: "Custom Emoji dismisses")
        screen.dismiss = { [weak screen] in
            XCTAssertTrue(screen?.runtime.handle("willDisappear") == true)
            dismissed.fulfill()
        }
        return dismissed
    }

    func testSuggestionPackPreviewAndBotLink() throws {
        let screen = try Screen(suggest: true)
        XCTAssertNil(screen.find { $0.style.id == "suggest" })
        try screen.publish(["201", "202"])
        XCTAssertEqual(screen.runtime.value(of: "suggest"), .bool(true))
        try screen.tap("suggest")
        XCTAssertEqual(screen.runtime.value(of: "suggest"), .bool(false))
        try screen.tap("suggest")
        try screen.tap("pack-202")
        let footer = try XCTUnwrap(screen.find { $0.style.id == "pack-info" })
        screen.runtime.perform(action: try XCTUnwrap(footer.style.onLink), on: footer, arguments: [""])
        XCTAssertEqual(screen.calls, [["customEmoji.setSuggestion", .bool(false)], ["customEmoji.setSuggestion", .bool(true)], ["customEmoji.openPack", "pack_202"], ["stickerPreview.openBot"]])
        XCTAssertEqual(screen.runtime.value(of: "suggest"), .bool(true))
        XCTAssertEqual(screen.packIDs, ["201", "202"])
    }

    func testReorderingUsesPackIDsInBothDirections() throws {
        let screen = try Screen(suggest: false)
        try screen.publish(["201", "202", "203"])
        let loop = try XCTUnwrap(screen.find { $0.style.onMove != nil })
        screen.runtime.performMove(loop, from: 0, to: 0)
        screen.runtime.performMove(loop, from: 2, to: 3)
        screen.runtime.performMove(loop, from: 0, to: 2)
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.packIDs, ["202", "203", "201"])
        screen.runtime.performMove(loop, from: 2, to: 1)
        _ = screen.runtime.flush()
        XCTAssertEqual(screen.packIDs, ["202", "201", "203"])
        XCTAssertEqual(screen.calls, [["customEmoji.movePack", "201", "203", .bool(true)], ["customEmoji.movePack", "201", "203", .bool(false)]])
    }

    func testRemovalRequiresLegacyConfirmationAndClosesWhenLastPackDisappears() throws {
        let screen = try Screen(suggest: true)
        XCTAssertTrue(screen.runtime.handle("willAppear"))
        try screen.publish(["201", "202"])
        try screen.tap("remove-201")
        let confirmation: [Value] = ["ui.confirm", "removeConfirmed", .null, "InstalledStickers.Remove.Description", "InstalledStickers.Remove.Delete"]
        XCTAssertEqual(screen.calls, [confirmation])
        screen.confirmRemoval = nil
        XCTAssertEqual(screen.packIDs, ["201", "202"])

        let pack = try XCTUnwrap(screen.find { $0.style.id == "pack-202" })
        screen.runtime.perform(action: try XCTUnwrap(pack.style.onAccessibilityAction), on: pack, arguments: [.int(0)])
        try screen.acceptRemoval()
        try screen.publish(["201"])
        XCTAssertEqual(screen.calls, [confirmation, confirmation, ["customEmoji.removePack", "202"]])
        try screen.tap("remove-201")
        try screen.acceptRemoval()
        let dismissed = expectDismissal(screen)
        try screen.publish([])
        try screen.publish([])
        wait(for: [dismissed], timeout: 1)
        XCTAssertEqual(Array(screen.calls.suffix(3)), [confirmation, ["customEmoji.removePack", "201"], ["ui.done"]])
        XCTAssertEqual(screen.packIDs, [])
        XCTAssertEqual(screen.runtime.value(of: "removing"), .string(""))
    }

    func testInitiallyEmptyAttemptsDismissalOnce() throws {
        let screen = try Screen(suggest: false)
        try screen.publish([])
        XCTAssertEqual(screen.calls, [])

        let attempted = expectation(description: "Empty page attempts dismissal")
        let retried = expectation(description: "Empty page retries dismissal")
        retried.isInverted = true
        var attempts = 0
        screen.dismiss = {
            attempts += 1
            if attempts == 1 { attempted.fulfill() } else { retried.fulfill() }
        }
        XCTAssertTrue(screen.runtime.handle("willAppear"))
        wait(for: [attempted, retried], timeout: 0.5)
        XCTAssertEqual(screen.calls, [["ui.done"]])
    }
}
