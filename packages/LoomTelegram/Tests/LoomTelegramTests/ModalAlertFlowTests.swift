import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-224):
// - showModalAlert / showDismissableModalAlert keep their signatures; the dismissable variant returns a closer (legacy ModalAlertController.swift:1081-1091)
// - primary confirms only when every mandatory option is selected, else beeps (legacy :966-975, :210-219)
// - confirm closes and completes with selected[i] = option.isSelected for every option, [:] without options (legacy :967-972)
// - the primary button is disabled while a mandatory option is unchecked (legacy :115-117)
// - Return runs the primary action (legacy controller.validateData, :1027-1030); Escape closes without cancel (closableImpl, :1058-1061)
// - toggling an option flips it; unchecking an uncheckEverything option clears all options (legacy :977-988)
// - .confirm(text, isThird: false) second button closes and calls cancel() (legacy :989-995)
// - .confirm(text, isThird: true) second button closes and completes with [0: true] (legacy :991-992)
// - side-by-side buttons, or stacked when stacksButtons (legacy :157-187)
// - markdown info links open through the global link executor and close all modals; attributedInfo links open without closing (legacy :378-392)
// - option text links open through the global link executor (legacy :426-428); description links are not interactive (legacy :659-660)
// - description shows always, or only while the primary is enabled when onlyWhenEnabled (legacy :473-478, :651)
// - disclaimer shows when set (legacy :398-402, :678-702)
// - custom header row, footer row and footer1 (only with footer) plus footerBottomInset (legacy :755-779)
// - footer rows get an updateDatas callback that re-reads inputs and resizes the modal (legacy :996-998)
// - takeNewData replaces the whole data, including option selection (legacy :1049-1055)
// - close button in the header when hasClose (showCloseButton or isThird) and a title is set; it closes without cancel (legacy :1042-1047)
// - onDeinit runs when the alert goes away (legacy :1067-1069); analytics screen app.alert (legacy :1005)
// - monochrome border/background, custom backgroundColor, fixed width, destructive monochrome red primary (legacy :17-39, :1016-1040)
// - info text is selectable; alignment left/center (legacy :604, :717-723)
// Host-only (ModalAlertLoomLibrary.swift, not reachable from LoomTests): result mapping (deliverResult), links table, takeNewData revision, header/footer row hosting, onDeinit.

final class ModalAlertFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("AlertsUI/Sources/AlertsUI/Loom/alerts.modal.loom"), encoding: .utf8)
    }

    private func record(
        revision: Int = 1,
        alignment: NSTextAlignment = .center,
        fullHeaderInset: Bool = false,
        dark: Bool = false,
        monochrome: Bool = false,
        destructive: Bool = false,
        infoSpans: [Value] = [.record(["text": .string("Proceed?")])],
        attributedInfo: Bool = false,
        options: [Value] = [],
        descSpans: [Value] = [],
        descOnlyWhenEnabled: Bool = false,
        disclaimer: String = "",
        headerKey: String = "",
        ownershipTransfer: Value = .null,
        footerKey: String = "",
        footer1Key: String = "",
        footerBottomInset: Double = 20,
        footerNote: Value = .null,
        ok: String = "OK",
        hasSecond: Bool = false,
        second: String = "",
        isThird: Bool = false,
        stacksButtons: Bool = false,
        textWidths: (primary: Double, secondary: Double) = (40, 50),
        exactWidePrimaryActionWidth: Bool = false
    ) -> Value {
        .record([
            "ready": .bool(true),
            "revision": .int(revision),
            "alignment": .int(alignment.rawValue),
            "usesFullHeaderInset": .bool(fullHeaderInset),
            "dark": .bool(dark),
            "monochrome": .bool(monochrome),
            "destructive": .bool(destructive),
            "destructiveTint": .string("#952123ff"),
            "attributedInfoSpans": attributedInfo ? .list(infoSpans) : .null,
            "markdownInfoSpans": attributedInfo ? .null : .list(infoSpans),
            "darkGrayText": .string("#333333ff"),
            "options": .list(options),
            "description": .record(["spans": .list(descSpans), "onlyWhenEnabled": .bool(descOnlyWhenEnabled)]),
            "disclaimer": .string(disclaimer),
            "headerKey": .string(headerKey),
            "ownershipTransfer": ownershipTransfer,
            "footerKey": .string(footerKey),
            "footer1Key": .string(footer1Key),
            "footerBottomInset": .double(footerBottomInset),
            "footerNote": footerNote,
            "ok": .string(ok),
            "okTextWidth": .double(textWidths.primary),
            "confirm": hasSecond ? .record(["text": .string(second), "isThird": .bool(isThird), "textWidth": .double(textWidths.secondary)]) : .null,
            "stacksButtons": .bool(stacksButtons),
            "exactWidePrimaryActionWidth": .bool(exactWidePrimaryActionWidth),
        ])
    }

    private func option(_ text: String, selected: Bool = false, mandatory: Bool = false, uncheckEverything: Bool = false, link: String? = nil) -> Value {
        var span: [String: Value] = ["text": .string(text)]
        if let link { span["link"] = .string(link) }
        return .record([
            "spans": .list([.record(span)]),
            "selected": .bool(selected),
            "mandatory": .bool(mandatory),
            "uncheckEverything": .bool(uncheckEverything),
        ])
    }

    private func makeRuntime(
        initial: Value
    ) throws -> (runtime: LoomRuntime, calls: () -> [String], doneValues: () -> [Value], push: (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var doneValues: [Value] = []
        var pushUpdate: ((Value) -> Void)?
        libraries.implementSource("modalAlert.state") { _, _, update in
            pushUpdate = update
            update(initial)
            return {}
        }
        libraries.implementAction("modalAlert.openLink") { args, _ in
            calls.append("openLink:\(args.first?.asString ?? "")")
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.append("done")
            doneValues.append(args.first ?? .null)
        }
        libraries.implementAction("ui.beep") { _, _ in
            calls.append("beep")
        }
        libraries.implementAction("ui.closeModals") { _, _ in
            calls.append("closeModals")
        }
        libraries.implementAction("ui.pass") { _, _ in
            calls.append("pass")
        }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { calls }, { doneValues }, { pushUpdate?($0) })
    }

    private func elementsById(_ runtime: LoomRuntime) -> [String: Element] {
        var ids: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { ids[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(runtime.root)
        return ids
    }

    func testFixedAppearanceAndWholePointCenteringDoNotChangeDefaults() throws {
        let fixture = try makeRuntime(initial: record(fullHeaderInset: true, dark: true, hasSecond: true))
        var elements = elementsById(fixture.runtime)
        XCTAssertTrue(try XCTUnwrap(elements["info"]?.parent).style.roundCenter)
        for id in ["primary", "secondary"] {
            let backdrop = try XCTUnwrap(elements[id]).style.backdrop
            guard case let .record(fields) = backdrop else { return XCTFail("Missing glass for \(id)") }
            XCTAssertEqual(fields["appearance"], .string("dark"))
        }

        fixture.push(record(revision: 2, hasSecond: true))
        _ = fixture.runtime.flush()
        elements = elementsById(fixture.runtime)
        let body = try XCTUnwrap(elements["info"]?.parent)
        XCTAssertTrue(body.style.pixelCenter)
        XCTAssertFalse(body.style.roundCenter)
        for id in ["primary", "secondary"] {
            let backdrop = try XCTUnwrap(elements[id]).style.backdrop
            guard case let .record(fields) = backdrop else { return XCTFail("Missing glass for \(id)") }
            XCTAssertTrue(fields["appearance"] == nil || fields["appearance"] == .null)
        }
    }

    func testDestructiveGlassTintFollowsThePalette() throws {
        for (monochrome, destructive, expected) in [(false, true, "accent"), (true, false, "accent"), (true, true, "#952123ff")] {
            let env = try makeRuntime(initial: record(monochrome: monochrome, destructive: destructive))
            let button = try XCTUnwrap(elementsById(env.runtime)["primary"])
            guard case let .record(glass) = button.style.backdrop else { return XCTFail("Missing primary button glass") }
            XCTAssertEqual(glass["tint"], .string(expected))
        }
    }

    func testWidePrimaryUsesExactFootprintUntilItFitsAnEqualHalf() throws {
        let fixture = try makeRuntime(initial: record(
            ok: "Log Out and Erase", hasSecond: true, second: "Cancel", textWidths: (114, 44), exactWidePrimaryActionWidth: true
        ))
        let layout = LayoutEngine(measurer: FixedMeasurer())
        for (width, primaryX, primaryWidth, secondaryWidth) in [
            (306.0, 152.0, 134.0, 122.0),
            (317.0, 163.0, 134.0, 133.0),
            (318.0, 164.0, 134.0, 134.0),
        ] {
            fixture.runtime.set("width", .double(width))
            _ = fixture.runtime.flush()
            layout.layout(fixture.runtime.root, in: CGSize(width: width, height: 300))
            let nodes = elementsById(fixture.runtime)
            let primary = try XCTUnwrap(nodes["primary"])
            let secondary = try XCTUnwrap(nodes["secondary"])
            XCTAssertEqual(primary.frame.minX, primaryX)
            XCTAssertEqual(primary.frame.width, primaryWidth)
            XCTAssertEqual(secondary.frame.minX, 20)
            XCTAssertEqual(secondary.frame.width, secondaryWidth)
            XCTAssertEqual(primary.frame.minX - secondary.frame.maxX, 10)
        }

        fixture.push(record(
            revision: 2, ok: "OK", hasSecond: true, second: "Translation Platform",
            isThird: true, textWidths: (44, 114), exactWidePrimaryActionWidth: true
        ))
        fixture.runtime.set("width", .double(306))
        _ = fixture.runtime.flush()
        layout.layout(fixture.runtime.root, in: CGSize(width: 306, height: 300))
        let nodes = elementsById(fixture.runtime)
        let primary = try XCTUnwrap(nodes["primary"])
        let secondary = try XCTUnwrap(nodes["secondary"])
        XCTAssertEqual(primary.frame.minX - secondary.frame.maxX, 10)

        fixture.push(record(
            revision: 3, ok: "Confirm operation", hasSecond: true, second: "Cancel", textWidths: (114, 44)
        ))
        _ = fixture.runtime.flush()
        layout.layout(fixture.runtime.root, in: CGSize(width: 306, height: 300))
        let defaultNodes = elementsById(fixture.runtime)
        XCTAssertEqual(try XCTUnwrap(defaultNodes["primary"]).frame.minX, 161)
        XCTAssertEqual(try XCTUnwrap(defaultNodes["secondary"]).frame.width, 131)
    }

    func testAlertRendersDisclaimerAndConfirms() throws {
        let env = try makeRuntime(initial: record(disclaimer: "Cannot be undone"))
        let ids = elementsById(env.runtime)
        XCTAssertNotNil(ids["info"])
        XCTAssertNotNil(ids["disclaimer"])
        XCTAssertNotNil(ids["primary"])
        XCTAssertNil(ids["secondary"])

        let primary = try XCTUnwrap(ids["primary"])
        env.runtime.perform(action: try XCTUnwrap(primary.style.onTap), on: primary)
        XCTAssertEqual(env.calls(), ["done"])
        XCTAssertEqual(env.doneValues(), [.record(["action": .string("confirm"), "selected": .list([])])])
    }

    func testConfirmSecondaryCancelAndThirdModes() throws {
        let cancelEnv = try makeRuntime(initial: record(hasSecond: true, second: "Cancel", isThird: false))
        let cancelIds = elementsById(cancelEnv.runtime)
        let secondary = try XCTUnwrap(cancelIds["secondary"])
        cancelEnv.runtime.perform(action: try XCTUnwrap(secondary.style.onTap), on: secondary)
        XCTAssertEqual(cancelEnv.calls(), ["done"])
        XCTAssertEqual(cancelEnv.doneValues(), [.record(["action": .string("cancel")])])

        let thirdEnv = try makeRuntime(initial: record(hasSecond: true, second: "Close Anyway", isThird: true))
        let thirdIds = elementsById(thirdEnv.runtime)
        let thirdButton = try XCTUnwrap(thirdIds["secondary"])
        thirdEnv.runtime.perform(action: try XCTUnwrap(thirdButton.style.onTap), on: thirdButton)
        XCTAssertEqual(thirdEnv.calls(), ["done"])
        XCTAssertEqual(thirdEnv.doneValues(), [.record(["action": .string("third")])])
    }

    func testMandatoryOptionsGatePrimaryDescriptionAndUncheckEverything() throws {
        let env = try makeRuntime(initial: record(
            options: [
                option("First", selected: true, mandatory: false, uncheckEverything: true),
                option("Accept Terms", selected: false, mandatory: true),
            ],
            descSpans: [.record(["text": .string("Ready to continue")])],
            descOnlyWhenEnabled: true,
            hasSecond: true,
            second: "Cancel",
            stacksButtons: true
        ))

        var ids = elementsById(env.runtime)
        XCTAssertTrue(try XCTUnwrap(ids["primary"]).style.disabled)
        XCTAssertNil(ids["description"])

        _ = env.runtime.handle("key", [.string("return")])
        XCTAssertEqual(env.calls(), ["beep"])

        _ = env.runtime.handle("key", [.string("delete")])
        XCTAssertEqual(env.calls(), ["beep", "pass"])

        let opt1 = try XCTUnwrap(ids["option.1"])
        env.runtime.perform(action: try XCTUnwrap(opt1.style.onTap), on: opt1)
        _ = env.runtime.flush()
        ids = elementsById(env.runtime)
        XCTAssertFalse(try XCTUnwrap(ids["primary"]).style.disabled)
        XCTAssertNotNil(ids["description"])

        let opt0 = try XCTUnwrap(ids["option.0"])
        env.runtime.perform(action: try XCTUnwrap(opt0.style.onTap), on: opt0)
        _ = env.runtime.flush()
        ids = elementsById(env.runtime)
        XCTAssertTrue(try XCTUnwrap(ids["primary"]).style.disabled)
        XCTAssertNil(ids["description"])

        let opt1Again = try XCTUnwrap(ids["option.1"])
        env.runtime.perform(action: try XCTUnwrap(opt1Again.style.onTap), on: opt1Again)
        _ = env.runtime.flush()
        ids = elementsById(env.runtime)
        let primary = try XCTUnwrap(ids["primary"])
        env.runtime.perform(action: try XCTUnwrap(primary.style.onTap), on: primary)
        XCTAssertEqual(env.doneValues(), [.record(["action": .string("confirm"), "selected": .list([.bool(false), .bool(true)])])])
    }

    func testCustomHeaderAndFootersRemainMountedThroughConfirmation() throws {
        let env = try makeRuntime(initial: record(headerKey: "modalAlert:header:0", footerKey: "modalAlert:footer:0", footer1Key: "modalAlert:footer1:0"))
        let ids = elementsById(env.runtime)
        XCTAssertNotNil(ids["header"])
        XCTAssertNotNil(ids["footer"])
        XCTAssertNotNil(ids["footer1"])

        _ = env.runtime.handle("primary", [])
        _ = env.runtime.handle("primary", [])
        XCTAssertEqual(env.calls(), ["done"])
        XCTAssertEqual(env.doneValues(), [.record(["action": .string("confirm"), "selected": .list([])])])
    }

    func testOwnershipTransferHeaderUsesLoomImagesAndPreservesConfirmation() throws {
        let peers: Value = .record([
            "from": .record(["image": "peer:1", "user": .record(["firstName": "Alice"])]),
            "to": .record(["image": "peer:2", "user": .record(["lastName": "Bob"])]),
        ])
        let env = try makeRuntime(initial: record(options: [option("Appoint another owner")], ownershipTransfer: peers))
        let header = try XCTUnwrap(elementsById(env.runtime)["header"])
        LayoutEngine(measurer: FixedMeasurer()).layout(env.runtime.root, in: CGSize(width: 600, height: 500))
        XCTAssertEqual(header.frame.size, CGSize(width: 600, height: 55))
        XCTAssertEqual(header.style.accessibilityLabel, "Alice → Bob")
        XCTAssertEqual(header.children.first?.style.height, 55)
        let portraits = try XCTUnwrap(header.children.first).children
        XCTAssertEqual(portraits.map { $0.style.image }, ["peer:1", "icon.affiliateChevron", "peer:2"])
        XCTAssertEqual(portraits.first?.style.width, 45)
        XCTAssertEqual(portraits.last?.style.width, 45)

        _ = env.runtime.handle("toggleOption", [.int(0)])
        _ = env.runtime.handle("primary", [])
        XCTAssertEqual(env.doneValues(), [.record(["action": "confirm", "selected": .list([.bool(true)])])])
    }

    func testFooterNoteIsShownWithOrWithoutATable() throws {
        let note: Value = .record([
            "spans": .list([.record(["text": "Network fee", "size": 12, "color": "secondary"])]),
            "top": .double(7.5),
            "bottom": .double(7.5),
            "alignment": .int(NSTextAlignment.center.rawValue),
        ])
        for key in ["", "modalAlert:footer:0"] {
            let env = try makeRuntime(initial: record(footerKey: key, footerNote: note))
            let ids = elementsById(env.runtime)
            XCTAssertEqual(ids["footer"] != nil, !key.isEmpty)
            let text = try XCTUnwrap(ids["footerNote"])
            XCTAssertEqual(text.style.textAlign, .center)
            XCTAssertEqual(text.style.padding.top, 7.5)
            XCTAssertEqual(text.style.padding.bottom, 7.5)
        }
    }

    func testModalAlertRequiresAppTrust() throws {
        XCTAssertThrowsError(try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
    }

    func testLinkActionsRespectCloseOnInfoLink() throws {
        let markdownEnv = try makeRuntime(initial: record(
            infoSpans: [.record(["text": .string("FAQ"), "link": .string("link:0")])],
            options: [option("Terms", selected: false, link: "link:1")]
        ))
        let mdIds = elementsById(markdownEnv.runtime)
        let option = try XCTUnwrap(mdIds["option.0"]?.children.first { $0.style.onLink != nil })
        markdownEnv.runtime.perform(action: try XCTUnwrap(option.style.onLink), on: option, arguments: [.string("link:1")])
        let mdInfo = try XCTUnwrap(mdIds["info"])
        markdownEnv.runtime.perform(action: try XCTUnwrap(mdInfo.style.onLink), on: mdInfo, arguments: [.string("link:0")])
        XCTAssertEqual(markdownEnv.calls(), ["openLink:link:1", "openLink:link:0", "closeModals"])

        let attrEnv = try makeRuntime(initial: record(
            infoSpans: [.record(["text": .string("Details"), "link": .string("link:0")])],
            attributedInfo: true
        ))
        let attrIds = elementsById(attrEnv.runtime)
        let attrInfo = try XCTUnwrap(attrIds["info"])
        attrEnv.runtime.perform(action: try XCTUnwrap(attrInfo.style.onLink), on: attrInfo, arguments: [.string("link:0")])
        XCTAssertEqual(attrEnv.calls(), ["openLink:link:0"])
    }

    func testThemeRefreshPreservesOptionSelectionWhileRevisionBumpResets() throws {
        let env = try makeRuntime(initial: record(
            revision: 1,
            options: [option("Agree", selected: false, mandatory: true)]
        ))
        var ids = elementsById(env.runtime)
        let opt0 = try XCTUnwrap(ids["option.0"])
        env.runtime.perform(action: try XCTUnwrap(opt0.style.onTap), on: opt0)
        _ = env.runtime.flush()
        XCTAssertFalse(try XCTUnwrap(elementsById(env.runtime)["primary"]).style.disabled)

        env.push(record(revision: 1, options: [option("Agree", selected: false, mandatory: true)]))
        _ = env.runtime.flush()
        XCTAssertFalse(try XCTUnwrap(elementsById(env.runtime)["primary"]).style.disabled)

        env.push(record(revision: 2, options: [option("Agree", selected: false, mandatory: true)]))
        _ = env.runtime.flush()
        ids = elementsById(env.runtime)
        XCTAssertTrue(try XCTUnwrap(ids["primary"]).style.disabled)
    }

    func testReturnConfirmsWithInitialSelectionOnlyOnce() throws {
        let env = try makeRuntime(initial: record(
            options: [option("Delete for everyone", selected: true), option("Report", selected: false)],
            hasSecond: true,
            second: "Cancel"
        ))
        let ids = elementsById(env.runtime)
        XCTAssertNotNil(ids["primary"])
        XCTAssertNotNil(ids["secondary"])
        XCTAssertFalse(try XCTUnwrap(ids["primary"]).style.disabled)

        _ = env.runtime.handle("key", [.string("return")])
        XCTAssertEqual(env.calls(), ["done"])
        XCTAssertEqual(env.doneValues(), [.record(["action": .string("confirm"), "selected": .list([.bool(true), .bool(false)])])])

        let primary = try XCTUnwrap(ids["primary"])
        env.runtime.perform(action: try XCTUnwrap(primary.style.onTap), on: primary)
        _ = env.runtime.handle("secondary", [])
        _ = env.runtime.handle("key", [.string("return")])
        XCTAssertEqual(env.calls(), ["done"])
        XCTAssertEqual(env.doneValues().count, 1)
    }

    func testEscapePassesToModalAndSecondaryNeedsConfirmMode() throws {
        let env = try makeRuntime(initial: record())
        _ = env.runtime.handle("key", [.string("escape")])
        XCTAssertEqual(env.calls(), ["pass"])
        _ = env.runtime.handle("secondary", [])
        XCTAssertEqual(env.calls(), ["pass"])
        XCTAssertTrue(env.doneValues().isEmpty)
    }

    func testOptionalSectionsFollowData() throws {
        let env = try makeRuntime(initial: record(
            infoSpans: [],
            options: [option("Agree", selected: false, mandatory: true)],
            descSpans: [.record(["text": .string("Always visible")])],
            descOnlyWhenEnabled: false,
            footerKey: "modalAlert:footer:0"
        ))
        let ids = elementsById(env.runtime)
        XCTAssertNil(ids["info"])
        XCTAssertNil(ids["disclaimer"])
        XCTAssertNil(ids["header"])
        XCTAssertNil(ids["footer1"])
        XCTAssertNotNil(ids["footer"])
        XCTAssertNotNil(ids["description"])
        XCTAssertTrue(try XCTUnwrap(ids["primary"]).style.disabled)
    }
}
