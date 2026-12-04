import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSendClusterOwnLibraryTests: XCTestCase {
    private let behaviors = [
        "The embedded send controls use no library functions except the send cluster's chatInputSend",
        "The embedded screen's initial appear event performs no work",
        "The embedded send controls use only metadata supported by the embedded screen",
    ]

    func testSourceAndBundledDocumentsAreSelfContained() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]

        for name in ["send", "slowmode", "icon", "recordmode", "sendcluster"] {
            let sourceURL = directory.appendingPathComponent("chat.input.\(name).loom")
            let bundledURL = sourceURL.deletingPathExtension().appendingPathExtension("loomb")
            let source = try String(contentsOf: sourceURL, encoding: .utf8)
            let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
            let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))

            for (url, document) in [(sourceURL, compiled), (bundledURL, bundled)] {
                let file = url.lastPathComponent
                let allowed = name == "sendcluster" ? Set(LoomTelegramLibraries.chatInputSend.functions.map(\.name)) : []
                XCTAssertTrue(allowed.isSuperset(of: document.functions), "\(file): \(behaviors[0])")
                XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(file): \(behaviors[1])")
                XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(file): \(behaviors[2])")
            }
        }
    }
}
