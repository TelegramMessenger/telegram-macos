import AppKit
import LoomCore
import LoomTelegram
import LoomUI
import XCTest
import LoomCompiler

final class ChatInputKeyboardPointerTests: XCTestCase {
    func testReplacingKeyboardCancelsPressAtSamePosition() throws {
        _ = NSApplication.shared
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let asset = packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: asset, profile: .telegram))
        let frame = CGRect(x: 0, y: 0, width: 200, height: 100)
        let view = LoomView(document: document, frame: frame, trust: .app)
        view.acceptsFocus = false
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        var calls: [[Value]] = []
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("chatKeyboard.press") { args, _ in calls.append(args) }
        view.runtime.libraries = libraries

        func keyboardPart(revision: String, width: Int = 150, background: String = "track") -> Value {
            let button: Value = .record(["title": "Start"])
            let content: Value = .record(["track": .string(background), "text": "text", "rows": .list([.list([button])])])
            let keyboard: Value = .record([
                "width": .int(width), "scale": 2, "radius": 16, "content": content, "revision": .string(revision),
            ])
            return .record([
                "key": "keyboard", "kind": "keyboard", "x": 10, "y": 10, "w": .int(width), "h": 34, "vh": 34,
                "cr": 16, "o": 1, "d": 0, "od": 0, "st": .record(["kb": keyboard, "motion": 0]),
            ])
        }

        func publish(_ operation: LoomListOp) {
            XCTAssertTrue(view.runtime.applyListOps("parts", [operation]))
            view.updateNow()
        }

        XCTAssertTrue(view.runtime.handle("document", [.record(["on": true, "w": 200, "h": 100])]))
        publish(.insert(at: 0, record: keyboardPart(revision: "first")))
        let first = try XCTUnwrap(view.element(id: "keyboard.b0_0"))
        let location = view.convert(CGPoint(x: 50, y: 25), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        view.mouseDown(with: try event(.leftMouseDown))
        publish(.update(key: "keyboard", record: keyboardPart(revision: "second")))
        let replacement = try XCTUnwrap(view.element(id: "keyboard.b0_0"))
        XCTAssertFalse(first === replacement)
        view.mouseUp(with: try event(.leftMouseUp))
        XCTAssertTrue(calls.isEmpty)

        view.mouseDown(with: try event(.leftMouseDown))
        publish(.update(key: "keyboard", record: keyboardPart(revision: "second", width: 160, background: "green")))
        XCTAssertTrue(replacement === view.element(id: "keyboard.b0_0"))
        view.mouseUp(with: try event(.leftMouseUp))
        XCTAssertEqual(calls, [[0, 0, "second"]])
        withExtendedLifetime(window) {}
    }
}
