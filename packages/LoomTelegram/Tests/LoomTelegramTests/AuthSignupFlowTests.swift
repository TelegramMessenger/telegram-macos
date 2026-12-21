import XCTest
@testable import LoomCore
import LoomCompiler
import LoomTelegram

final class AuthSignupFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "a click on the photo opens a menu: Login.New.Register.Select (menu_shared_media) and, with a photo chosen, a separator and Login.New.Register.Remove (menu_delete)",
        "Select opens the file panel for one photo (photoExts) and shows the chosen file in the circle",
        "Remove clears the chosen photo",
        "Next (Login.New.Register.Next) with a first name calls takeNext(first, last, photo path or nil): authSignup.submit",
        "Next without a first name shakes the first name field",
        "locked: Next is grey and inactive",
        "error limitExceeded / codeExpired / invalidFirstName / invalidLastName / generic: Login.FloodWait / PHONE_CODE_EXPIRED / Login.InvalidFirstNameError / Login.InvalidLastNameError / UnknownError (no shake)",
        "placeholders Contacts.FirstName.Placeholder and Contacts.LastName.Placeholder while the fields are empty",
        "the terms footer is built but never added to the view in legacy (takeTerms is empty in AuthController): not shown",
        "server calls (signUpWithName, the photo upload) stay in AuthController's unchanged closure",
    ]

    private var calls: [String] = []
    private var update: ((Value) -> Void)?

    private func state(locked: Bool = false, error: String? = nil) -> Value {
        .record(["ready": .bool(true), "locked": .bool(locked), "error": error.map(Value.string) ?? .null])
    }

    private func makeRuntime(_ initial: Value) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("AuthUI/Sources/AuthUI/Loom/auth.signup.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("auth.step") { [unowned self] args, _, update in
            XCTAssertEqual(args.first, .string("signup")); self.update = update; update(initial); return {}
        }
        libraries.implementAction("auth.submitSignup") { [unowned self] args, _ in self.calls.append("submit:" + args.map { $0.text }.joined(separator: "|")) }
        libraries.implementAction("auth.removeSignupPhoto") { [unowned self] _, _ in self.calls.append("remove") }
        libraries.implementAction("auth.pickSignupPhoto") { [unowned self] args, _ in self.calls.append("pick:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.shake") { [unowned self] args, _ in self.calls.append("shake:" + (args.first?.text ?? "")) }
        libraries.implementAction("ui.menu") { [unowned self] args, _ in
            let ids = args.count > 1 ? (args[1].asList ?? []).map { item -> String in
                if case let .record(fields) = item { return fields["id"]?.text ?? (fields["separator"] != nil ? "-" : "") }
                return ""
            } : []
            self.calls.append("menu:" + (args.first?.text ?? "") + ":" + ids.joined(separator: ","))
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("auth.signup"))
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        func visit(_ e: Element) { if found == nil { if e.style.id == id { found = e } else { e.children.forEach(visit) } } }
        visit(runtime.root)
        return found
    }

    private func photoImage(_ runtime: LoomRuntime) throws -> String {
        try XCTUnwrap(find(runtime, "photoImage")).style.image
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let element = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        _ = runtime.flush()
    }

    private func type(_ runtime: LoomRuntime, _ id: String, _ text: String) throws {
        runtime.writeBinding(try XCTUnwrap(find(runtime, id)), .string(text))
        _ = runtime.flush()
    }

    func testPhotoMenuSelectAndRemove() throws {
        let runtime = try makeRuntime(state())
        XCTAssertEqual(try photoImage(runtime), "")
        try tap(runtime, "photo")
        XCTAssertEqual(calls, ["menu:photoAction:select"])
        XCTAssertTrue(runtime.handle("photoAction", [.string("select")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "pick:photoPicked")
        XCTAssertTrue(runtime.handle("photoPicked", [.string("/tmp/me.jpg"), .string("")]))
        _ = runtime.flush()
        XCTAssertEqual(try photoImage(runtime), "")
        XCTAssertTrue(runtime.handle("photoPicked", [.string("/tmp/me.jpg"), .string("picked:example")]))
        _ = runtime.flush()
        XCTAssertEqual(try photoImage(runtime), "picked:example")
        let photo = try XCTUnwrap(find(runtime, "photo"))
        runtime.perform(action: try XCTUnwrap(photo.style.onMenu), on: photo)
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "menu:photoAction:select,-,remove")
        XCTAssertTrue(runtime.handle("photoAction", [.string("remove")]))
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "remove")
        XCTAssertTrue(runtime.handle("photoPicked", [.string("/tmp/me.jpg"), .string("picked:late")]))
        _ = runtime.flush()
        XCTAssertEqual(try photoImage(runtime), "")
    }

    func testNextSendsNamesAndPhoto() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, "first", "Ann")
        try type(runtime, "last", "Lee")
        try tap(runtime, "next")
        XCTAssertTrue(runtime.handle("photoPicked", [.string("/tmp/me.jpg"), .string("")]))
        _ = runtime.flush()
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["submit:Ann|Lee|", "submit:Ann|Lee|/tmp/me.jpg"])
    }

    func testNextWithoutFirstNameShakes() throws {
        let runtime = try makeRuntime(state())
        try type(runtime, "last", "Lee")
        try tap(runtime, "next")
        XCTAssertEqual(calls, ["shake:first"])
    }

    func testLockedStepIgnoresNext() throws {
        let runtime = try makeRuntime(state(locked: true))
        XCTAssertTrue(try XCTUnwrap(find(runtime, "next")).style.disabled)
        try type(runtime, "first", "Ann")
        try tap(runtime, "next")
        XCTAssertEqual(calls, [])
        XCTAssertFalse(try XCTUnwrap(find(try makeRuntime(state()), "next")).style.disabled)
    }

    func testEveryErrorKindHasItsText() throws {
        let expected = ["limitExceeded": "Login.FloodWait", "codeExpired": "PHONE_CODE_EXPIRED", "invalidFirstName": "Login.InvalidFirstNameError", "invalidLastName": "Login.InvalidLastNameError", "generic": "UnknownError"]
        for (kind, text) in expected {
            let runtime = try makeRuntime(state(error: kind))
            XCTAssertTrue(texts(runtime).contains(text), kind)
            XCTAssertFalse(calls.contains { $0.hasPrefix("shake") }, kind)
        }
    }

    func testPlaceholdersShowWhileEmpty() throws {
        let runtime = try makeRuntime(state())
        XCTAssertEqual(try XCTUnwrap(find(runtime, "first")).style.placeholder, "Contacts.FirstName.Placeholder")
        XCTAssertEqual(try XCTUnwrap(find(runtime, "last")).style.placeholder, "Contacts.LastName.Placeholder")
        try type(runtime, "first", "Ann")
        XCTAssertEqual(try XCTUnwrap(find(runtime, "first")).style.text, "Ann")
        XCTAssertFalse(texts(runtime).contains("Login.New.Register.Footer"))
    }

    func testReturnKeySubmitsSignup() throws {
        let runtime = try makeRuntime(state())
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("first"), .bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:first"])

        try type(runtime, "first", "Ann")
        try type(runtime, "last", "Lee")
        XCTAssertTrue(runtime.handle("fieldKey", [.string("return"), .string("last"), .bool(false)]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["shake:first", "submit:Ann|Lee|"])
    }
}
