import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class EncryptedExportReadyFlowTests: XCTestCase {
    private final class Calls {
        var names: [String] = []
        var warning: (arguments: [Value], call: LoomCall)?
        var update: ((Value) -> Void)?

        func publish(copied: Bool) {
            update?(.record([
                "ready": .bool(true),
                "copied": .bool(copied),
                "viewerName": .string("Telegram Export.html"),
                "dataFolderName": .string("data")
            ]))
        }
    }

    private final class Screen {
        let runtime: LoomRuntime
        let calls = Calls()

        init(copied: Bool = false) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("ChatExportUI/Sources/ChatExportUI/Loom/chat.export.encrypted.loom")
            let source = try String(contentsOf: file, encoding: .utf8)
            let calls = self.calls
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("encryptedExport.state") { _, _, update in
                calls.update = update
                calls.publish(copied: copied)
                return { calls.update = nil }
            }
            libraries.implementAction("encryptedExport.copyPassword") { _, _ in
                calls.names.append("copyPassword")
                calls.publish(copied: true)
            }
            libraries.implementAction("encryptedExport.confirmClose") { args, call in
                calls.names.append("confirmClose")
                calls.warning = (args, call)
            }
            for action in ["encryptedExport.openInBrowser", "encryptedExport.showInFinder", "ui.toast", "ui.done"] {
                libraries.implementAction(action) { args, _ in
                    calls.names.append(action)
                    if action == "ui.toast" {
                        XCTAssertEqual(args, [.string("Password copied to clipboard.")])
                    }
                }
            }
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(doc.meta["closable"], .bool(false))
            let environment = try englishFlowEnvironment()
            runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        var copied: Value? {
            guard case let .record(data)? = runtime.value(of: "data") else { return nil }
            return data["copied"]
        }

        var text: [String] {
            _ = runtime.flush()
            var text: [String] = []
            func visit(_ element: Element) {
                if element.kind == .text { text.append(element.style.text) }
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return text
        }

        func tap(_ id: String) throws {
            var found: Element?
            func visit(_ element: Element) {
                if element.style.id == id { found = element }
                element.children.forEach(visit)
            }
            visit(runtime.root)
            let element = try XCTUnwrap(found, id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func reply(_ choice: String) throws {
            let warning = try XCTUnwrap(calls.warning)
            calls.warning = nil
            warning.call.send(warning.arguments[0].text, [.string(choice)])
            let delivered = XCTestExpectation(description: "Warning reply delivered")
            DispatchQueue.main.async { delivered.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [delivered], timeout: 1), .completed)
            _ = runtime.flush()
        }
    }

    func testFileActionsAndCopyThenDone() throws {
        let screen = try Screen()
        XCTAssertEqual(screen.text, [
            "PASSWORD FOR THIS EXPORT",
            "Save this password. You’ll need it to open the export, and Telegram can’t recover it.",
            "Open in Browser", "Show in Finder",
            "Enter the password in your browser. If you move the export, keep “Telegram Export.html” and the “data” folder together.",
        ])
        try screen.tap("export_open_browser")
        try screen.tap("export_reveal")
        try screen.tap("export_copy_password")
        XCTAssertEqual(screen.copied, .bool(true))
        XCTAssertTrue(screen.text.contains("Password copied. Keep it somewhere safe. Telegram can’t recover it."))
        XCTAssertTrue(screen.runtime.handle("primary"))
        XCTAssertEqual(screen.calls.names, ["encryptedExport.openInBrowser", "encryptedExport.showInFinder", "copyPassword", "ui.toast", "ui.done"])
    }

    func testHeaderCloseCanDismissWarningAndRetry() throws {
        let screen = try Screen()
        XCTAssertTrue(screen.runtime.handle("closeButton"))
        XCTAssertEqual(screen.calls.warning?.arguments, [
            .string("closeChoice"),
            .string("Save the Password?"),
            .string("You haven't copied the password. Without it, nobody can open this export, and Telegram can't show the password again."),
            .string("Copy Password"),
            .string("Close Anyway")
        ])
        XCTAssertTrue(screen.runtime.handle("primary"))
        XCTAssertEqual(screen.calls.names, ["confirmClose"])
        try screen.reply("cancel")
        XCTAssertEqual(screen.runtime.value(of: "closing"), .bool(false))
        XCTAssertTrue(screen.runtime.handle("primary"))
        try screen.reply("close")
        XCTAssertEqual(screen.calls.names, ["confirmClose", "confirmClose", "ui.done"])
        XCTAssertEqual(screen.copied, .bool(false))
    }

    func testWarningCopyCopiesBeforeClosing() throws {
        let screen = try Screen()
        XCTAssertTrue(screen.runtime.handle("primary"))
        try screen.reply("copy")
        XCTAssertEqual(screen.calls.names, ["confirmClose", "copyPassword", "ui.toast", "ui.done"])
        XCTAssertEqual(screen.copied, .bool(true))
    }

    func testAlreadyCopiedPasswordClosesWithoutWarning() throws {
        let screen = try Screen(copied: true)
        XCTAssertTrue(screen.text.contains("Password copied. Keep it somewhere safe. Telegram can’t recover it."))
        XCTAssertTrue(screen.runtime.handle("closeButton"))
        XCTAssertEqual(screen.calls.names, ["ui.done"])
    }
}
