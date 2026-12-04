import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class LazyReorderScreenTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.close() }
        windows = []
        super.tearDown()
    }

    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("StickerSettingsUI/Sources/StickerSettingsUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func pack(_ id: Int, count: Int = 10) -> Value {
        .record(["id": .string("\(id)"), "title": .string("Pack \(id)"), "shortName": .string("s\(id)"), "count": .int(count), "thumbnail": .string("")])
    }

    private func screen(_ name: String, source: String, value: Value, actions: [String], calls: @escaping (String) -> Void) throws -> LoomView {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource(source) { _, _, update in update(value); return {} }
        for a in actions { libraries.implementAction(a) { args, _ in calls(([a] + args.map { $0.text }).joined(separator: " ")) } }
        let compiled = try LoomCompiler.compile(try self.source(name), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        var c = LoomUIContext(theme: .light, localize: { $0 })
        c.libraries = libraries
        let view = LoomView(document: try Document(data: compiled.encoded()), context: c, frame: NSRect(x: 0, y: 0, width: 400, height: 900), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func mouse(_ type: NSEvent.EventType, _ p: NSPoint, in view: LoomView) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: 0, windowNumber: view.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    private func drag(_ view: LoomView, from a: String, to b: String) throws {
        let ra = view.rect(of: try XCTUnwrap(view.element(id: a), a)), rb = view.rect(of: try XCTUnwrap(view.element(id: b), b))
        let start = NSPoint(x: ra.midX - 60, y: ra.midY)
        view.mouseDown(with: mouse(.leftMouseDown, start, in: view))
        view.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: start.x, y: start.y + 30), in: view))
        XCTAssertNotNil(view.subviews.compactMap { $0 as? LoomLiftView }.first, "the drag lifts the row")
        let target = NSPoint(x: start.x, y: rb.midY)
        view.mouseDragged(with: mouse(.leftMouseDragged, target, in: view))
        view.mouseUp(with: mouse(.leftMouseUp, target, in: view))
        let deadline = Date().addingTimeInterval(5)
        while view.subviews.contains(where: { $0 is LoomLiftView }) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
    }

    func testInstalledStickerPacksReorderByDragOnTheLazyList() throws {
        var calls: [String] = []
        let state: Value = .record(["ready": .bool(true), "suggest": .string("installed"), "loop": .bool(true), "dynamicOrder": .bool(false), "featuredCount": .int(0), "featuredUnread": .int(0), "hasEmoji": .bool(false), "quick": .string(""), "quickLabel": .string(""), "packs": .list((1...200).map { pack($0) })])
        let view = try screen("stickers.installed", source: "installedStickers.state", value: state, actions: ["installedStickers.movePack"], calls: { calls.append($0) })
        XCTAssertTrue(view.runtime.lazyForEaches.contains { $0.isLazy && $0.style.onMove != nil })
        try drag(view, from: "pack-2", to: "pack-4")
        XCTAssertEqual(calls, ["installedStickers.movePack 2 4 true"])
    }

    func testCustomEmojiPacksReorderByDragOnTheLazyList() throws {
        var calls: [String] = []
        let items = [pack(1), pack(2), pack(201, count: 0)] + (3...200).map { pack($0) }
        let state: Value = .record(["ready": .bool(true), "items": .list(items)])
        let view = try screen("stickers.customEmoji", source: "customEmoji.packs", value: state, actions: ["customEmoji.movePack"], calls: { calls.append($0) })
        XCTAssertTrue(view.runtime.lazyForEaches.contains { $0.isLazy && $0.style.onMove != nil })
        try drag(view, from: "pack-2", to: "pack-4")
        XCTAssertEqual(calls, ["customEmoji.movePack 2 4 true"])
    }
}
