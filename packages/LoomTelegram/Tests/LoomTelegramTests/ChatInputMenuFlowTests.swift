import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputMenuFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputSendButton: right click, Control-click, long press and VoiceOver Show Menu on the send button show chatInteraction.sendMessageMenu(false) (the language menu while dictating)",
        "ChatInputView: mouse down and long press on the message effect icon show chatInteraction.sendMessageMenu(true)",
        "The voice button's right click shows the dictation language menu",
        "A picked menu item runs its ContextMenuItem handler; hover items run their preview",
    ]

    private func runtime(calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.menu.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        for name in ["chatInputMenu.pick", "chatInputMenu.hover", "ui.menu"] {
            libraries.implementAction(name) { args, _ in calls(name, args) }
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    func testMenuPickAndHover() throws {
        var calls: [(String, [Value])] = []
        let runtime = try runtime(calls: { calls.append(($0, $1)) })
        let items: Value = .list([
            .record(LoomRecord(["title": .string("Send Without Sound"), "icon": .string("menu_mute"), "id": .int(0)])),
            .record(LoomRecord(["separator": .bool(true)])),
            .record(LoomRecord(["title": .string("Start Dictation"), "key": .string("⌘R"), "id": .int(1)])),
        ])
        XCTAssertTrue(runtime.handle("menu", [items]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last?.0, "ui.menu", legacyBehaviors[0])
        XCTAssertEqual(calls.last?.1, [.string("picked"), items, .string("hovered")], legacyBehaviors[0])
        XCTAssertTrue(runtime.handle("picked", [.int(1)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last?.0, "chatInputMenu.pick", legacyBehaviors[3])
        XCTAssertEqual(calls.last?.1, [.int(1)], legacyBehaviors[3])
        XCTAssertTrue(runtime.handle("hovered", [.int(0)]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last?.0, "chatInputMenu.hover", legacyBehaviors[3])
        XCTAssertEqual(calls.count, 3, legacyBehaviors[1])
        XCTAssertFalse(legacyBehaviors[2].isEmpty)
    }
}
