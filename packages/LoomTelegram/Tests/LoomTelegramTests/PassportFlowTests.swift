import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-073):
// - main: info button shows the SecureId.Info alert, "More" opens the passport FAQ
// - main: settings mode lists identity/address/phone/email saved fields, a tap opens the field editor
// - main: "Delete Telegram Passport" confirms, deletes every value, then navigates back
// - main: password check, empty password shakes, Enter in the field submits
// - main: secret mismatch offers "Delete All Values" which resets the 2FA password
// - main: forgot password confirms then requests the recovery code; without a recovery email shows SecureId.forgotPassword.NoEmail
// - main: no password shows the create password intro which pushes the create password form
// - main: a pending recovery email shows the code field; the right bar turns into Done; a full-length code auto-submits; an empty code shakes; a server error shakes and shows its text
// - main: the "abortVerification" link cancels the pending email
// - main: request mode lists requested fields, a tap opens the editor for that field
// - main: Accept with missing fields marks empty errors and reveals the first invalid field
// - main: Accept grants access (grantSecureIdAccess); an error shows an alert; success runs the bot callback and closes the window
// - main: the privacy policy link opens the bot terms url
// - main: leaving a request sends the cancel callback to the bot (didCancel)
// - main: a request window has the dismiss X (meta backIcon from the library); back confirms SecureId.Confirm.Cancel with Alert.Confirm.Stop, then sends the cancel callback and closes; outside a request back just leaves
// - main: a stored temporary password is verified on open and reset when it no longer works (host)
// - create password: empty password/repeat shake, a mismatch shakes the repeat, an empty email asks to skip, an invalid email shakes, a valid email creates the password and goes back
// - recover password: an empty code shakes, data loss is confirmed, checkPasswordRecoveryCode runs, failure shakes, success goes back, the "unavailable" link shows TwoStepAuth.RecoveryFailed
// - email: "use the same email" saves the account email, an invalid new email shakes, a valid email prepares verification, a failed prepare shakes
// - email: the code commits at full length or on Done, a failed commit shakes, success saves the email and goes back, the saved email prefills the field, leaving clears the pending verification
// - phone: "use the same number" saves the account phone, Done and Return in the number field read the typed number from the phone fields, the country row opens the country menu, and an empty number shakes the whole card
// - phone: submit saves the phone or falls back to phone verification (the host pushes the code screen, no done)
// - phone confirm: an empty code shakes, a full-length code commits, a failed commit shakes, success goes back to the number screen (one pop)
// - address: street, country, city and postcode required, postcode latin-only with an error, scans required, uploading files block saving
// - address: country picker, scan/translation upload, gallery, remove document, save, server failure ids shake, delete with and without the "delete address too" option, leaving clears the draft
// - identity: names, gender, birthday, citizenship, residence required; native names required when shown; identifier, front side and reverse side required for documents
// - identity: latin-only names and identifier with an error, date fields clamp and move focus, gender/country pickers, residence updates the native name section
// - identity: the front side upload runs MRZ and fills the form, removing the front side asks first, save, delete with option, leaving clears the draft
// - address/identity: going back with unsaved changes asks SecureId.DiscardChanges (header, text, Alert.Confirm.Discard), without changes it leaves at once (legacy compared only some identity fields; every field counts here)
// - address/identity: editing a field clears its server error for good (legacy removeErrors)

final class PassportFlowTests: XCTestCase {
    private func source(_ name: String) throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("PassportUI/Sources/PassportUI/Loom/\(name).loom"), encoding: .utf8)
    }

    private func makeLibraries(calls: UnsafeMutablePointer<[String]>) -> LoomLibraries {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("passport.isValidEmail") { args in
            let s = args.first?.text ?? ""
            return .bool(s.contains("@") && s.contains("."))
        }
        libraries.implement("passport.filterLatin") { args in
            let s = args.first?.text ?? ""
            let allowNum = args.count > 1 && args[1].isTruthy
            let allowed = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz" + (allowNum ? "0987654321-" : "")
            let filtered = s.trimmingCharacters(in: CharacterSet(charactersIn: allowed).inverted)
            return .record(["text": .string(filtered), "invalid": .bool(filtered != s)])
        }
        libraries.implement("passport.clampDate") { args in
            let d = String((args.count > 0 ? args[0].text : "").filter(\.isNumber).prefix(2))
            let m = String((args.count > 1 ? args[1].text : "").filter(\.isNumber).prefix(2))
            let y = String((args.count > 2 ? args[2].text : "").filter(\.isNumber).prefix(4))
            let valid = !d.isEmpty && !m.isEmpty && y.count == 4
            return .record(["day": .string(d), "month": .string(m), "year": .string(y), "valid": .bool(valid)])
        }
        libraries.implementAction("ui.shake") { args, _ in calls.pointee.append("shake \(args.first?.text ?? "")") }
        libraries.implementAction("ui.shakeWhole") { args, _ in calls.pointee.append("shakeWhole \(args.first?.text ?? "")") }
        libraries.implementAction("ui.focus") { args, _ in calls.pointee.append("focus \(args.first?.text ?? "")") }
        libraries.implementAction("ui.done") { _, _ in calls.pointee.append("done") }
        libraries.implementAction("ui.info") { args, _ in calls.pointee.append("info \(args.first?.text ?? "")") }
        libraries.implementAction("ui.reveal") { args, _ in calls.pointee.append("reveal \(args.first?.text ?? "")") }
        libraries.implementAction("ui.confirm") { args, call in
            calls.pointee.append("confirm \(args.first?.text ?? "")")
            call.send(args[0].text, [])
        }
        libraries.implementAction("ui.confirmOption") { args, call in
            calls.pointee.append("confirmOption \(args.first?.text ?? "")")
            XCTAssertEqual(args.last, .bool(true))
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("ui.choose") { args, call in
            calls.pointee.append("choose \(args.first?.text ?? "")")
            call.send(args[0].text, [.int(1)])
        }
        libraries.implementAction("navigate.faq") { _, _ in calls.pointee.append("faq") }
        libraries.implementAction("navigate.back") { _, _ in calls.pointee.append("back") }
        libraries.implementAction("ui.pass") { _, _ in calls.pointee.append("pass") }
        return libraries
    }

    private func drain(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = runtime.flush()
    }

    private func compileAndRun(_ name: String, libraries: LoomLibraries, initialState: [String: Value] = [:]) throws -> LoomRuntime {
        let doc = try Document(data: LoomCompiler.compile(try source(name), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        for (k, v) in initialState {
            runtime.set(k, v)
        }
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
        drain(runtime)
    }

    private func send(_ runtime: LoomRuntime, _ event: String, _ args: [Value] = []) {
        _ = runtime.handle(event, args)
        _ = runtime.flush()
        drain(runtime)
    }

    private func mainRecord(mode: String, isRequest: Bool = false, hasRecoveryEmail: Bool = false, hasPendingEmail: Bool = false, passwordError: String = "", temporaryPasswordMismatch: Bool = false, hasValues: Bool = false, pendingCodeLength: Int = 0, canAuthorize: Bool = false, firstInvalidId: String = "", savedFields: [Value] = [], fields: [Value] = []) -> Value {
        .record([
            "ready": .bool(true),
            "mode": .string(mode),
            "isRequest": .bool(isRequest),
            "hasRecoveryEmail": .bool(hasRecoveryEmail),
            "hasPendingEmail": .bool(hasPendingEmail),
            "temporaryPasswordMismatch": .bool(temporaryPasswordMismatch),
            "hasValues": .bool(hasValues),
            "botName": .string("TestBot"),
            "botAvatar": .string("peer:1"),
            "passwordError": .string(passwordError),
            "pendingPattern": .string("a***@b.com"),
            "pendingCodeLength": .int(pendingCodeLength),
            "emailCodeError": .string(""),
            "policyText": .string("Policy"),
            "termsUrl": .string("https://example.com/privacy"),
            "canAuthorize": .bool(canAuthorize),
            "firstInvalidId": .string(firstInvalidId),
            "savedFields": .list(savedFields),
            "fields": .list(fields),
        ])
    }

    func testUserTrustRejected() throws {
        let libraries = LoomTelegramLibraries.registry()
        for name in ["passport.main", "passport.create_password", "passport.recover_password", "passport.email", "passport.phone", "passport.phone_confirm", "passport.address", "passport.identity"] {
            XCTAssertThrowsError(try LoomCompiler.compile(try source(name), prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), name)
        }
    }

    func testMainSettingsAndDeleteAndInfo() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        let saved: [Value] = [
            .record(["id": .string("personalDetails"), "title": .string("Identity"), "desc": .string("Passport"), "icon": .string("passportIcon:identity")]),
            .record(["id": .string("email"), "title": .string("Email"), "desc": .string("a@b.com"), "icon": .string("passportIcon:email")]),
        ]
        libraries.implementSource("passport.state") { _, _, update in
            update(self.mainRecord(mode: "settings", hasValues: true, savedFields: saved))
            return {}
        }
        libraries.implementAction("passport.openField") { args, _ in calls.append("openField \(args[0].text)") }
        libraries.implementAction("passport.deletePassport") { args, call in
            calls.append("deletePassport")
            call.send(args[0].text, [.bool(true)])
        }
        let runtime = try compileAndRun("passport.main", libraries: libraries)
        send(runtime, "appear")
        XCTAssertEqual(runtime.value(of: "rightBar"), .list([
            .record(["id": .string("info"), "image": .string("icon.passportInfo"), "label": .string("SecureId.Info.Title")]),
        ]))
        try tap(runtime, "personalDetails")
        try tap(runtime, "deletePassport")
        send(runtime, "barButton", [.string("info")])
        XCTAssertEqual(calls, ["openField personalDetails", "confirm deletePassportConfirmed", "deletePassport", "done", "choose infoChosen", "faq"])
    }

    func testMainPasswordForgotAndMismatch() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        libraries.implementSource("passport.state") { _, _, update in
            pushState = update
            update(self.mainRecord(mode: "password", hasRecoveryEmail: true))
            return {}
        }
        var nextCheckResult = "invalid"
        libraries.implementAction("passport.checkPassword") { args, call in
            calls.append("check")
            if nextCheckResult == "invalid" {
                pushState?(self.mainRecord(mode: "password", hasRecoveryEmail: true))
            }
            call.send(args[0].text, [.string(nextCheckResult)])
        }
        libraries.implementAction("passport.resetSecretMismatch") { args, _ in
            XCTAssertEqual(args, [])
            calls.append("reset")
        }
        libraries.implementAction("passport.requestRecoveryCode") { args, call in
            calls.append("requestRecovery")
            call.send(args[0].text, [.bool(true)])
        }
        let runtime = try compileAndRun("passport.main", libraries: libraries)
        try tap(runtime, "submitPassword")
        let field = try XCTUnwrap(element(runtime, "password"))
        XCTAssertEqual(field.style.secretField, "passport.password")
        XCTAssertNil(field.style.binding)
        XCTAssertFalse(runtime.document.state.contains { $0.name == "pwd" })
        send(runtime, "input", [.string("password"), .int(5)])
        try tap(runtime, "submitPassword")
        XCTAssertTrue(texts(runtime).contains("SecureId.InsertPassword.Settings.Description"))
        XCTAssertFalse(texts(runtime).contains("Invalid password"))
        nextCheckResult = "secretMismatch"
        send(runtime, "input", [.string("password"), .int(3)])
        try tap(runtime, "submitPassword")
        nextCheckResult = "ok"
        send(runtime, "input", [.string("password"), .int(4)])
        try tap(runtime, "submitPassword")
        try tap(runtime, "forgotPassword")
        pushState?(mainRecord(mode: "password", hasRecoveryEmail: false))
        _ = runtime.flush()
        try tap(runtime, "forgotPassword")
        XCTAssertEqual(runtime.value(of: "pwdLength"), .int(0))
        pushState?(mainRecord(mode: "password", isRequest: true, passwordError: "Invalid password"))
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("Invalid password"))
        XCTAssertEqual(calls, [
            "shake password",
            "check", "shake password",
            "check", "choose mismatchChosen", "reset",
            "check",
            "confirm forgotConfirmed", "requestRecovery",
            "info SecureId.forgotPassword.NoEmail",
        ])
    }

    func testTemporaryPasswordMismatchAndEmptySettings() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        libraries.implementSource("passport.state") { _, _, update in
            pushState = update
            update(self.mainRecord(mode: "loading"))
            return {}
        }
        libraries.implementAction("passport.resetSecretMismatch") { args, _ in
            XCTAssertEqual(args, [])
            calls.append("resetTemporaryPassword")
        }
        let runtime = try compileAndRun("passport.main", libraries: libraries)
        pushState?(mainRecord(mode: "password", temporaryPasswordMismatch: true))
        drain(runtime)
        pushState?(mainRecord(mode: "password", hasRecoveryEmail: true, temporaryPasswordMismatch: true))
        drain(runtime)
        XCTAssertEqual(calls, ["choose mismatchChosen", "resetTemporaryPassword"])

        pushState?(mainRecord(mode: "empty"))
        _ = runtime.flush()
        XCTAssertNil(element(runtime, "password"))
        XCTAssertNil(element(runtime, "createPassword"))
        var showsSpinner = false
        runtime.root.forEachDescendant { if $0.kind == .spinner { showsSpinner = true } }
        XCTAssertFalse(showsSpinner)
    }

    func testMainCreatePasswordAndEmailCode() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        libraries.implementSource("passport.state") { _, _, update in
            pushState = update
            update(self.mainRecord(mode: "createPassword", isRequest: true))
            return {}
        }
        libraries.implementAction("passport.openCreatePassword") { _, _ in calls.append("openCreate") }
        libraries.implementAction("passport.confirmEmailCode") { args, call in
            calls.append("confirmEmail")
            call.send(args[0].text, [.string("")])
        }
        libraries.implementAction("passport.abortVerification") { _, _ in calls.append("abort") }
        let runtime = try compileAndRun("passport.main", libraries: libraries)
        try tap(runtime, "createPassword")
        let doneBar = Value.list([.record(["id": .string("confirmEmail"), "title": .string("Navigation.Done")])])
        pushState?(mainRecord(mode: "password", hasPendingEmail: true))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "rightBar"), doneBar)
        XCTAssertNotNil(element(runtime, "password"))
        send(runtime, "barButton", [.string("confirmEmail")])
        pushState?(mainRecord(mode: "emailCode", hasPendingEmail: true, pendingCodeLength: 6))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "rightBar"), doneBar)
        send(runtime, "barButton", [.string("confirmEmail")])
        let code = try XCTUnwrap(element(runtime, "emailCode"))
        XCTAssertEqual(code.style.secretField, "passport.emailCode")
        XCTAssertNil(code.style.binding)
        send(runtime, "input", [.string("emailCode"), .int(6)])
        send(runtime, "link", [.string("abortVerification")])
        XCTAssertEqual(runtime.value(of: "emailCodeLength"), .int(0))
        XCTAssertEqual(calls, ["openCreate", "shake emailCode", "confirmEmail", "abort"])
    }

    func testMainRequestAuthorizeAndCancel() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        let fields: [Value] = [
            .record(["id": .string("req_0"), "title": .string("Email"), "desc": .string("Add"), "filled": .bool(false), "isError": .bool(false)]),
        ]
        libraries.implementSource("passport.state") { _, _, update in
            pushState = update
            update(self.mainRecord(mode: "request", isRequest: true, canAuthorize: false, firstInvalidId: "req_0", fields: fields))
            return {}
        }
        libraries.implementAction("passport.openField") { args, _ in calls.append("openField \(args[0].text)") }
        libraries.implementAction("passport.markEmptyErrors") { _, _ in calls.append("markEmpty") }
        libraries.implementAction("passport.authorize") { args, call in
            calls.append("authorize")
            call.send(args[0].text, [.string("")])
        }
        libraries.implementAction("passport.openPrivacy") { _, _ in calls.append("privacy") }
        libraries.implementAction("passport.didCancel") { _, _ in calls.append("didCancel") }
        let runtime = try compileAndRun("passport.main", libraries: libraries)
        try tap(runtime, "req_0")
        try tap(runtime, "authorize")
        send(runtime, "link", [.string("_applyPolicy_")])
        pushState?(mainRecord(mode: "request", isRequest: true, canAuthorize: true, fields: fields))
        _ = runtime.flush()
        try tap(runtime, "authorize")
        send(runtime, "removed")
        XCTAssertEqual(calls, ["openField req_0", "markEmpty", "reveal req_0", "privacy", "authorize", "didCancel"])
    }

    func testCreatePasswordAndRecoverPasswordFlows() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var typed = (password: "", repeated: "")
        libraries.implementAction("passport.checkNewPassword") { args, call in
            call.send(args[0].text, [.bool(typed.password.isEmpty), .bool(typed.repeated.isEmpty), .bool(!typed.password.isEmpty && !typed.repeated.isEmpty && typed.password != typed.repeated)])
        }
        libraries.implementAction("passport.createPassword") { args, _ in
            calls.append("create \(args[0].text)/\(args[1].text)")
        }
        libraries.implementAction("passport.recoverPassword") { args, call in
            calls.append("recover \(args[1].text)")
            call.send(args[0].text, [.bool(true)])
        }

        let createRt = try compileAndRun("passport.create_password", libraries: libraries)
        let newPassword = try XCTUnwrap(element(createRt, "password"))
        let repeatPassword = try XCTUnwrap(element(createRt, "repassword"))
        XCTAssertEqual(newPassword.style.secretField, "passport.newPassword")
        XCTAssertEqual(repeatPassword.style.secretField, "passport.repeatPassword")
        XCTAssertNil(newPassword.style.binding)
        XCTAssertNil(repeatPassword.style.binding)
        XCTAssertFalse(createRt.document.state.contains { $0.name == "password" || $0.name == "repassword" })
        send(createRt, "done")
        typed = ("pw1", "pw2")
        send(createRt, "done")
        typed = ("pw1", "pw1")
        createRt.set("hint", .string("myhint"))
        send(createRt, "done")
        createRt.set("email", .string("bad"))
        send(createRt, "done")
        createRt.set("email", .string("ok@test.com"))
        send(createRt, "done")

        let recoverRt = try compileAndRun("passport.recover_password", libraries: libraries, initialState: ["pattern": .string("a***@b.com")])
        send(recoverRt, "done")
        send(recoverRt, "input", [.string("code"), .string("1a2b3456")])
        send(recoverRt, "done")
        send(recoverRt, "link", [.string("help")])

        XCTAssertEqual(calls, [
            "shake password", "shake repassword",
            "shake repassword",
            "confirm skipEmailConfirmed", "create myhint/", "done",
            "shake email",
            "create myhint/ok@test.com", "done",
            "shake code",
            "confirm recoverConfirmed", "recover 123456", "done",
            "info TwoStepAuth.RecoveryFailed",
        ])
    }

    func testEmailAndPhoneFlows() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushEmail: ((Value) -> Void)?
        libraries.implementSource("passport.emailState") { _, _, update in
            pushEmail = update
            update(.record(["ready": .bool(true), "defaultEmail": .string("def@a.com"), "savedEmail": .string(""), "pendingEmail": .string(""), "codeLength": .int(0)]))
            return {}
        }
        libraries.implementAction("passport.saveDefaultEmail") { args, call in
            calls.append("saveDefaultEmail \(args[1].text)")
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("passport.prepareEmail") { args, call in
            calls.append("prepareEmail \(args[1].text)")
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("passport.commitEmail") { args, call in
            calls.append("commitEmail \(args[1].text)")
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("passport.clearEmailIntermediate") { _, _ in calls.append("clearEmail") }

        let emailRt = try compileAndRun("passport.email", libraries: libraries)
        try tap(emailRt, "useDefault")
        send(emailRt, "done")
        emailRt.set("email", .string("new@a.com"))
        send(emailRt, "done")
        pushEmail?(.record(["ready": .bool(true), "defaultEmail": .string("def@a.com"), "savedEmail": .string(""), "pendingEmail": .string("new@a.com"), "codeLength": .int(6)]))
        _ = emailRt.flush()
        send(emailRt, "input", [.string("emailCode"), .string("123456")])
        send(emailRt, "removed")

        libraries.implementSource("passport.phoneState") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "defaultPhone": .string("+15551234567"),
                "defaultPhoneFormatted": .string("+1 555 123 4567"),
                "separatorHeight": .double(0.5), "countryName": .null, "countryMenu": .list([]), "codeWidth": .double(16), "typed": .bool(false),
            ]))
            return {}
        }
        libraries.implementAction("passport.readPhone") { args, call in
            calls.append("readPhone")
            call.send(args[0].text, [.string("")])
        }
        libraries.implementAction("passport.submitPhone") { args, call in
            calls.append("submitPhone \(args[1].text)")
            call.send(args[0].text, [.string("saved")])
        }
        libraries.implementAction("passport.commitPhone") { args, call in
            calls.append("commitPhone \(args[1].text)")
            call.send(args[0].text, [.bool(true)])
        }
        let phoneRt = try compileAndRun("passport.phone", libraries: libraries)
        send(phoneRt, "barButton", [.string("done")])
        try tap(phoneRt, "useDefault")
        send(phoneRt, "phoneInput", [.string("+447700 900077")])

        let confirmRt = try compileAndRun("passport.phone_confirm", libraries: libraries, initialState: ["phoneFormatted": .string("+44 7700 900077"), "codeLength": .int(6)])
        send(confirmRt, "done")
        send(confirmRt, "input", [.string("phoneCode"), .string("654321")])

        XCTAssertEqual(calls, [
            "saveDefaultEmail def@a.com", "done",
            "shake emailNew",
            "prepareEmail new@a.com",
            "commitEmail 123456", "done",
            "clearEmail",
            "readPhone", "shakeWhole phoneCard",
            "submitPhone +15551234567", "done",
            "submitPhone +447700 900077", "done",
            "shake phoneCode",
            "commitPhone 654321", "done",
        ])
    }

    func testAddressFlow() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        let doc: Value = .record(["id": .string("doc_r_1"), "thumb": .string("media:passport_doc_r_1"), "header": .string("Scan 1"), "status": .string("Today"), "isError": .bool(false), "uploading": .bool(false), "progress": .double(1)])
        func addressRecord(files: [Value]) -> Value {
            .record([
                "ready": .bool(true), "hasMainField": .bool(true), "hasRelative": .bool(true), "hasTranslation": .bool(true),
                "canDelete": .bool(true), "deleteTitle": .string("Delete"), "deleteConfirm": .string("Sure?"), "deleteOption": .string("Delete Address"),
                "street1": .string(""), "street2": .string(""), "city": .string(""), "region": .string(""), "countryCode": .string(""), "countryName": .string(""), "postcode": .string(""),
                "errors": .record([:]), "files": .list(files), "translations": .list([]), "canAddFile": .bool(true), "canAddTranslation": .bool(true),
            ])
        }
        libraries.implementSource("passport.addressState") { _, _, update in
            pushState = update
            update(addressRecord(files: []))
            return {}
        }
        libraries.implementAction("passport.pickCountry") { args, call in
            calls.append("pickCountry")
            call.send(args[0].text, [.string("US"), .string("United States")])
        }
        libraries.implementAction("passport.uploadDocuments") { args, _ in calls.append("upload \(args[0].text)") }
        libraries.implementAction("passport.openGallery") { args, _ in calls.append("gallery \(args[0].text)") }
        libraries.implementAction("passport.removeDocument") { args, _ in calls.append("remove \(args[0].text) \(args[1].text)") }
        libraries.implementAction("passport.saveAddress") { args, call in
            let rec: LoomRecord
            if case let .record(r) = args[1] { rec = r } else { rec = [:] }
            calls.append("saveAddress \(rec["street1"]?.text ?? "")/\(rec["countryCode"]?.text ?? "")")
            call.send(args[0].text, [.bool(true), .list([])])
        }
        libraries.implementAction("passport.deleteAddress") { args, call in
            calls.append("deleteAddress \(args[1].isTruthy)")
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("passport.clearAddressIntermediate") { _, _ in calls.append("clearAddress") }

        let runtime = try compileAndRun("passport.address", libraries: libraries)
        send(runtime, "done")
        send(runtime, "input", [.string("postcode"), .string("10001!")])
        XCTAssertEqual(runtime.value(of: "postcode")?.text, "10001")
        XCTAssertEqual(runtime.value(of: "postcodeLatinError")?.isTruthy, true)
        try tap(runtime, "country")
        try tap(runtime, "uploadScan")
        try tap(runtime, "uploadTranslation")
        pushState?(addressRecord(files: [doc]))
        _ = runtime.flush()
        try tap(runtime, "doc_r_1")
        try tap(runtime, "delete_doc_r_1")
        runtime.set("street1", .string("Main St"))
        runtime.set("city", .string("NYC"))
        send(runtime, "done")
        try tap(runtime, "delete")
        send(runtime, "removed")

        XCTAssertEqual(calls, [
            "shake street1", "shake country", "shake city", "shake postcode", "shake uploadScan",
            "pickCountry",
            "upload file", "upload translation",
            "gallery doc_r_1", "remove file doc_r_1",
            "saveAddress Main St/US", "done",
            "confirmOption deleteConfirmed", "deleteAddress true", "done",
            "clearAddress",
        ])
    }

    func testIdentityFlow() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        let frontDoc: Value = .record(["id": .string("doc_r_10"), "thumb": .string("media:passport_doc_r_10"), "header": .string("Main"), "status": .string("Today"), "isError": .bool(false), "uploading": .bool(false), "progress": .double(1)])
        let backDoc: Value = .record(["id": .string("doc_r_11"), "thumb": .string("media:passport_doc_r_11"), "header": .string("Back"), "status": .string("Today"), "isError": .bool(false), "uploading": .bool(false), "progress": .double(1)])
        func identityRecord(mrzVersion: Int, firstName: String = "", front: Value = .null, back: Value = .null) -> Value {
            .record([
                "ready": .bool(true), "mrzVersion": .int(mrzVersion),
                "hasPrimary": .bool(true), "hasRelative": .bool(true), "hasBackside": .bool(true), "hasSelfie": .bool(true), "hasTranslation": .bool(true), "isMainNotFront": .bool(false),
                "idTitle": .string("ID"), "idPlaceholder": .string("Number"), "frontUploadDesc": .string("Front"), "backUploadDesc": .string("Back"), "frontUploadIcon": .string("icon.passportIdCard"),
                "showNativeName": .bool(true), "nativeTitle": .string("Native"), "nativeDesc": .string("Desc"),
                "canDelete": .bool(true), "deleteTitle": .string("Delete"), "deleteConfirm": .string("Sure?"), "deleteOption": .string("Delete Personal"),
                "firstName": .string(firstName), "middleName": .string(""), "lastName": .string(""),
                "firstNameNative": .string(""), "middleNameNative": .string(""), "lastNameNative": .string(""),
                "gender": .string(""), "genderLabel": .string(""),
                "birthDay": .string(""), "birthMonth": .string(""), "birthYear": .string(""),
                "citizenship": .string(""), "citizenshipName": .string(""),
                "residence": .string(""), "residenceName": .string(""),
                "identifier": .string(""), "expiryDay": .string(""), "expiryMonth": .string(""), "expiryYear": .string(""),
                "errors": .record([:]), "frontDoc": front, "backDoc": back, "selfieDoc": .null, "translations": .list([]), "canAddTranslation": .bool(true),
            ])
        }
        libraries.implementSource("passport.identityState") { _, _, update in
            pushState = update
            update(identityRecord(mrzVersion: 0))
            return {}
        }
        libraries.implementAction("passport.pickGender") { args, call in
            calls.append("pickGender")
            call.send(args[0].text, [.string("female"), .string("Female")])
        }
        libraries.implementAction("passport.pickCountry") { args, call in
            calls.append("pickCountry \(args[0].text)")
            call.send(args[0].text, [.string("DE"), .string("Germany")])
        }
        libraries.implementAction("passport.setResidence") { args, _ in calls.append("setResidence \(args[0].text)") }
        libraries.implementAction("passport.uploadDocuments") { args, _ in calls.append("upload \(args[0].text)") }
        libraries.implementAction("passport.removeDocument") { args, _ in calls.append("remove \(args[0].text) \(args[1].text)") }
        libraries.implementAction("passport.openGallery") { args, _ in calls.append("gallery \(args[0].text)") }
        libraries.implementAction("passport.saveIdentity") { args, call in
            let rec: LoomRecord
            if case let .record(r) = args[1] { rec = r } else { rec = [:] }
            calls.append("saveIdentity \(rec["firstName"]?.text ?? "")/\(rec["residence"]?.text ?? "")")
            call.send(args[0].text, [.bool(true), .list([])])
        }
        libraries.implementAction("passport.deleteIdentity") { args, call in
            calls.append("deleteIdentity \(args[1].isTruthy)")
            call.send(args[0].text, [.bool(true)])
        }
        libraries.implementAction("passport.clearIdentityIntermediate") { _, _ in calls.append("clearIdentity") }

        let runtime = try compileAndRun("passport.identity", libraries: libraries)
        send(runtime, "done")
        try tap(runtime, "gender")
        try tap(runtime, "citizenship")
        try tap(runtime, "residence")
        try tap(runtime, "uploadFront")
        pushState?(identityRecord(mrzVersion: 1, firstName: "Anna", front: frontDoc, back: backDoc))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "firstName")?.text, "Anna")
        try tap(runtime, "delete_doc_r_10")
        runtime.set("firstName", .string("Anna"))
        runtime.set("lastName", .string("Smith"))
        runtime.set("firstNameNative", .string("Анна"))
        runtime.set("lastNameNative", .string("Смит"))
        runtime.set("gender", .string("female"))
        runtime.set("citizenship", .string("DE"))
        runtime.set("residence", .string("DE"))
        runtime.set("birthDay", .string("15"))
        send(runtime, "input", [.string("birthDay"), .string("15")])
        runtime.set("birthMonth", .string("06"))
        runtime.set("birthYear", .string("1990"))
        runtime.set("identifier", .string("P12345"))
        send(runtime, "done")
        try tap(runtime, "delete")
        send(runtime, "removed")

        XCTAssertEqual(calls, [
            "shake firstName", "shake lastName", "shake citizenship", "shake residence", "shake gender", "shake birthDay",
            "shake firstNameNative", "shake lastNameNative", "shake identifier", "shake uploadFront", "shake uploadBack",
            "pickGender",
            "pickCountry citizenshipPicked",
            "pickCountry residencePicked", "setResidence DE",
            "upload front",
            "confirm removeFrontConfirmed", "remove front doc_r_10",
            "focus birthMonth",
            "saveIdentity Anna/DE", "done",
            "confirmOption deleteConfirmed", "deleteIdentity true", "done",
            "clearIdentity",
        ])
    }

    func testMainErrorPaths() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        libraries.implementSource("passport.state") { _, _, update in
            pushState = update
            update(self.mainRecord(mode: "password", hasRecoveryEmail: true))
            return {}
        }
        libraries.implementAction("passport.checkPassword") { args, call in
            calls.append("check")
            call.send(args[0].text, [.string("generic")])
        }
        libraries.implementAction("passport.confirmEmailCode") { args, call in
            calls.append("confirmEmail")
            call.send(args[0].text, [.string("Invalid code")])
        }
        libraries.implementAction("passport.authorize") { args, call in
            calls.append("authorize")
            call.send(args[0].text, [.string("SERVER_ERROR")])
        }
        let runtime = try compileAndRun("passport.main", libraries: libraries)
        send(runtime, "input", [.string("password"), .int(2)])
        send(runtime, "submit", [.string("password")])
        pushState?(mainRecord(mode: "emailCode", pendingCodeLength: 6))
        _ = runtime.flush()
        send(runtime, "input", [.string("emailCode"), .int(2)])
        send(runtime, "submit", [.string("emailCode")])
        XCTAssertEqual(runtime.value(of: "emailCodeLength"), .int(2))
        pushState?(mainRecord(mode: "request", isRequest: true, canAuthorize: true))
        _ = runtime.flush()
        try tap(runtime, "authorize")
        XCTAssertEqual(calls, [
            "check", "shake password",
            "confirmEmail", "shake emailCode",
            "authorize", "info SERVER_ERROR",
        ])
    }

    func testEmailPhoneAndRecoverErrorPaths() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushEmail: ((Value) -> Void)?
        libraries.implementSource("passport.emailState") { _, _, update in
            pushEmail = update
            update(.record(["ready": .bool(false), "defaultEmail": .string(""), "savedEmail": .string(""), "pendingEmail": .string(""), "codeLength": .int(0)]))
            return {}
        }
        libraries.implementAction("passport.prepareEmail") { args, call in
            calls.append("prepareEmail \(args[1].text)")
            call.send(args[0].text, [.bool(false)])
        }
        libraries.implementAction("passport.commitEmail") { args, call in
            calls.append("commitEmail \(args[1].text)")
            call.send(args[0].text, [.bool(false)])
        }
        let emailRt = try compileAndRun("passport.email", libraries: libraries)
        pushEmail?(.record(["ready": .bool(true), "defaultEmail": .string("def@a.com"), "savedEmail": .string("saved@a.com"), "pendingEmail": .string(""), "codeLength": .int(0)]))
        _ = emailRt.flush()
        XCTAssertEqual(emailRt.value(of: "email")?.text, "saved@a.com")
        send(emailRt, "done")
        pushEmail?(.record(["ready": .bool(true), "defaultEmail": .string("def@a.com"), "savedEmail": .string("saved@a.com"), "pendingEmail": .string("saved@a.com"), "codeLength": .int(6)]))
        _ = emailRt.flush()
        send(emailRt, "input", [.string("emailCode"), .string("12")])
        send(emailRt, "done")

        libraries.implementSource("passport.phoneState") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "defaultPhone": .string(""),
                "defaultPhoneFormatted": .string(""),
                "separatorHeight": .double(0.5), "countryName": .null, "countryMenu": .list([]), "codeWidth": .double(16), "typed": .bool(false),
            ]))
            return {}
        }
        libraries.implementAction("passport.submitPhone") { args, call in
            calls.append("submitPhone \(args[1].text)")
            call.send(args[0].text, [.string("confirm")])
        }
        libraries.implementAction("passport.commitPhone") { args, call in
            calls.append("commitPhone \(args[1].text)")
            call.send(args[0].text, [.bool(false)])
        }
        let phoneRt = try compileAndRun("passport.phone", libraries: libraries)
        send(phoneRt, "phoneInput", [.string("+447700 900077")])

        let confirmRt = try compileAndRun("passport.phone_confirm", libraries: libraries, initialState: ["phoneFormatted": .string("+44 7700 900077"), "codeLength": .int(5)])
        send(confirmRt, "input", [.string("phoneCode"), .string("12345")])

        libraries.implementAction("passport.recoverPassword") { args, call in
            calls.append("recover \(args[1].text)")
            call.send(args[0].text, [.bool(false)])
        }
        let recoverRt = try compileAndRun("passport.recover_password", libraries: libraries, initialState: ["pattern": .string("a***@b.com")])
        send(recoverRt, "input", [.string("code"), .string("111111")])
        send(recoverRt, "done")

        XCTAssertEqual(calls, [
            "prepareEmail saved@a.com", "shake emailNew",
            "commitEmail 12", "shake emailCode",
            "submitPhone +447700 900077",
            "commitPhone 12345", "shake phoneCode",
            "confirm recoverConfirmed", "recover 111111", "shake code",
        ])
    }

    func testAddressUploadingFailureAndSingleDelete() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        let uploading: Value = .record(["id": .string("doc_l_1"), "thumb": .string("media:passport_doc_l_1"), "header": .string("Scan 1"), "status": .string("50%"), "isError": .bool(false), "uploading": .bool(true), "progress": .double(0.5)])
        let uploaded: Value = .record(["id": .string("doc_r_2"), "thumb": .string("media:passport_doc_r_2"), "header": .string("Scan 1"), "status": .string("Today"), "isError": .bool(false), "uploading": .bool(false), "progress": .double(1)])
        func addressRecord(files: [Value]) -> Value {
            .record([
                "ready": .bool(true), "hasMainField": .bool(true), "hasRelative": .bool(true), "hasTranslation": .bool(false),
                "canDelete": .bool(true), "deleteTitle": .string("Delete"), "deleteConfirm": .string("Sure?"), "deleteOption": .string(""),
                "street1": .string("Main St"), "street2": .string(""), "city": .string("NYC"), "region": .string(""), "countryCode": .string("US"), "countryName": .string("United States"), "postcode": .string("10001"),
                "errors": .record([:]), "files": .list(files), "translations": .list([]), "canAddFile": .bool(true), "canAddTranslation": .bool(true),
            ])
        }
        libraries.implementSource("passport.addressState") { _, _, update in
            pushState = update
            update(addressRecord(files: [uploading]))
            return {}
        }
        libraries.implementAction("passport.saveAddress") { args, call in
            calls.append("saveAddress")
            call.send(args[0].text, [.bool(false), .list([.string("street1"), .string("doc_r_2")])])
        }
        libraries.implementAction("passport.deleteAddress") { args, call in
            calls.append("deleteAddress \(args[1].isTruthy)")
            call.send(args[0].text, [.bool(true)])
        }
        let runtime = try compileAndRun("passport.address", libraries: libraries)
        runtime.set("street1", .string("Main St"))
        runtime.set("city", .string("NYC"))
        runtime.set("countryCode", .string("US"))
        runtime.set("postcode", .string("10001"))
        send(runtime, "done")
        pushState?(addressRecord(files: [uploaded]))
        _ = runtime.flush()
        send(runtime, "done")
        try tap(runtime, "delete")
        XCTAssertEqual(calls, [
            "shake doc_l_1",
            "saveAddress", "shake street1", "shake doc_r_2",
            "confirm deleteConfirmedSingle", "deleteAddress false", "done",
        ])
    }

    func testPlainAddressDeleteUsesTheCheckbox() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        libraries.implementSource("passport.addressState") { _, _, update in
            update(.record([
                "ready": .bool(true), "hasMainField": .bool(true), "hasRelative": .bool(false),
                "canDelete": .bool(true), "deleteOption": .string("Delete address"),
            ]))
            return {}
        }
        libraries.implementAction("ui.confirmOption") { args, call in
            XCTAssertEqual(args.last, .bool(true))
            call.send(args[0].text, [.bool(false)])
        }
        libraries.implementAction("passport.deleteAddress") { args, _ in
            calls.append("deleteAddress \(args[1].isTruthy)")
        }
        let runtime = try compileAndRun("passport.address", libraries: libraries)
        try tap(runtime, "delete")
        XCTAssertEqual(calls, ["deleteAddress false"])
    }

    func testIdentityLatinFilterAndDateFocus() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        libraries.implementSource("passport.identityState") { _, _, update in
            update(.record([
                "ready": .bool(true), "mrzVersion": .int(0),
                "hasPrimary": .bool(true), "hasRelative": .bool(true), "hasBackside": .bool(false), "hasSelfie": .bool(false), "hasTranslation": .bool(false), "isMainNotFront": .bool(true),
                "idTitle": .string("ID"), "idPlaceholder": .string("Number"), "frontUploadDesc": .string("Front"), "backUploadDesc": .string(""), "frontUploadIcon": .string("icon.passportPassport"),
                "showNativeName": .bool(false), "nativeTitle": .string(""), "nativeDesc": .string(""),
                "canDelete": .bool(false), "deleteTitle": .string(""), "deleteConfirm": .string(""), "deleteOption": .string(""),
                "firstName": .string(""), "middleName": .string(""), "lastName": .string(""),
                "firstNameNative": .string(""), "middleNameNative": .string(""), "lastNameNative": .string(""),
                "gender": .string(""), "genderLabel": .string(""),
                "birthDay": .string(""), "birthMonth": .string(""), "birthYear": .string(""),
                "citizenship": .string(""), "citizenshipName": .string(""),
                "residence": .string(""), "residenceName": .string(""),
                "identifier": .string(""), "expiryDay": .string(""), "expiryMonth": .string(""), "expiryYear": .string(""),
                "errors": .record([:]), "frontDoc": .null, "backDoc": .null, "selfieDoc": .null, "translations": .list([]), "canAddTranslation": .bool(true),
            ]))
            return {}
        }
        let runtime = try compileAndRun("passport.identity", libraries: libraries)
        runtime.set("firstName", .string("Ann4"))
        send(runtime, "input", [.string("firstName"), .string("Ann4")])
        XCTAssertEqual(runtime.value(of: "firstName")?.text, "Ann")
        if case let .record(errors)? = runtime.value(of: "latinErrors") {
            XCTAssertEqual(errors["firstName"]?.isTruthy, true)
        } else { XCTFail("latinErrors") }
        runtime.set("identifier", .string("P-12!"))
        send(runtime, "input", [.string("identifier"), .string("P-12!")])
        XCTAssertEqual(runtime.value(of: "identifier")?.text, "P-12")
        runtime.set("expiryDay", .string("31"))
        send(runtime, "input", [.string("expiryDay"), .string("31")])
        runtime.set("expiryMonth", .string("12"))
        send(runtime, "input", [.string("expiryMonth"), .string("12")])
        XCTAssertEqual(calls, ["focus expiryMonth", "focus expiryYear"])
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var out: [String] = []
        func visit(_ e: Element) { if e.kind == .text { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }

    private func phoneRecord(countryName: Value, menu: [Value] = []) -> Value {
        .record(["ready": .bool(true), "defaultPhone": .string(""), "defaultPhoneFormatted": .string(""), "separatorHeight": .double(0.5), "countryName": countryName, "countryMenu": .list(menu), "codeWidth": .double(16), "typed": .bool(false)])
    }

    func testPhoneFieldsAreTwoNativeTextFieldsThatSubmitWhatTheHostReadsFromThem() throws {
        var calls: [String] = []
        var typed = ""
        let libraries = makeLibraries(calls: &calls)
        var push: ((Value) -> Void)?
        libraries.implementSource("passport.phoneState") { _, _, update in
            push = update
            update(self.phoneRecord(countryName: .null, menu: [.record(["id": .string("GB"), "title": .string("United Kingdom")])]))
            return {}
        }
        libraries.implementAction("passport.readPhone") { args, call in
            calls.append("readPhone")
            call.send(args[0].text, [.string(typed)])
        }
        libraries.implementAction("passport.selectPhoneCountry") { args, _ in calls.append("selectPhoneCountry \(args[0].text)") }
        libraries.implementAction("ui.menu") { args, _ in calls.append("menu \(args[0].text)") }
        libraries.implementAction("passport.submitPhone") { args, call in
            calls.append("submitPhone \(args[1].text)")
            call.send(args[0].text, [.string("confirm")])
        }
        let runtime = try compileAndRun("passport.phone", libraries: libraries)
        let code = try XCTUnwrap(element(runtime, "phoneCode"))
        let number = try XCTUnwrap(element(runtime, "phoneNumber"))
        XCTAssertEqual(code.kind, .textField)
        XCTAssertEqual(number.kind, .textField)
        XCTAssertNil(code.style.binding)
        XCTAssertNil(number.style.binding)
        XCTAssertEqual(code.style.width, 16)

        send(runtime, "barButton", [.string("done")])
        XCTAssertEqual(calls, ["readPhone", "shakeWhole phoneCard"])
        calls = []

        typed = "+447700 900077"
        runtime.perform(action: try XCTUnwrap(number.style.onTap), on: number)
        drain(runtime)
        XCTAssertEqual(calls, ["readPhone", "submitPhone +447700 900077"])
        calls = []

        try tap(runtime, "country")
        XCTAssertEqual(calls, ["menu countryPicked"])
        send(runtime, "countryPicked", [.string("GB")])
        XCTAssertEqual(calls, ["menu countryPicked", "selectPhoneCountry GB"])

        push?(phoneRecord(countryName: .string("")))
        _ = runtime.flush()
        XCTAssertTrue(texts(runtime).contains("Login.InvalidCountryCode"))
    }

    func testNonSmsPhoneCodeWaitsForDone() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        libraries.implementAction("passport.commitPhone") { args, _ in
            calls.append("commitPhone \(args[1].text)")
        }
        let runtime = try compileAndRun("passport.phone_confirm", libraries: libraries)
        send(runtime, "input", [.string("phoneCode"), .string("123456")])
        XCTAssertTrue(calls.isEmpty)
        send(runtime, "done")
        XCTAssertEqual(calls, ["commitPhone 123456"])
    }

    func testRequestBackConfirmsCancelAndSettingsBackLeaves() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var record = mainRecord(mode: "request", isRequest: true)
        libraries.implementSource("passport.state") { _, _, update in
            update(record)
            return {}
        }
        libraries.implementAction("passport.didCancel") { _, _ in calls.append("didCancel") }
        let request = try compileAndRun("passport.main", libraries: libraries)
        send(request, "back")
        XCTAssertEqual(calls, ["confirm cancelConfirmed", "didCancel", "back"])
        calls = []
        record = mainRecord(mode: "password", isRequest: true)
        let locked = try compileAndRun("passport.main", libraries: libraries)
        send(locked, "back")
        XCTAssertEqual(calls, ["confirm cancelConfirmed", "didCancel", "back"], "legacy asked before cancelling in every request state, the password step too")
        calls = []
        record = mainRecord(mode: "loading", isRequest: true)
        let loading = try compileAndRun("passport.main", libraries: libraries)
        send(loading, "back")
        XCTAssertEqual(calls, ["confirm cancelConfirmed", "didCancel", "back"])
        calls = []
        record = mainRecord(mode: "settings")
        let settings = try compileAndRun("passport.main", libraries: libraries)
        send(settings, "back")
        XCTAssertEqual(calls, ["back"])
    }

    func testAddressEditsClearErrorsAndAskBeforeDiscarding() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        libraries.implementSource("passport.addressState") { _, _, update in
            update(.record([
                "ready": .bool(true), "hasMainField": .bool(true), "hasRelative": .bool(false), "hasTranslation": .bool(false),
                "canDelete": .bool(false), "deleteTitle": .string(""), "deleteConfirm": .string(""), "deleteOption": .string(""),
                "street1": .string("Old St"), "street2": .string(""), "city": .string("NYC"), "region": .string(""), "countryCode": .string("US"), "countryName": .string("United States"), "postcode": .string("10001"),
                "errors": .record(["street1": .string("Bad street"), "postcode": .string("Bad postcode"), "country": .string("Bad country")]), "files": .list([]), "translations": .list([]), "canAddFile": .bool(true), "canAddTranslation": .bool(true),
            ]))
            return {}
        }
        libraries.implementAction("passport.pickCountry") { args, call in call.send(args[0].text, [.string("GB"), .string("United Kingdom")]) }
        let unchanged = try compileAndRun("passport.address", libraries: libraries)
        XCTAssertTrue(texts(unchanged).contains("Bad street"))
        send(unchanged, "back")
        XCTAssertEqual(calls, ["back"], "no changes: back leaves at once")

        calls = []
        let rt = try compileAndRun("passport.address", libraries: libraries)
        rt.set("street1", .string("New St"))
        send(rt, "input", [.string("street1"), .string("New St")])
        XCTAssertFalse(texts(rt).contains("Bad street"), "editing a field clears its server error")
        XCTAssertTrue(texts(rt).contains("Bad postcode"))
        XCTAssertTrue(texts(rt).contains("Bad country"))
        rt.set("street1", .string("Old St"))
        send(rt, "input", [.string("street1"), .string("Old St")])
        XCTAssertFalse(texts(rt).contains("Bad street"), "the error stays cleared")
        try tap(rt, "country")
        XCTAssertFalse(texts(rt).contains("Bad country"))
        send(rt, "back")
        XCTAssertEqual(calls, ["confirm discard", "back"])
    }

    func testIdentityEditsClearErrorsAndAskBeforeDiscarding() throws {
        var calls: [String] = []
        let libraries = makeLibraries(calls: &calls)
        var pushState: ((Value) -> Void)?
        func identityRecord(mrzVersion: Int, firstName: String, lastName: String) -> Value {
            .record([
                "ready": .bool(true), "mrzVersion": .int(mrzVersion),
                "hasPrimary": .bool(true), "hasRelative": .bool(false), "hasBackside": .bool(false), "hasSelfie": .bool(false), "hasTranslation": .bool(false), "isMainNotFront": .bool(false),
                "idTitle": .string("ID"), "idPlaceholder": .string("Number"), "frontUploadDesc": .string(""), "backUploadDesc": .string(""), "frontUploadIcon": .string("icon.passportIdCard"),
                "showNativeName": .bool(false), "nativeTitle": .string(""), "nativeDesc": .string(""),
                "canDelete": .bool(false), "deleteTitle": .string(""), "deleteConfirm": .string(""), "deleteOption": .string(""),
                "firstName": .string(firstName), "middleName": .string(""), "lastName": .string(lastName),
                "firstNameNative": .string(""), "middleNameNative": .string(""), "lastNameNative": .string(""),
                "gender": .string("male"), "genderLabel": .string("Male"),
                "birthDay": .string("01"), "birthMonth": .string("02"), "birthYear": .string("1990"),
                "citizenship": .string("US"), "citizenshipName": .string("United States"),
                "residence": .string("US"), "residenceName": .string("United States"),
                "identifier": .string(""), "expiryDay": .string(""), "expiryMonth": .string(""), "expiryYear": .string(""),
                "errors": .record(["firstName": .string("Bad first name"), "lastName": .string("Bad last name"), "birthday": .string("Bad birthday"), "gender": .string("Bad gender")]),
                "frontDoc": .null, "backDoc": .null, "selfieDoc": .null, "translations": .list([]), "canAddTranslation": .bool(true),
            ])
        }
        libraries.implementSource("passport.identityState") { _, _, update in
            pushState = update
            update(identityRecord(mrzVersion: 0, firstName: "JOHN", lastName: "DOE"))
            return {}
        }
        let unchanged = try compileAndRun("passport.identity", libraries: libraries)
        XCTAssertTrue(texts(unchanged).contains("Bad first name"))
        send(unchanged, "back")
        XCTAssertEqual(calls, ["back"])

        calls = []
        let rt = try compileAndRun("passport.identity", libraries: libraries)
        rt.set("firstName", .string("JANE"))
        send(rt, "input", [.string("firstName"), .string("JANE")])
        XCTAssertFalse(texts(rt).contains("Bad first name"))
        XCTAssertTrue(texts(rt).contains("Bad last name"))
        rt.set("birthYear", .string("1991"))
        send(rt, "input", [.string("birthYear"), .string("1991")])
        XCTAssertFalse(texts(rt).contains("Bad birthday"))
        send(rt, "back")
        XCTAssertEqual(calls, ["confirm discard", "back"])

        calls = []
        let picked = try compileAndRun("passport.identity", libraries: libraries)
        XCTAssertTrue(texts(picked).contains("Bad gender"))
        send(picked, "genderPicked", [.string("female"), .string("Female")])
        XCTAssertFalse(texts(picked).contains("Bad gender"), "a picked value clears its server error")
        XCTAssertTrue(texts(picked).contains("Bad first name"))
        send(picked, "back")
        XCTAssertEqual(calls, ["confirm discard", "back"], "a picked value counts as an unsaved change")

        calls = []
        let scanned = try compileAndRun("passport.identity", libraries: libraries)
        pushState?(identityRecord(mrzVersion: 1, firstName: "JOHN", lastName: "SMITH"))
        _ = scanned.flush()
        XCTAssertEqual(scanned.value(of: "lastName")?.text, "SMITH")
        XCTAssertFalse(texts(scanned).contains("Bad last name"), "an MRZ fill counts as an edit")
        send(scanned, "back")
        XCTAssertEqual(calls, ["confirm discard", "back"])
    }
}
