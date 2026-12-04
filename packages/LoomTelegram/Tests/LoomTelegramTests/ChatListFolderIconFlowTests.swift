import CoreGraphics
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class ChatListFolderIconFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the folder icons in a 5-column grid of 40x40 buttons inside a 10 pt inset",
        "each icon's VoiceOver label is its emoji",
        "clicking an icon sets it as the folder's icon and closes the popover",
    ]

    func testGridAndSelection() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("SidebarUI/Sources/SidebarUI/Loom/settings.folders.icon.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["size"], .string("fixed"))
        let icons: [Value] = (0..<12).map { index in
            let emoji: Value = index == 0 ? .null : .string(index == 1 ? "" : "emoji \(index)")
            return .record(["id": .int(index), "image": .string("folderEditor:icon:0:\(index)"), "emoji": emoji])
        }
        var selected: [Value] = []
        libraries.implementSource("folderIcon.icons") { _, _, update in
            update(.list(icons))
            return {}
        }
        libraries.implementAction("folderIcon.select") { args, _ in selected.append(contentsOf: args) }
        let environment = DefaultEnvironment(strings: ["VoiceOver.Common.Emoji": "Emoji"])
        let runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        let rootElement = try XCTUnwrap(runtime.root)
        let layout = LayoutEngine(measurer: FixedMeasurer())
        layout.layout(rootElement, in: CGSize(width: 220, height: 140))
        XCTAssertNotNil(find("row:2", in: rootElement))
        XCTAssertNil(find("row:3", in: rootElement))
        XCTAssertEqual(find("row:0", in: rootElement)?.frame.origin, CGPoint(x: 10, y: 10))
        XCTAssertEqual(find("row:1", in: rootElement)?.frame.minY, 50)
        XCTAssertEqual(find("icon:0", in: rootElement)?.frame.size, CGSize(width: 40, height: 40))
        XCTAssertEqual(find("icon:4", in: rootElement)?.frame.minX, 160)
        XCTAssertEqual(find("icon:0", in: rootElement)?.style.accessibilityLabel, "Emoji")
        XCTAssertEqual(find("icon:1", in: rootElement)?.style.accessibilityLabel, "")
        XCTAssertEqual(find("icon:7", in: rootElement)?.style.accessibilityLabel, "emoji 7")

        let icon = try XCTUnwrap(find("icon:7", in: rootElement))
        runtime.perform(action: try XCTUnwrap(icon.style.onTap), on: icon)
        XCTAssertEqual(selected, [.int(7)])
    }

    private func find(_ id: String, in element: Element) -> Element? {
        if element.style.id == id { return element }
        return element.children.lazy.compactMap { self.find(id, in: $0) }.first
    }
}
