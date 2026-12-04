import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputStagedFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputStagedFilesView: tiles 64 pt tall, 10 pt from the leading edge and 10 pt from the top of the 80 pt strip, 8 pt apart; images 64 pt wide, other files 200 pt",
        "TileView: the remove button is 20 x 20, 4 pt from the top and trailing edges, on black at 0.55 with 10 pt corners",
        "Click on an image tile opens the editor; click on a file tile does nothing; the remove button removes the file",
        "Right click and long press show the tile's menu (edit for images, show in Finder for local files, remove)",
        "A picked menu item runs its ContextMenuItem handler",
        "Added tiles scale in from 0.5 with a spring and fade in, removed tiles scale out and fade (performSubviewRemoval scale: true), kept tiles move to their new x",
        "VoiceOver: a tile reads as a button with the file name, the remove button as Remove",
        "Hovering a tile shows the system help tag with the full file name (TileView.toolTip)",
    ]

    private func runtime(calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.staged.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["chatStaged.edit", "chatStaged.remove", "chatStaged.pick", "ui.menu"] {
            libraries.implementAction(name) { args, _ in calls(name, args) }
        }
        libraries.implement("chatStaged.menu") { args in .list([.record(LoomRecord(["title": .string("menu \(args.first?.asInt ?? -1)"), "id": .int(0)]))]) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func file(_ id: Int, image: Bool) -> Value {
        .record(LoomRecord([
            "id": .int(id), "image": .bool(image), "w": .double(image ? 64 : 200), "thumb": .string("chatStaged:thumb:\(id):1"), "name": .string("file \(id)"),
            "info": .string("PDF · 2 KB"), "infoColor": .string("#8e8e93ff"), "nameY": .double(15), "infoY": .double(33),
        ]))
    }

    private func update(_ runtime: LoomRuntime, files: [Value]) {
        let value: Value = .record(LoomRecord(["files": .list(files), "bg": .string("#8e8e931f"), "remove": .string("chatStaged:remove"), "removeW": .double(8), "removeH": .double(8), "removeLabel": .string("Remove"), "reveal": .string("")]))
        XCTAssertTrue(runtime.handle("update", [value]))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: 560, height: 80))
    }

    func testGeometry() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, files: [file(1, image: true), file(2, image: false)])
        let first = frameInRoot(try XCTUnwrap(element("tile.1", in: runtime.root)))
        let second = frameInRoot(try XCTUnwrap(element("tile.2", in: runtime.root)))
        XCTAssertEqual(first, CGRect(x: 10, y: 10, width: 64, height: 64), legacyBehaviors[0])
        XCTAssertEqual(second, CGRect(x: 82, y: 10, width: 200, height: 64), legacyBehaviors[0])
        let remove = frameInRoot(try XCTUnwrap(element("remove.2", in: runtime.root)))
        XCTAssertEqual(remove, CGRect(x: 82 + 200 - 24, y: 14, width: 20, height: 20), legacyBehaviors[1])
        let tile = try XCTUnwrap(element("tile.1", in: runtime.root))
        XCTAssertEqual(tile.style.accessibilityLabel, "file 1", legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(element("remove.1", in: runtime.root)).style.accessibilityLabel, "Remove", legacyBehaviors[6])
        XCTAssertEqual(tile.style.tooltip, "file 1", legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(element("tile.2", in: runtime.root)).style.tooltip, "file 2", legacyBehaviors[7])
    }

    func testClicksAndMenus() throws {
        var calls: [(String, [Value])] = []
        let runtime = try runtime(calls: { calls.append(($0, $1)) })
        update(runtime, files: [file(1, image: true), file(2, image: false)])
        let image = try XCTUnwrap(element("tile.1", in: runtime.root))
        let other = try XCTUnwrap(element("tile.2", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(image.style.onTap), on: image)
        XCTAssertEqual(calls.last?.0, "chatStaged.edit", legacyBehaviors[2])
        XCTAssertEqual(calls.last?.1, [.int(1)], legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(other.style.onTap), on: other)
        XCTAssertEqual(calls.count, 1, legacyBehaviors[2])
        let remove = try XCTUnwrap(element("remove.2", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(remove.style.onTap), on: remove)
        XCTAssertEqual(calls.last?.0, "chatStaged.remove", legacyBehaviors[2])
        XCTAssertEqual(calls.last?.1, [.int(2)], legacyBehaviors[2])
        for action in [other.style.onMenu, other.style.onLongPress] {
            runtime.perform(action: try XCTUnwrap(action), on: other)
            XCTAssertEqual(calls.last?.0, "ui.menu", legacyBehaviors[3])
            XCTAssertEqual(calls.last?.1.first, .string("stagedPicked"), legacyBehaviors[3])
        }
        XCTAssertTrue(runtime.handle("stagedPicked", [.int(0)]))
        XCTAssertEqual(calls.last?.0, "chatStaged.pick", legacyBehaviors[4])
    }

    func testTilesTransitionAndMove() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, files: [file(1, image: true)])
        let tile = try XCTUnwrap(element("tile.1", in: runtime.root))
        XCTAssertTrue(tile.style.transition.hasPrefix("springGrow"), legacyBehaviors[5])
        XCTAssertTrue(tile.style.transition.hasSuffix("shrink") || tile.style.transition.contains("|shrink"), legacyBehaviors[5])
        XCTAssertEqual(tile.style.animation, 0.2, accuracy: 0.001, legacyBehaviors[5])
    }
}
