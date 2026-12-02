import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderOwnLibraryTests: XCTestCase {
    private let behaviors = [
        "Chat header documents call only chatHeader functions",
        "The embedded host's initial appear dispatch has no handler to invoke",
        "Chat header documents declare no named handlers",
        "Chat header documents use only metadata supported by the embedded host",
    ]

    func testSourceAndBundledDocumentsUseOnlyTheirOwnLibrary() throws {
        let ids = [
            "chat.header.actions", "chat.header.back", "chat.header.botad", "chat.header.botmanager",
            "chat.header.cluster", "chat.header.groupcall", "chat.header.monoforum", "chat.header.pendingrequests", "chat.header.pinned",
            "chat.header.promo", "chat.header.removepaid", "chat.header.requestchat", "chat.header.restarttopic",
            "chat.header.search", "chat.header.searchtags", "chat.header.stack", "chat.header.title", "chat.header.translate", "chat.navigate",
        ]
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.null)
            return {}
        }
        for action in ["chatHeader.dismiss", "chatHeader.restartTopic"] {
            libraries.implementAction(action) { _, _ in }
        }

        for id in ids {
            let sourceName = "\(id).loom"
            let source = try String(contentsOf: directory.appendingPathComponent(sourceName), encoding: .utf8)
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
            assertHostContract(compiled, name: sourceName)

            let bundledName = "\(id).loomb"
            let loombURL = directory.appendingPathComponent(bundledName)
            let bundledData = try LoomScreenBuild.binary(at: loombURL, profile: .telegram)
            XCTAssertEqual(compiled.encoded(), bundledData, "\(bundledName) must match \(sourceName)")
            let bundled = try Document(data: bundledData)
            assertHostContract(bundled, name: bundledName)
        }
    }

    private func assertHostContract(_ document: Document, name: String, file: StaticString = #filePath, line: UInt = #line) {
        let otherFunctions = document.functions.filter { !$0.hasPrefix("chatHeader.") }
        XCTAssertTrue(otherFunctions.isEmpty, "\(name): \(behaviors[0]) (found \(otherFunctions))", file: file, line: line)
        XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(name): \(behaviors[1])", file: file, line: line)
        XCTAssertTrue(document.handlers.isEmpty, "\(name): \(behaviors[2])", file: file, line: line)
        let otherMeta = Set(document.meta.keys).subtracting(["background", "acceptsFocus", "structuralAnimation", "widthState"])
        XCTAssertTrue(otherMeta.isEmpty, "\(name): \(behaviors[3]) (found \(otherMeta))", file: file, line: line)
    }
}
