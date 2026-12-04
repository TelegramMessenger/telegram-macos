import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class MessagesPrivacyFlowTests: XCTestCase {
    private final class Calls {
        var actions: [(String, [Value])] = []
        var replies: [String: LoomCall] = [:]
    }

    private func selection(_ mode: String, price: Int = 0, nanos: Int = 0) -> Value {
        .record(["mode": .string(mode), "price": .int(price), "nanos": .int(nanos)])
    }

    private func screen(
        _ calls: Calls,
        editor: Bool = false,
        selection: Value? = nil,
        premium: Bool = true,
        contactsAvailable: Bool = true,
        paidAvailable: Bool = true,
        maximum: Int = 10_000,
        exceptionCount: Int = 0,
        strings: [String: String] = [:]
    ) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let id = "settings.privacy.messages" + (editor ? ".price" : "")
        let path = root.appendingPathComponent("SettingsUI/Sources/SettingsUI/Loom/\(id).loom")
        let source = try String(contentsOf: path, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let saved = selection ?? self.selection("everyone")
        libraries.implementSource("messagesPrivacy.initial") { _, _, update in
            update(.record([
                "selection": saved, "premium": .bool(premium), "contactsAvailable": .bool(contactsAvailable),
                "paidAvailable": .bool(paidAvailable), "maximum": .int(maximum),
                "commission": .int(850), "exceptionCount": .int(exceptionCount)
            ]))
            return {}
        }
        libraries.implement("messagesPrivacy.stars") { .string($0[0].text + " Stars") }
        libraries.implement("messagesPrivacy.usdAmount") { .string($0[0].text) }
        libraries.implement("messagesPrivacy.priceInput") { args in
            guard let maximum = args[1].asInt, !args[0].text.isEmpty else { return .null }
            return .int(min(maximum + 1, Int(args[0].text) ?? (maximum + 1)))
        }
        for action in ["messagesPrivacy.openExceptions", "messagesPrivacy.editPrice", "messagesPrivacy.save",
                       "ui.alert", "ui.done", "ui.info", "ui.shake", "navigate.premium"] {
            libraries.implementAction(action) { args, call in
                calls.actions.append((action, args))
                calls.replies[action] = call
            }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        if editor {
            XCTAssertEqual(document.title, "MessagesPrivacy.Controller.PriceForEachMessage")
            XCTAssertEqual(document.meta["presentation"], .string("modal"))
            XCTAssertNil(document.meta["backKeyPassThrough"])
            XCTAssertEqual(document.meta["closeButton"], .bool(true))
            XCTAssertEqual(document.meta["button"], .string("Modal.OK"))
            XCTAssertEqual(document.meta["buttonHeight"], .int(70))
            XCTAssertEqual(document.meta["buttonInset"], .int(10))
            XCTAssertEqual(document.meta["buttonEnabled"], .string("canSubmit"))
            XCTAssertEqual(document.meta["returnKey"], .string("primary"))
            XCTAssertNil(document.meta["contentTopInset"])
            XCTAssertNil(document.meta["topInset"])
        } else {
            XCTAssertEqual(document.title, "PrivacySettings.Messages")
            XCTAssertEqual(document.meta["ready"], .string("initial"))
            XCTAssertEqual(document.meta["backKeyPassThrough"], .bool(true))
        }
        let state: [String: Value] = editor ? ["maximum": .int(maximum)] : [:]
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: strings), initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ runtime: LoomRuntime, where matches: (Element) -> Bool) -> [Element] {
        _ = runtime.flush()
        var result: [Element] = []
        runtime.root.forEachDescendant { if matches($0) { result.append($0) } }
        return result
    }

    private func element(_ runtime: LoomRuntime, where matches: (Element) -> Bool) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if result == nil, matches($0) { result = $0 } }
        return result
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(element(runtime) { $0.style.id == id })
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
    }

    private func reply(_ calls: Calls, to action: String, event: String, values: [Value]) throws {
        try XCTUnwrap(calls.replies[action]).send(event, values)
        let delivered = expectation(description: event)
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func testLockedRowsShowPremiumNoticeAndUnavailableChargesStayHidden() throws {
        let calls = Calls()
        let runtime = try screen(calls, premium: false, contactsAvailable: false)
        try tap(runtime, "contacts")
        try tap(runtime, "charge")
        XCTAssertEqual(calls.actions.map(\.0), ["ui.alert", "ui.alert"])
        XCTAssertEqual(calls.actions.last?.1, [.string("PrivacySettings.Messages.PremiumError"), .string("Alert.LearnMore"), .string("learnPremium")])
        try reply(calls, to: "ui.alert", event: "learnPremium", values: [])
        XCTAssertEqual(calls.actions.last?.0, "navigate.premium")
        XCTAssertEqual(calls.actions.last?.1, [.string("messagePrivacy"), .bool(true)])
        XCTAssertTrue(runtime.handle("link", [.string("")]))
        XCTAssertEqual(calls.actions.last?.0, "navigate.premium")
        XCTAssertEqual(calls.actions.last?.1, [.string("messagePrivacy"), .bool(true)])
        XCTAssertEqual(runtime.value(of: "selection"), selection("everyone"))
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(calls.actions.count, 4)

        let allowed = try screen(Calls(), premium: false, paidAvailable: false)
        XCTAssertNil(element(allowed) { $0.style.id == "charge" })
        try tap(allowed, "contacts")
        XCTAssertEqual(allowed.value(of: "selection"), selection("contacts"))
    }

    func testSliderAndExactEditorOnlySaveTheFinalSelectionOnRemoval() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        try tap(runtime, "charge")
        XCTAssertEqual(runtime.value(of: "selection"), selection("paid", price: 10))
        let slider = try XCTUnwrap(element(runtime) { $0.kind == .slider })
        XCTAssertEqual(slider.style.value, 1.0 / 9, accuracy: 0.00001)
        runtime.perform(action: try XCTUnwrap(slider.style.onChange), on: slider, arguments: [.double(0.55)])
        XCTAssertEqual(runtime.value(of: "selection"), selection("paid", price: 980))
        try tap(runtime, "charge")
        XCTAssertEqual(runtime.value(of: "selection"), selection("paid", price: 10))

        let updatedSlider = try XCTUnwrap(element(runtime) { $0.kind == .slider })
        runtime.perform(action: try XCTUnwrap(updatedSlider.style.onTap), on: updatedSlider)
        XCTAssertEqual(calls.actions.map(\.0), ["messagesPrivacy.editPrice"])
        XCTAssertEqual(calls.actions.last?.1, [.string("priceEdited"), .int(10_000), .int(850)])
        try reply(calls, to: "messagesPrivacy.editPrice", event: "priceEdited", values: [.int(1_234)])
        XCTAssertTrue(runtime.handle("priceEdited", [.int(10_001)]))
        let final = selection("paid", price: 1_234)
        XCTAssertEqual(runtime.value(of: "selection"), final)
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(calls.actions.map(\.0), ["messagesPrivacy.editPrice", "messagesPrivacy.save"])
        XCTAssertEqual(calls.actions.last?.1, [final])
    }

    func testExceptionsAloneReturnAResultAndRevertedEditsDoNot() throws {
        let calls = Calls()
        let paid = selection("paid", price: 3, nanos: 10)
        let runtime = try screen(calls, selection: paid, maximum: 3)
        try tap(runtime, "exceptions")
        XCTAssertEqual(calls.actions.last?.1, [.string("exceptionsUpdated"), .string("PrivacySettingsController.RemoveFee")])
        try reply(calls, to: "messagesPrivacy.openExceptions", event: "exceptionsUpdated", values: [.int(5), .bool(true)])
        XCTAssertEqual(runtime.value(of: "exceptionCount"), .int(5))
        XCTAssertNotNil(element(runtime) { $0.kind == .text && $0.style.text == "5" })
        XCTAssertTrue(runtime.handle("removed"))
        XCTAssertEqual(calls.actions.map(\.0), ["messagesPrivacy.openExceptions", "messagesPrivacy.save"])
        XCTAssertEqual(calls.actions.last?.1, [paid])

        let reverted = Calls()
        let unchanged = try screen(reverted, maximum: 1)
        try tap(unchanged, "charge")
        XCTAssertEqual(unchanged.value(of: "selection"), selection("paid", price: 1))
        XCTAssertTrue(unchanged.handle("update", [.string("price"), .double(0.9)]))
        XCTAssertEqual(unchanged.value(of: "selection"), selection("paid", price: 1))
        try tap(unchanged, "everyone")
        XCTAssertTrue(unchanged.handle("removed"))
        XCTAssertTrue(reverted.actions.isEmpty)
    }

    func testEditorRejectsMixedReplacementClampsOverflowAndReturnsWholeStars() throws {
        let calls = Calls()
        let runtime = try screen(calls, editor: true, maximum: 375)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.actions.isEmpty)
        let field = try XCTUnwrap(element(runtime) { $0.kind == .textField && $0.style.id == "price" })
        func edit(_ text: String) throws {
            runtime.set("price", .string(text))
            runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field)
        }
        try edit("000")
        XCTAssertEqual(runtime.value(of: "canSubmit"), .bool(false))
        try edit("0012")
        XCTAssertEqual(runtime.value(of: "price"), .string("12"))
        try edit("12a3")
        XCTAssertEqual(runtime.value(of: "price"), .string("12"))
        try edit(String(repeating: "9", count: 80))
        XCTAssertEqual(runtime.value(of: "price"), .string("375"))
        XCTAssertEqual(runtime.value(of: "canSubmit"), .bool(true))
        XCTAssertEqual(calls.actions.last?.1, [.string("price")])
        try tap(runtime, "price")
        XCTAssertEqual(calls.actions.map(\.0), ["ui.shake", "ui.done"])
        XCTAssertEqual(calls.actions.last?.1, [.int(375)])
        runtime.set("price", .string("0"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actions.last?.0, "ui.info")
    }

    func testPriceEditorMatchesLegacyKeysAndOrder() throws {
        let runtime = try screen(Calls(), editor: true, strings: ["Star.Nft.Sell.Info": "Star.Nft.Sell.Info:%@"])
        let items = elements(runtime) { $0.kind == .text || $0.kind == .image || $0.kind == .textField }
        XCTAssertEqual(items.map(\.kind), [.text, .image, .textField, .text])
        XCTAssertEqual(items[0].style.text, "Star.Nft.Sell.Header")
        XCTAssertEqual(items[1].style.image, "icon.messagePriceStar")
        XCTAssertEqual(items[2].style.id, "price")
        XCTAssertEqual(items[2].style.placeholder, "MessagesPrivacy.Controller.PriceForEachMessage")
        XCTAssertEqual(items[2].style.limit, 10_000)
        XCTAssertEqual(items[3].style.text, "Star.Nft.Sell.Info:85%")
        XCTAssertEqual(runtime.value(of: "canSubmit"), .bool(false))
    }

    func testMessagesPrivacyMatchesLegacyKeysLocksAndOrder() throws {
        let paid = try screen(
            Calls(),
            selection: selection("paid", price: 1_000),
            exceptionCount: 4,
            strings: ["MessagesPrivacy.ChargeforMessages.Select.Info": "MessagesPrivacy.ChargeforMessages.Select.Info:%1$@"]
        )
        XCTAssertEqual(elements(paid) { $0.kind == .text }.map(\.style.text), [
            "PrivacySettings.Messages.Header",
            "PrivacySettings.Messages.Everyone",
            "PrivacySettings.Messages.Contacts",
            "MessagesPrivacy.ChargeforMessages",
            "MessagesPrivacy.ChargeforMessages.Info",
            "MessagesPrivacy.ChargeforMessages.Select.Header",
            "1",
            "10000",
            "1000 Stars  ~$13",
            "MessagesPrivacy.ChargeforMessages.Select.Info:85%",
            "MessagesPrivacy.ChargeforMessages.Exceptions",
            "MessagesPrivacy.ChargeforMessages.Exceptions.RemoveFee",
            "4",
            "MessagesPrivacy.ChargeforMessages.Exceptions.Info",
        ])
        XCTAssertEqual(elements(paid) { !$0.style.id.isEmpty }.map(\.style.id), ["everyone", "contacts", "charge", "exceptions"])

        let locked = try screen(Calls(), selection: selection("everyone"), premium: false, contactsAvailable: false, paidAvailable: true)
        XCTAssertEqual(elements(locked) { $0.kind == .text }.map(\.style.text), [
            "PrivacySettings.Messages.Header",
            "PrivacySettings.Messages.Everyone",
            "PrivacySettings.Messages.Contacts",
            "MessagesPrivacy.ChargeforMessages",
            "MessagesPrivacy.ChargeforMessages.Info",
        ])
        XCTAssertEqual(elements(locked) { $0.kind == .image && $0.style.image == "icon.premiumLockGray" }.count, 2)

        let lockedContacts = try screen(Calls(), selection: selection("contacts"), premium: false, contactsAvailable: false, paidAvailable: true)
        XCTAssertEqual(elements(lockedContacts) { $0.kind == .image && $0.style.image == "icon.premiumLockGray" }.count, 1)

        let noCharge = try screen(Calls(), selection: selection("everyone"), paidAvailable: false)
        XCTAssertEqual(elements(noCharge) { $0.kind == .text }.map(\.style.text), [
            "PrivacySettings.Messages.Header",
            "PrivacySettings.Messages.Everyone",
            "PrivacySettings.Messages.Contacts",
        ])
        XCTAssertEqual(elements(noCharge) { !$0.style.id.isEmpty }.map(\.style.id), ["everyone", "contacts"])
    }
}
