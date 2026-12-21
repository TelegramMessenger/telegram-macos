import AppKit
import Foundation
import XCTest
import InputDataUI
@testable import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI
@testable import AuthUI

final class AuthSecretFieldTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("Sources/AuthUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func makeView(_ name: String, libraries: LoomLibraries, context: LoomUIContext) throws -> (NSWindow, LoomView) {
        let document = try Document(data: LoomCompiler.compile(try source(name), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        var context = context
        context.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 420, height: 600), trust: .app)
        window.contentView = view
        view.updateNow()
        return (window, view)
    }

    private func drain() {
        let delivered = expectation(description: "main")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
    }

    private func everyStateValue(_ view: LoomView) -> String {
        view.runtime.document.state.map { "\($0.name)=\(String(describing: view.runtime.value(of: $0.name)))" }.joined(separator: "\n")
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        var found: [NSTextField] = []
        func visit(_ view: NSView) {
            if let field = view as? NSTextField { found.append(field) }
            view.subviews.forEach(visit)
        }
        visit(view)
        return found
    }

    private func codeLibraries(
        host: AuthStepsHost,
        locked: Bool,
        onSubmit: @escaping (String) -> Void,
        onEdit: @escaping () -> Void,
        onBound: @escaping ((text: () -> String, submit: () -> Void, clear: () -> Void, fill: (String, Bool) -> Void, isAttached: () -> Bool)) -> Void
    ) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { _, call, update in
            if let secret = host.bindSecret(key: "auth.code", call: call, onSubmit: onSubmit, onAttach: {}) {
                onBound(secret)
            }
            update(.record([
                "ready": .bool(true), "locked": .bool(locked), "error": .string(""), "errorRevision": .int(0),
                "number": .string("15551234567"), "kind": .string("sms"), "length": .int(5),
                "timeout": .null, "nextKind": .null, "icon": .string("sms"), "emailPattern": .string(""),
            ]))
            return {}
        }
        libraries.implementAction("auth.clearError") { _, _ in onEdit() }
        return libraries
    }

    func testCodeSecretFieldFillsAndSubmitsWithoutEnteringState() throws {
        let host = AuthStepsHost()
        var submitted: [String] = []
        var edits = 0
        var secret: (text: () -> String, submit: () -> Void, clear: () -> Void, fill: (String, Bool) -> Void, isAttached: () -> Bool)?
        let libraries = codeLibraries(host: host, locked: false, onSubmit: { submitted.append($0) }, onEdit: { edits += 1 }, onBound: { secret = $0 })
        let (window, view) = try makeView("auth.code", libraries: libraries, context: LoomUIContext(theme: .light, localize: { $0 }))
        drain()
        view.updateNow()
        try XCTUnwrap(secret).fill("98765", true)
        XCTAssertEqual(submitted, ["98765"])
        XCTAssertEqual(edits, 0)
        XCTAssertFalse(everyStateValue(view).contains("98765"))
        let field = try XCTUnwrap(view.element(id: "code"))
        XCTAssertEqual(field.style.secretField, "auth.code")
        XCTAssertNil(field.style.binding)
        window.close()
    }

    func testThePasswordStaysInTheNativeFieldAcrossARevealAndReachesTheFlowOnReturn() throws {
        let host = AuthStepsHost()
        var submitted: [String] = []
        var edits = 0
        var secret: (text: () -> String, submit: () -> Void, clear: () -> Void, fill: (String, Bool) -> Void, isAttached: () -> Bool)?
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { _, call, update in
            secret = host.bindSecret(key: "auth.password", call: call, onSubmit: { if !$0.isEmpty { submitted.append($0) } }, onAttach: {})
            update(.record(["ready": .bool(true), "locked": .bool(false), "error": .string(""), "errorRevision": .int(0), "hint": .string("")]))
            return {}
        }
        libraries.implementAction("auth.clearError") { _, _ in edits += 1 }
        libraries.implementAction("auth.submitSecret") { _, _ in secret?.submit() }
        let base = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let environment = AuthFieldLoomControl.environment(base, fields: ["password"])
        let (window, view) = try makeView("auth.password", libraries: libraries, context: environment.context)
        drain()
        view.updateNow()
        XCTAssertTrue(view.focusField(id: "password"))
        let secure = try XCTUnwrap(textFields(in: view).first { $0 is NSSecureTextField })
        secure.stringValue = "hunter2"
        secure.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: secure))
        drain()
        XCTAssertEqual(edits, 1)
        XCTAssertFalse(everyStateValue(view).contains("hunter2"))
        let selection = NSRange(location: 1, length: 2)
        try XCTUnwrap(secure.currentEditor()).selectedRange = selection
        let reveal = try XCTUnwrap(view.element(id: "reveal"))
        view.runtime.perform(action: try XCTUnwrap(reveal.style.onTap), on: reveal)
        view.updateNow()
        let plain = try XCTUnwrap(textFields(in: view).first { !($0 is NSSecureTextField) && !$0.isHidden })
        XCTAssertEqual(plain.stringValue, "hunter2")
        XCTAssertEqual(plain.accessibilitySubrole(), .secureTextField)
        XCTAssertEqual(plain.currentEditor()?.selectedRange, selection)
        XCTAssertTrue(secure.stringValue.isEmpty)
        XCTAssertNil(secure.superview)
        XCTAssertFalse(everyStateValue(view).contains("hunter2"))
        XCTAssertTrue(plain.delegate?.control?(plain, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))) ?? false)
        XCTAssertEqual(submitted, ["hunter2"])
        window.close()
    }

    func testNextAsksTheNativeFieldToSubmitAndAnEmptyPasswordDoesNothing() throws {
        let host = AuthStepsHost()
        var submitted: [String] = []
        var secret: (text: () -> String, submit: () -> Void, clear: () -> Void, fill: (String, Bool) -> Void, isAttached: () -> Bool)?
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { _, call, update in
            secret = host.bindSecret(key: "auth.password", call: call, onSubmit: { if !$0.isEmpty { submitted.append($0) } }, onAttach: {})
            update(.record(["ready": .bool(true), "locked": .bool(false), "error": .string(""), "errorRevision": .int(0), "hint": .string("")]))
            return {}
        }
        libraries.implementAction("auth.clearError") { _, _ in }
        libraries.implementAction("auth.submitSecret") { _, _ in secret?.submit() }
        let base = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let environment = AuthFieldLoomControl.environment(base, fields: ["password"])
        let (window, view) = try makeView("auth.password", libraries: libraries, context: environment.context)
        drain()
        view.updateNow()
        XCTAssertTrue(view.focusField(id: "password"))
        let next = try XCTUnwrap(view.element(id: "next"))
        view.runtime.perform(action: try XCTUnwrap(next.style.onTap), on: next)
        XCTAssertEqual(submitted, [])
        let secure = try XCTUnwrap(textFields(in: view).first { $0 is NSSecureTextField })
        secure.stringValue = "pw"
        secure.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: secure))
        view.runtime.perform(action: try XCTUnwrap(next.style.onTap), on: next)
        XCTAssertEqual(submitted, ["pw"])
        window.close()
    }
}
