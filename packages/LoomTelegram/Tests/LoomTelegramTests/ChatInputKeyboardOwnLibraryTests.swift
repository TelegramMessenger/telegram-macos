import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputKeyboardOwnLibraryTests: XCTestCase {
    func testSourceAndBundledDocumentsUseOnlyKeyboardLibrary() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.keyboard.loom")
        let bundledURL = sourceURL.deletingPathExtension().appendingPathExtension("loomb")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: chatInputLoomModules)
        let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]

        for (url, document) in [(sourceURL, compiled), (bundledURL, bundled)] {
            let file = url.lastPathComponent
            XCTAssertEqual(document.functions.filter { !$0.hasPrefix("chatKeyboard.") }, [], file)
            XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, file)
            XCTAssertEqual(Set(document.meta.keys).subtracting(allowedMeta), [], file)
        }
    }
}
