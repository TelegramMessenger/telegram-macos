import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ShortcutsFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/settings.shortcuts.loom"), encoding: .utf8)
    }

    private func elements(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) { if match(e) { out.append(e) }; e.children.forEach(visit) }
        visit(root)
        return out
    }

    private func texts(_ element: Element) -> [String] {
        elements(element) { $0.kind == .text }.map(\.style.text)
    }

    func testAllShortcutSectionsRowsAndValuesRender() throws {
        let libraries = LoomTelegramLibraries.registry()
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertEqual(doc.meta["removeAfterDisappear"], .bool(true))
        XCTAssertEqual(doc.meta["abolishWhenNavigationSame"], .bool(true))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        _ = runtime.flush()

        let allTexts = texts(runtime.root)
        for header in [
            "ShortcutsController.Chat",
            "ShortcutsController.VideoChat",
            "ShortcutsController.Search",
            "ShortcutsController.Markdown",
            "ShortcutsController.Others",
            "ShortcutsController.Mouse",
            "ShortcutsController.Gestures",
        ] {
            XCTAssertTrue(allTexts.contains(header), header)
        }

        let rows = elements(runtime.root) { !$0.style.id.isEmpty }
        XCTAssertEqual(rows.map(\.style.id), [
            "chat_open_info", "reply_to_message", "edit_message", "edit_media", "search_in_chat",
            "toggle_camera", "toggle_screen",
            "quick_search", "global_search", "switch_account",
            "markdown_bold", "markdown_italic", "markdown_monospace", "markdown_url", "markdown_strikethrough",
            "markdown_underline", "markdown_spoiler", "markdown_quote", "markdown_remove_formatting",
            "lock_passcode",
            "fast_reply", "schedule",
            "swipe_reply", "swipe_actions", "swipe_navigation", "swipe_stickers",
        ])

        let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.style.id, $0) })
        XCTAssertEqual(texts(try XCTUnwrap(byId["chat_open_info"])), ["ShortcutsController.Chat.OpenInfo", "→"])
        XCTAssertEqual(texts(try XCTUnwrap(byId["markdown_remove_formatting"])), ["TextView.Transform.RemoveAll", "⌘\\"])
        XCTAssertEqual(texts(try XCTUnwrap(byId["lock_passcode"])), ["ShortcutsController.Others.LockByPasscode", "⌘L"])
        XCTAssertEqual(texts(try XCTUnwrap(byId["fast_reply"])), ["ShortcutsController.Mouse.FastReply", "ShortcutsController.Mouse.FastReply.Value"])
        XCTAssertEqual(texts(try XCTUnwrap(byId["swipe_navigation"])), ["ShortcutsController.Gestures.Navigation", "ShortcutsController.Gestures.Navigations.Value"])
    }
}
