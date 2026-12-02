import AppKit
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram
@testable import LoomUI

final class WebAppEmojiStatusPermissionAccessibilityTests: XCTestCase {
    private func makeView() throws -> (LoomView, NSWindow) {
        let packages = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let url = packages.appendingPathComponent("WebAppUI/Sources/WebAppUI/Loom/webapp.emojistatus_permission.loom")
        let source = try String(contentsOf: url, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("webApp.emojiStatusPermission") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "bgColor": .string("background"),
                "infoColor": .string("#808080"),
                "secondColor": .string("#808080"),
                "bot": .string("Example Bot"),
                "name": .string("Alice Cooper"),
                "avatar": .string("account:avatar"),
                "emojis": .list([.string("emoji:1"), .string("emoji:2")]),
            ]))
            return {}
        }
        libraries.implementAction("ui.done") { _, _ in }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 480, height: 330), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        view.updateNow()
        return (view, window)
    }

    private func flatten(_ items: [Any]) -> [NSAccessibilityElement] {
        items.flatMap { item -> [NSAccessibilityElement] in
            guard let element = item as? NSAccessibilityElement else { return [] }
            return [element] + flatten(element.accessibilityChildren() ?? [])
        }
    }

    func testAccountHeaderIsOneStaticTextLabelledWithTheAccountName() throws {
        let (view, window) = try makeView()
        defer { withExtendedLifetime(window) {} }
        let header = try XCTUnwrap(view.elements { $0.style.id == "header" }.first)
        XCTAssertEqual(header.style.accessibilityLabel, "Alice Cooper")
        XCTAssertEqual(view.accessibilityRole(for: header), .staticText)
        XCTAssertEqual(header.frame.size, CGSize(width: 480, height: 50))
        XCTAssertEqual(try XCTUnwrap(view.elements { $0.style.id == "account" }.first).frame.height, 26)

        let exposed = flatten(view.accessibilityChildren() ?? [])
        let named = exposed.filter { $0.accessibilityLabel() == "Alice Cooper" }
        XCTAssertEqual(named.count, 1)
        XCTAssertEqual(named.first?.accessibilityRole(), .staticText)
    }
}
