import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatNavigateFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The icon is centred in the 64 pt button and swaps to its active image while the button is pressed",
        "A count badge (bold 11 on the accent capsule, BadgeNode) sits centred at the top of the button; no badge without a count",
        "The Loom content draws only: clicks, long press (clear mentions / reactions), the scroll wheel and VoiceOver stay on the legacy button",
    ]

    private func record(pressed: Bool, count: Int) -> Value {
        let badge: Value = count > 0 ? .record(["text": .string(String(count)), "textW": .double(7), "textH": .double(13)]) : .null
        return .record(["icon": .string("icon"), "active": .string("active"), "pressed": .bool(pressed), "w": .double(24), "h": .double(24),
                 "count": .int(count), "badge": badge, "scale": .double(2)])
    }

    func testIconBadgeAndPress() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.navigate.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), initialState: [
            "panel": record(pressed: false, count: 0),
        ], libraries: libraries, trust: .app)
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.layout(runtime.root, in: CGSize(width: 64, height: 64))
        var images: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .image { images.append($0) } }
        let icon = try XCTUnwrap(images.first)
        XCTAssertEqual(icon.style.image, "icon", legacyBehaviors[0])
        XCTAssertEqual(icon.frame.minX, 20, legacyBehaviors[0])
        var texts: [Element] = []
        runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0) } }
        XCTAssertTrue(texts.isEmpty, legacyBehaviors[1])
        var taps = 0
        runtime.root.forEachDescendant { if $0.style.onTap != nil { taps += 1 } }
        XCTAssertEqual(taps, 0, legacyBehaviors[2])

        runtime.set("panel", record(pressed: true, count: 7))
        _ = runtime.flush()
        engine.layout(runtime.root, in: CGSize(width: 64, height: 64))
        images = []
        runtime.root.forEachDescendant { if $0.kind == .image { images.append($0) } }
        XCTAssertEqual(images.first?.style.image, "active", legacyBehaviors[0])
        texts = []
        runtime.root.forEachDescendant { if $0.kind == .text { texts.append($0) } }
        XCTAssertEqual(texts.first?.style.text, "7", legacyBehaviors[1])
    }
}
