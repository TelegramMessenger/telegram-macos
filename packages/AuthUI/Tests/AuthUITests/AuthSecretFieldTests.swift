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

    func testAnExternalLoginCodeFillsTheSecretFieldAndSubmitsWithoutEnteringState() throws {
        let session = Auth_CodeEntrySession()
        var submitted: [String] = []
        var edits = 0
        session.update(locked: false, error: nil, number: "15551234567", type: .sms(length: 5), timeout: nil, nextType: nil, takeEdit: {}, takeNext: { submitted.append($0) }, takeResend: {}, takeError: { edits += 1 })
        let (window, view) = try makeView("auth.code", libraries: session.libraries, context: LoomUIContext(theme: .light, localize: { $0 }))
        drain()
        view.updateNow()
        session.applyExternalLoginCode("98765")
        XCTAssertEqual(submitted, ["98765"])
        XCTAssertEqual(edits, 0)
        XCTAssertFalse(everyStateValue(view).contains("98765"))
        let field = try XCTUnwrap(view.element(id: "code"))
        XCTAssertEqual(field.style.secretField, "authCode.code")
        XCTAssertNil(field.style.binding)
        window.close()
    }

    func testAnExternalCodeThatArrivesBeforeTheFieldExistsIsAppliedWhenItAttaches() throws {
        let session = Auth_CodeEntrySession()
        var submitted: [String] = []
        session.update(locked: false, error: nil, number: "15551234567", type: .sms(length: 5), timeout: nil, nextType: nil, takeEdit: {}, takeNext: { submitted.append($0) }, takeResend: {}, takeError: {})
        session.applyExternalLoginCode("98765")
        XCTAssertEqual(submitted, [])
        let (window, view) = try makeView("auth.code", libraries: session.libraries, context: LoomUIContext(theme: .light, localize: { $0 }))
        view.updateNow()
        drain()
        drain()
        XCTAssertEqual(submitted, ["98765"])
        window.close()
    }

    func testALockedStepFillsAnExternalCodeWithoutSubmittingIt() throws {
        let session = Auth_CodeEntrySession()
        var submitted: [String] = []
        session.update(locked: true, error: nil, number: "15551234567", type: .sms(length: 5), timeout: nil, nextType: nil, takeEdit: {}, takeNext: { submitted.append($0) }, takeResend: {}, takeError: {})
        let (window, view) = try makeView("auth.code", libraries: session.libraries, context: LoomUIContext(theme: .light, localize: { $0 }))
        drain()
        view.updateNow()
        session.applyExternalLoginCode("98765")
        XCTAssertEqual(submitted, [])
        window.close()
    }

    func testAnExternalCodeOfAnotherLengthIsIgnored() throws {
        let session = Auth_CodeEntrySession()
        var submitted: [String] = []
        session.update(locked: false, error: nil, number: "15551234567", type: .sms(length: 5), timeout: nil, nextType: nil, takeEdit: {}, takeNext: { submitted.append($0) }, takeResend: {}, takeError: {})
        let (window, view) = try makeView("auth.code", libraries: session.libraries, context: LoomUIContext(theme: .light, localize: { $0 }))
        drain()
        view.updateNow()
        session.applyExternalLoginCode("123")
        XCTAssertEqual(submitted, [])
        window.close()
    }

    func testThePasswordStaysInTheNativeFieldAcrossARevealAndReachesTheFlowOnReturn() throws {
        let session = Auth_PasswordEntrySession()
        var submitted: [String] = []
        var edits = 0
        session.update(locked: false, error: nil, hint: nil, takeNext: { submitted.append($0) }, takeError: { edits += 1 }, takeForgot: { _, _ in })
        let base = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let environment = AuthFieldLoomControl.environment(base, fields: ["password"])
        let (window, view) = try makeView("auth.password", libraries: session.libraries, context: environment.context)
        drain()
        view.updateNow()
        XCTAssertTrue(view.focusField(id: "password"))
        let secure = try XCTUnwrap(textFields(in: view).first { $0 is NSSecureTextField })
        secure.stringValue = "hunter2"
        secure.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: secure))
        drain()
        XCTAssertEqual(edits, 1)
        XCTAssertFalse(everyStateValue(view).contains("hunter2"))
        let reveal = try XCTUnwrap(view.element(id: "reveal"))
        view.runtime.perform(action: try XCTUnwrap(reveal.style.onTap), on: reveal)
        view.updateNow()
        let plain = try XCTUnwrap(textFields(in: view).first { !($0 is NSSecureTextField) && !$0.isHidden })
        XCTAssertEqual(plain.stringValue, "hunter2")
        XCTAssertFalse(everyStateValue(view).contains("hunter2"))
        XCTAssertTrue(plain.delegate?.control?(plain, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))) ?? false)
        XCTAssertEqual(submitted, ["hunter2"])
        window.close()
    }

    func testNextAsksTheNativeFieldToSubmitAndAnEmptyPasswordDoesNothing() throws {
        let session = Auth_PasswordEntrySession()
        var submitted: [String] = []
        session.update(locked: false, error: nil, hint: nil, takeNext: { submitted.append($0) }, takeError: {}, takeForgot: { _, _ in })
        let base = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let environment = AuthFieldLoomControl.environment(base, fields: ["password"])
        let (window, view) = try makeView("auth.password", libraries: session.libraries, context: environment.context)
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
