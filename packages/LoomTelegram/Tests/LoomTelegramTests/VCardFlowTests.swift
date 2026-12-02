import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class VCardFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let arguments: [Value]

        init(_ name: String, _ arguments: [Value] = []) {
            self.name = name
            self.arguments = arguments
        }
    }

    private final class Capabilities {
        var calls: [Call] = []
        var publish: ((Value) -> Void)?
    }

    private func screen(_ capabilities: Capabilities) throws -> LoomRuntime {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let source = try String(contentsOf: packages.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.vcard.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("vcard.details") { args, _, update in
            capabilities.calls.append(Call("vcard.details", args))
            capabilities.publish = update
            return { capabilities.publish = nil }
        }
        libraries.implement("vcard.displayText") { args in
            .string(args[0].text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        for name in ["vcard.copy", "ui.toast", "ui.menu", "ui.done"] {
            libraries.implementAction(name) { args, _ in capabilities.calls.append(Call(name, args)) }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Modal.OK"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["ready"], .string("card"))
        XCTAssertEqual(document.meta["analytics"], .string("chat.contact_card"))
        let runtime = LoomRuntime(document: document, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func card(_ fields: [Value], organization: String = "", jobTitle: String = "", birthday: Value = .null) -> Value {
        .record(["fields": .list(fields), "organization": .string(organization), "jobTitle": .string(jobTitle), "birthday": birthday])
    }

    private func field(_ id: String, _ kind: String, _ label: String, _ value: String) -> Value {
        .record(["id": .string(id), "kind": .string(kind), "label": .string(label), "value": .string(value)])
    }

    private func rows(_ runtime: LoomRuntime) -> [Element] {
        _ = runtime.flush()
        var rows: [Element] = []
        runtime.root.forEachDescendant { element in
            if element.style.id.hasPrefix("field.") { rows.append(element) }
        }
        return rows
    }

    private func element(_ id: String, _ runtime: LoomRuntime) throws -> Element {
        _ = runtime.flush()
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return try XCTUnwrap(found, id)
    }

    private func texts(_ element: Element) -> [String] {
        var texts: [String] = []
        element.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
        return texts
    }

    func testValidatedDetailsReplaceTheFallbackAndRetainLegacyOrder() throws {
        let capabilities = Capabilities()
        let runtime = try screen(capabilities)
        XCTAssertTrue(rows(runtime).isEmpty)
        let publish = try XCTUnwrap(capabilities.publish)
        publish(card([field("fallback", "phone", "_$!<Main>!$_", "+14155550123")]))
        XCTAssertEqual(rows(runtime).map(\.style.id), ["field.fallback"])
        XCTAssertEqual(texts(try element("field.fallback", runtime)), ["ContactInfo.PhoneLabelMain", "+14155550123"])

        let details = card([
            field("social", "social", "Mastodon", "@alex@example.org"),
            field("phone", "phone", "_$!<Mobile>!$_", "+1 415 555 0123"),
            field("instant", "instantMessage", "", "alex"),
            field("website", "url", "_$!<HomePage>!$_", "https://example.org"),
            field("email", "email", "Custom", "alex@example.org"),
        ], organization: "Example Studio", jobTitle: "Designer", birthday: .string("October 12, 1993"))
        publish(details)
        XCTAssertEqual(runtime.value(of: "card"), details)
        XCTAssertEqual(rows(runtime).map(\.style.id), ["field.phone", "field.website", "field.email", "field.job_company", "field.job_title", "field.birthday", "field.social", "field.instant"])
        XCTAssertEqual(texts(try element("field.website", runtime)), ["ContactInfo.URLLabelHomepage", "https://example.org"])
        XCTAssertEqual(texts(try element("field.email", runtime)), ["ContactInfo.PhoneLabelOther", "alex@example.org"])
        XCTAssertEqual(texts(try element("field.birthday", runtime)), ["ContactInfo.BirthdayLabel", "October 12, 1993"])
        XCTAssertEqual(texts(try element("field.social", runtime)), ["Mastodon", "@alex@example.org"])
        XCTAssertEqual(texts(try element("field.instant", runtime)), ["alex"])
        XCTAssertEqual(capabilities.calls, [Call("vcard.details")])
    }

    func testCopyButtonAndMenuUseTheOriginalValueAndShowTheToast() throws {
        let capabilities = Capabilities()
        let runtime = try screen(capabilities)
        let original = "  First line\nSecond line  "
        let details = card([field("address", "postal", "_$!<Work>!$_", original)])
        let publish = try XCTUnwrap(capabilities.publish)
        publish(details)
        let row = try element("field.address", runtime)
        XCTAssertEqual(texts(row), ["ContactInfo.PhoneLabelWork", "First line\nSecond line"])
        let button = try element("copy.address", runtime)
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
        let replacement = card([field("address", "postal", "_$!<Work>!$_", "New address")])
        publish(replacement)
        XCTAssertTrue(runtime.handle("copy", [.string(original)]))

        let copy = Call("vcard.copy", [.string(original)])
        let toast = Call("ui.toast", [.string("Share.Link.Copied")])
        let menu = Call("ui.menu", [.string("copy"), .list([
            .record(["title": .string("Context.Copy"), "id": .string(original), "icon": .string("menu_copy")]),
        ])])
        XCTAssertEqual(capabilities.calls, [Call("vcard.details"), copy, toast, menu, copy, toast])
        XCTAssertEqual(runtime.value(of: "card"), replacement)
        XCTAssertEqual(runtime.value(of: "closed"), .bool(false))
    }

    func testPrimaryAndCloseFinishAnEmptyCardOnce() throws {
        for event in ["primary", "close"] {
            let capabilities = Capabilities()
            let runtime = try screen(capabilities)
            let empty = card([])
            let publish = try XCTUnwrap(capabilities.publish)
            publish(empty)
            XCTAssertTrue(rows(runtime).isEmpty)
            XCTAssertTrue(runtime.handle(event))
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertTrue(runtime.handle("close"))
            XCTAssertEqual(capabilities.calls, [Call("vcard.details"), Call("ui.done")])
            XCTAssertEqual(runtime.value(of: "closed"), .bool(true))
            XCTAssertEqual(runtime.value(of: "card"), empty)
        }
    }

    func testLegacyFixtureOrderSeparatorsIconsAndLabelKeys() throws {
        let capabilities = Capabilities()
        let runtime = try screen(capabilities)
        let publish = try XCTUnwrap(capabilities.publish)
        let phone = "+1 415 555 0123"
        let address = "123 Main Street\nSan Francisco, CA"
        let birthday = "October 12, 1993"
        publish(card([
            field("phone", "phone", "_$!<Mobile>!$_", phone),
            field("social", "social", "Mastodon", "@alex@example.org"),
            field("address", "postal", "_$!<Work>!$_", address),
        ], organization: "Example Studio", jobTitle: "", birthday: .string(birthday)))

        let renderedRows = rows(runtime)
        XCTAssertEqual(renderedRows.map(\.style.id), ["field.phone", "field.address", "field.job_company", "field.birthday", "field.social"])
        XCTAssertEqual(renderedRows.map(texts), [
            ["ContactInfo.PhoneLabelMobile", phone],
            ["ContactInfo.PhoneLabelWork", address],
            ["ContactInfo.Job", "Example Studio"],
            ["ContactInfo.BirthdayLabel", birthday],
            ["Mastodon", "@alex@example.org"],
        ])

        var dividers = 0
        var copyIcons: [String] = []
        runtime.root.forEachDescendant { element in
            if element.kind == .divider { dividers += 1 }
            if element.kind == .image { copyIcons.append(element.style.image) }
        }
        XCTAssertEqual(dividers, 4)
        XCTAssertEqual(copyIcons, Array(repeating: "icon.fastCopyLink", count: 5))
        XCTAssertEqual(try element("copy.phone", runtime).style.accessibilityLabel, "VoiceOver.Common.Copy, ContactInfo.PhoneLabelMobile")

        publish(card([
            field("home", "phone", "_$!<Home>!$_", "1"),
            field("homefax", "phone", "_$!<HomeFax>!$_", "2"),
            field("workfax", "phone", "_$!<WorkFax>!$_", "3"),
            field("pager", "phone", "_$!<Pager>!$_", "4"),
        ]))
        XCTAssertEqual(rows(runtime).map(texts), [
            ["ContactInfo.PhoneLabelHome", "1"],
            ["ContactInfo.PhoneLabelHomeFax", "2"],
            ["ContactInfo.PhoneLabelWorkFax", "3"],
            ["ContactInfo.PhoneLabelPager", "4"],
        ])
    }
}
