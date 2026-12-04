import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class InviteEditFlowTests: XCTestCase {
    private final class Calls {
        var entries: [String] = []
        var saved: [Value] = []
        var updatePeer: ((Value) -> Void)?
    }

    private let never = 2147483647

    private func screen(state: [String: Value] = [:], maxFee: Int = 2500, loadPeer: Bool = true) throws -> (LoomRuntime, Calls) {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let sourceURL = root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.edit.loom")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("inviteEdit.peer") { _, _, update in
            calls.updatePeer = update
            if loadPeer { update(.record(["ready": .bool(true), "isPublic": .bool(false)])) }
            return {}
        }
        libraries.implementSource("inviteEdit.maxFee") { _, _, update in
            update(.int(maxFee))
            return {}
        }
        libraries.implement("inviteEdit.usd") { args in .string("usd \(args.first?.asInt ?? -1)") }
        libraries.implement("inviteEdit.number") { args in .string("n\(args.first?.asInt ?? -1)") }
        libraries.implement("inviteEdit.expiry") { args in .string("in \(args.first?.asInt ?? -1)") }
        for name in ["inviteEdit.pickDate", "inviteEdit.pickCount", "ui.shake", "navigate.link"] {
            libraries.implementAction(name) { args, _ in calls.entries.append(([name] + args.map { $0.text }).joined(separator: " ")) }
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.entries.append("ui.done")
            calls.saved.append(args.first ?? .null)
        }

        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let binary = document.encoded()
        XCTAssertEqual(binary, try LoomScreenBuild.binary(at: sourceURL.deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["analytics"], .string("peer_info.invite_links.editor"))
        let runtime = try LoomRuntime(document: Document(data: binary), initialState: state, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return (runtime, calls)
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(find(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
    }

    private func select(_ index: Int, on id: String, in runtime: LoomRuntime) throws {
        let slider = try XCTUnwrap(find(id, in: runtime), id)
        runtime.perform(action: try XCTUnwrap(slider.style.onChange, id), on: slider, arguments: [.int(index)])
    }

    private func find(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func texts(in runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        var out: [String] = []
        func visit(_ element: Element) {
            if element.kind == .text, !element.style.text.isEmpty { out.append(element.style.text) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return out
    }

    private func typeFee(_ value: String, in runtime: LoomRuntime) throws {
        runtime.writeBinding(try XCTUnwrap(find("fee", in: runtime)), .string(value), newValue: .record(["text": .string(value), "entities": .list([])]))
        _ = runtime.flush()
    }

    private func saved(_ calls: Calls) throws -> LoomRecord {
        let result = try XCTUnwrap(calls.saved.last)
        guard case let .record(record) = result else {
            XCTFail("Expected an invite record, got \(result)")
            return LoomRecord()
        }
        return record
    }

    func testNewLinkShowsUnlimitedStepsAndSavesTheDefaults() throws {
        let (runtime, calls) = try screen()
        let shown = texts(in: runtime)
        XCTAssertTrue(shown.contains("EditInvitation.Never"))
        XCTAssertTrue(shown.contains("EditInvitation.Unlimited"))
        XCTAssertNil(find("fee", in: runtime))
        XCTAssertNotNil(find("period", in: runtime))
        XCTAssertNotNil(find("uses", in: runtime))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.entries, ["ui.done"])
        XCTAssertEqual(runtime.value(of: "heading"), .string("EditInvitation.NewTitle"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("EditInvitation.OK.Create")]))
        let record = try saved(calls)
        XCTAssertEqual(record["date"], .int(never))
        XCTAssertEqual(record["count"], .int(never))
        XCTAssertEqual(record["approval"], .bool(false))
        XCTAssertEqual(record["fee"], .null)
        XCTAssertEqual(record["title"], .string(""))
    }

    func testSlidersPickStepsAndCustomValuesReplaceTheNearestLowerStep() throws {
        let (runtime, calls) = try screen()
        try select(1, on: "period", in: runtime)
        XCTAssertEqual(runtime.value(of: "expires"), .int(86400))
        try select(2, on: "uses", in: runtime)
        XCTAssertEqual(runtime.value(of: "uses"), .int(50))
        XCTAssertTrue(runtime.handle("datePicked", [.int(3 * 86400)]))
        XCTAssertEqual(runtime.value(of: "expires"), .int(3 * 86400))
        XCTAssertTrue(texts(in: runtime).contains("in 259200"))
        try select(1, on: "period", in: runtime)
        XCTAssertEqual(runtime.value(of: "expires"), .int(3 * 86400))
        XCTAssertTrue(runtime.handle("countPicked", [.int(25)]))
        try select(1, on: "uses", in: runtime)
        XCTAssertEqual(runtime.value(of: "uses"), .int(25))
        XCTAssertTrue(runtime.handle("countPicked", [.null]))
        XCTAssertEqual(runtime.value(of: "uses"), .int(never))
        try tap("expiry", in: runtime)
        try tap("count", in: runtime)
        XCTAssertEqual(calls.entries, ["inviteEdit.pickDate datePicked 259200", "inviteEdit.pickCount countPicked \(never)"])
    }

    func testFeeSeedsFiveHundredClampsToTheMaximumAndDisablesApproval() throws {
        let (runtime, calls) = try screen(maxFee: 2500)
        try tap("approval", in: runtime)
        XCTAssertEqual(runtime.value(of: "approval"), .bool(true))
        XCTAssertNil(find("expiry", in: runtime))
        try tap("subscription", in: runtime)
        XCTAssertEqual(runtime.value(of: "fee"), .string("500"))
        XCTAssertNotNil(find("expiry", in: runtime))
        XCTAssertTrue(texts(in: runtime).contains("usd 500"))
        XCTAssertTrue(texts(in: runtime).contains("InviteLink.Sub.ReqApproval"))
        try tap("approval", in: runtime)
        XCTAssertEqual(runtime.value(of: "approval"), .bool(true))
        let field = try XCTUnwrap(find("fee", in: runtime))
        XCTAssertEqual(field.style.rich, .record(["transforms": .bool(false), "digits": .bool(true), "selectOnShake": .bool(false)]))
        XCTAssertFalse(field.style.disabled)
        try typeFee("1200", in: runtime)
        XCTAssertEqual(runtime.value(of: "fee"), .string("1200"))
        try typeFee("2501", in: runtime)
        XCTAssertEqual(runtime.value(of: "fee"), .string("2500"))
        try typeFee("", in: runtime)
        XCTAssertEqual(runtime.value(of: "fee"), .string(""))
        try typeFee("7 00 stars", in: runtime)
        XCTAssertTrue(runtime.handle("submit", [.string("fee")]))
        XCTAssertEqual(calls.entries, ["ui.shake fee", "ui.done"])
        let record = try saved(calls)
        XCTAssertEqual(record["fee"], .string("700"))
        XCTAssertEqual(record["approval"], .bool(false))
        try tap("subscription", in: runtime)
        XCTAssertEqual(runtime.value(of: "feeOn"), .bool(false))
    }

    func testAnExistingSubscriptionIsReadOnly() throws {
        let (runtime, calls) = try screen(state: ["isEditing": .bool(true), "feeOn": .bool(true), "fee": .string("300"), "expires": .int(3600), "tempDate": .int(3600)])
        let field = try XCTUnwrap(find("fee", in: runtime))
        XCTAssertTrue(field.style.disabled)
        XCTAssertEqual(field.style.opacity, 0.8)
        XCTAssertTrue(texts(in: runtime).contains("InviteLink.Sub.Info.Editing"))
        try tap("subscription", in: runtime)
        XCTAssertEqual(runtime.value(of: "feeOn"), .bool(true))
        XCTAssertEqual(runtime.value(of: "heading"), .string("EditInvitation.EditTitle"))
        XCTAssertEqual(runtime.value(of: "button"), .record(["title": .string("EditInvitation.OK.Save")]))
        XCTAssertEqual(calls.entries, [])
    }

    func testSaveWaitsForThePeerAndApprovalOmitsTheHiddenCount() throws {
        let (runtime, calls) = try screen(loadPeer: false)
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.saved.isEmpty)
        try XCTUnwrap(calls.updatePeer)(.record(["ready": .bool(true), "isPublic": .bool(false)]))
        XCTAssertEqual(runtime.value(of: "canSave"), .bool(true))
        try select(1, on: "uses", in: runtime)
        try tap("approval", in: runtime)
        XCTAssertEqual(runtime.value(of: "uses"), .int(10))
        XCTAssertNil(find("count", in: runtime))
        XCTAssertTrue(runtime.handle("primary"))
        let record = try saved(calls)
        XCTAssertEqual(record["approval"], .bool(true))
        XCTAssertEqual(record["count"], .int(never))
        XCTAssertEqual(calls.entries, ["ui.done"])
    }

    func testNewFeeRespectsALowerConfiguredMaximum() throws {
        let (runtime, calls) = try screen(maxFee: 300)
        try tap("subscription", in: runtime)
        XCTAssertEqual(runtime.value(of: "fee"), .string("300"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(try saved(calls)["fee"], .string("300"))
    }

    func testPublicChatsHideApprovalAndNeverSaveIt() throws {
        let (runtime, calls) = try screen(state: ["approval": .bool(true)])
        XCTAssertNotNil(find("approval", in: runtime))
        XCTAssertNil(find("expiry", in: runtime))
        try XCTUnwrap(calls.updatePeer)(.record(["ready": .bool(true), "isPublic": .bool(true)]))
        XCTAssertNil(find("approval", in: runtime))
        XCTAssertNotNil(find("expiry", in: runtime))
        XCTAssertTrue(runtime.handle("toggle", [.string("approval")]))
        XCTAssertTrue(runtime.handle("primary"))
        let record = try saved(calls)
        XCTAssertEqual(record["approval"], .bool(false))
        XCTAssertEqual(record["isPublic"], .bool(true))
    }

    func testFooterLinkOpensExternally() throws {
        let (runtime, calls) = try screen()
        XCTAssertTrue(runtime.handle("link", [.string("https://telegram.org/tos/stars")]))
        XCTAssertEqual(calls.entries, ["navigate.link https://telegram.org/tos/stars"])
    }
}
