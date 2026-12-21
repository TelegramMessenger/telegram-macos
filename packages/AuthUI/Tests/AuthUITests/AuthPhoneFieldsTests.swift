import AppKit
import Foundation
import XCTest
import InputDataUI
@testable import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI

import TelegramCore
@testable import AuthUI

final class AuthPhoneFieldsTests: XCTestCase {
    private let us = Country(id: "US", name: "United States", localizedName: "United States", countryCodes: [Country.CountryCode(code: "1", prefixes: [], patterns: ["XXX XXX XXXX"])], hidden: false)

    private let uk = Country(id: "GB", name: "United Kingdom", localizedName: "United Kingdom", countryCodes: [Country.CountryCode(code: "44", prefixes: [], patterns: ["XXXX XXXXXX"])], hidden: false)

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func drain() {
        let delivered = expectation(description: "main")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 2)
    }

    private func makeSession(locked: Bool = false, previewsEveryTextField: Bool = false, submitted: @escaping (String) -> Void = { _ in }) throws -> (AuthStepsHost, NSWindow, LoomView) {
        let host = AuthStepsHost()
        host.setCountries([us, uk])
        host.fields.locked = locked
        host.fields.model.setEntry(countryCode: 1, number: "")
        host.fields.onSubmit = submitted
        var publish: (() -> Void)?
        host.fields.onChange = { publish?() }
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { _, _, update in
            let send = {
                var record: [String: Value] = [
                    "ready": .bool(true), "locked": .bool(locked), "error": .string(""),
                    "qrEnabled": .bool(true), "passkeyAvailable": .bool(false), "appName": .string("Telegram"),
                ]
                for (k, v) in host.phoneState() { record[k] = v }
                update(.record(record))
            }
            publish = send
            send()
            return {}
        }
        libraries.implementAction("auth.submitPhone") { _, _ in host.fields.submit() }
        libraries.implementAction("auth.selectCountry") { args, _ in if let id = args.first?.asString { host.fields.selectCountry(id: id) } }
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("Sources/AuthUI/Loom/auth.phone.loom"), encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let base = LoomUIEnvironment {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            if previewsEveryTextField {
                context.previewNativeControl = { element, size, _ in
                    element.kind == .textField ? LoomNativePreview(frame: CGRect(origin: .zero, size: size), image: nil) : nil
                }
            }
            return context
        }
        var context = AuthPhoneFieldLoomControl.environment(base, fields: host.fields).context
        context.libraries = libraries
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = LoomView(document: document, context: context, frame: NSRect(x: 0, y: 0, width: 420, height: 600), trust: .app)
        window.contentView = view
        view.updateNow()
        drain()
        view.updateNow()
        return (host, window, view)
    }

    private func field(_ view: LoomView, _ id: String) throws -> NSTextField {
        let responder = try XCTUnwrap(view.textInputResponder(id: id), id)
        if let field = responder as? NSTextField { return field }
        return try XCTUnwrap((responder as? NSTextView)?.delegate as? NSTextField, id)
    }

    private func type(_ text: String, in field: NSTextField) {
        field.stringValue = text
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    private func command(_ selector: Selector, in field: NSTextField, text: String = "", caret: Int = 0) -> Bool {
        let textView = NSTextView()
        textView.string = text
        textView.setSelectedRange(NSRange(location: caret, length: 0))
        return field.delegate?.control?(field, textView: textView, doCommandBy: selector) ?? false
    }

    func testBothFieldsAreMaterializedAtOnceEvenWhenTheAppPreviewsTextFields() throws {
        let (session, window, view) = try makeSession(previewsEveryTextField: true)
        XCTAssertNotNil(session.fields.codeControl)
        XCTAssertNotNil(session.fields.numberControl)
        XCTAssertEqual(try field(view, "phoneCode").stringValue, "+1")
        window.close()
    }

    func testTabMovesBetweenEditorsAndReattachingRestoresThePreferredField() throws {
        let (session, window, view) = try makeSession()
        defer { window.close() }
        XCTAssertEqual(view.focusedFieldId, session.fields.preferredID)
        let number = try field(view, "phoneNumber")
        let code = try field(view, "phoneCode")
        XCTAssertTrue(command(#selector(NSResponder.insertBacktab(_:)), in: number))
        XCTAssertEqual(view.focusedFieldId, "phoneCode")
        XCTAssertTrue(command(#selector(NSResponder.insertTab(_:)), in: code))
        XCTAssertEqual(view.focusedFieldId, "phoneNumber")
        window.contentView = nil
        window.contentView = view
        drain()
        XCTAssertEqual(view.focusedFieldId, session.fields.preferredID)
    }

    func testTheFieldsStartWithTheEntryAndNoSecretsOrTextEnterTheDocumentState() throws {
        let (session, window, view) = try makeSession()
        XCTAssertEqual(try field(view, "phoneCode").stringValue, "+1")
        XCTAssertEqual(try field(view, "phoneNumber").stringValue, "")
        XCTAssertEqual(session.fields.model.selected, us)
        XCTAssertNil(view.element(id: "phoneNumber")?.style.binding)
        window.close()
    }

    func testTypingFormatsTheNumberAndBringsNextBackInPlaceOfQr() throws {
        let (_, window, view) = try makeSession()
        XCTAssertNotNil(view.element(id: "qr"))
        let number = try field(view, "phoneNumber")
        type("5551", in: number)
        XCTAssertEqual(number.stringValue, "555 1")
        drain()
        view.updateNow()
        let hint = try XCTUnwrap(view.element(id: "phoneHint"))
        XCTAssertEqual(hint.style.text, "     -- ----")
        XCTAssertTrue(hint.style.hitThrough)
        XCTAssertEqual(hint.style.accessibilityRole, "none")
        XCTAssertFalse(String(describing: view.runtime.value(of: "data")).contains("555"))
        XCTAssertNil(view.element(id: "qr"))
        XCTAssertNotNil(view.element(id: "next"))
        window.close()
    }

    func testReturnInTheNumberFieldSubmitsTheCodeAndNumberOnlyWhenThereIsANumber() throws {
        var submitted: [String] = []
        let (_, window, view) = try makeSession(submitted: { submitted.append($0) })
        let number = try field(view, "phoneNumber")
        XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:)), in: number))
        XCTAssertEqual(submitted, [])
        type("5551", in: number)
        XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:)), in: number))
        XCTAssertEqual(submitted, ["+1555 1"])
        window.close()
    }

    func testALockedStepIgnoresReturnAndNext() throws {
        var submitted: [String] = []
        let (_, window, view) = try makeSession(locked: true, submitted: { submitted.append($0) })
        let number = try field(view, "phoneNumber")
        XCTAssertFalse(number.isEditable)
        type("5551", in: number)
        XCTAssertTrue(command(#selector(NSResponder.insertNewline(_:)), in: number))
        XCTAssertEqual(submitted, [])
        window.close()
    }

    func testBackspaceRemovesATrailingSeparatorInOneStepAndOtherwiseLeavesTheEditToTheField() throws {
        let (session, window, view) = try makeSession()
        let number = try field(view, "phoneNumber")
        type("555", in: number)
        XCTAssertEqual(number.stringValue, "555 ")
        XCTAssertTrue(command(#selector(NSResponder.deleteBackward(_:)), in: number, text: "555 ", caret: 4))
        XCTAssertEqual(number.stringValue, "555")
        XCTAssertEqual(session.fields.model.number, "555")
        XCTAssertFalse(command(#selector(NSResponder.deleteBackward(_:)), in: number, text: "555", caret: 3))
        window.close()
    }

    func testPastingAnInternationalNumberIntoTheCodeFieldSplitsItIntoCodeAndNumber() throws {
        let (session, window, view) = try makeSession()
        let code = try field(view, "phoneCode")
        let number = try field(view, "phoneNumber")
        type("+447911123456", in: code)
        XCTAssertEqual(code.stringValue, "+44")
        XCTAssertEqual(number.stringValue, "7911 123456")
        XCTAssertEqual(session.fields.model.selected, uk)
        window.close()
    }

    func testTheNumberFieldStartsAfterTheMeasuredCodeText() throws {
        let (session, window, view) = try makeSession()
        let width = session.fields.codeWidth
        XCTAssertGreaterThan(width, 0)
        let code = try XCTUnwrap(view.element(id: "phoneCode"))
        let number = try XCTUnwrap(view.element(id: "phoneNumber"))
        XCTAssertEqual(code.style.width, width)
        XCTAssertEqual(number.style.width, 250 - width)
        window.close()
    }
}
