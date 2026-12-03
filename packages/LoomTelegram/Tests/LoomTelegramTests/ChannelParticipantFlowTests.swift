import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (S-143):
// - Modal titled ChannelParticipant.Member, 350x350, close button in the left header, analytics screen peer_info.member
// - Nothing is shown until the peer view publishes the chat as a TelegramChannel (filter channel != nil)
// - Tag preview message renders the member with the current tag and owner/admin/none badge type
// - Tag input prefilled with the participant's rank, placeholder ChannelParticipant.AddTag, limited to 16 characters with emoji stripped
// - Footer reads TagDescSelf for the account peer, TagDescOther(member name) otherwise
// - Accept button reads RemoveTag when an existing tag is cleared, EditTag otherwise; Return triggers it
// - Save trims the tag; an unchanged tag just closes the modal
// - A changed tag calls updateChatRank (nil rank when empty) under the modal progress overlay
// - updateChatRank success closes the modal and toasts ChannelParticipant.TagUpdated
// - updateChatRank failure keeps the modal open and toasts ChannelParticipant.TagUpdateError
// - Permissions/promote/remove rows were disabled (`, false`) in legacy; channelParticipantModerationMenuItems moved unchanged to ChannelParticipantModerationMenu.swift

final class ChannelParticipantFlowTests: XCTestCase {
    private final class Calls {
        var readiness: ((Value) -> Void)?
        var saves: [[Value]] = []
        var completion: [String] = []
    }

    private func screen(initialTag: String = "", isSelf: Bool = false) throws -> (LoomRuntime, Calls) {
        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let file = packages.appendingPathComponent("PeerModerationUI/Sources/PeerModerationUI/Loom/channel.participant.loom")
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("channelParticipant.ready") { _, _, update in
            calls.readiness = update
            return { calls.readiness = nil }
        }
        libraries.implementAction("channelParticipant.saveTag") { args, _ in calls.saves.append(args) }
        libraries.implementAction("ui.done") { _, _ in calls.completion.append("done") }
        libraries.implementAction("ui.toast") { args, _ in calls.completion.append(args[0].text) }
        let source = try String(contentsOf: file, encoding: .utf8)
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        let runtime = LoomRuntime(document: document, initialState: [
            "initialTag": .string(initialTag),
            "tagInput": .string(initialTag),
            "memberName": .string("Bob"),
            "isSelf": .bool(isSelf),
        ], libraries: libraries, trust: .app)
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        runtime.activateSources()
        runtime.handle("appear")
        return (runtime, calls)
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var match: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { match = $0 } }
        return match
    }

    private func button(in runtime: LoomRuntime) -> LoomRecord {
        guard case let .record(button)? = runtime.value(of: "button") else { return [:] }
        return button
    }

    private func input(_ tag: String, in runtime: LoomRuntime) throws {
        let field = try XCTUnwrap(element("tag_input", in: runtime))
        runtime.writeBinding(field, .string(tag))
    }

    private func submit(in runtime: LoomRuntime) throws {
        let field = try XCTUnwrap(element("tag_input", in: runtime))
        runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field)
    }

    func testWaitsForChatThenClosesAnUnchangedTag() throws {
        let (runtime, calls) = try screen(initialTag: "Helper")
        XCTAssertNil(element("tag_input", in: runtime))
        XCTAssertEqual(button(in: runtime)["enabled"], .bool(false))
        runtime.handle("primary")
        XCTAssertTrue(calls.completion.isEmpty)

        try XCTUnwrap(calls.readiness)(.bool(true))
        XCTAssertEqual(element("tag_preview", in: runtime)?.style.image, "member-tag:Helper")
        XCTAssertEqual(element("tag_input", in: runtime)?.style.text, "Helper")
        XCTAssertEqual(element("tag_info", in: runtime)?.style.text, "ChannelParticipant.TagDescOther")
        XCTAssertEqual(button(in: runtime)["enabled"], .bool(true))
        runtime.handle("primary")
        XCTAssertEqual(calls.completion, ["done"])
        XCTAssertTrue(calls.saves.isEmpty)
    }

    func testFiltersThePreviewAndTrimsOnSave() throws {
        let (runtime, calls) = try screen(isSelf: true)
        try XCTUnwrap(calls.readiness)(.bool(true))
        XCTAssertEqual(element("tag_info", in: runtime)?.style.text, "ChannelParticipant.TagDescSelf")
        let raw = " 😀abcdefghi jklmn opqrst"
        try input(raw, in: runtime)
        XCTAssertEqual(runtime.value(of: "tagInput"), .string(" abcdefghi jklm"))
        XCTAssertEqual(element("tag_preview", in: runtime)?.style.image, "member-tag: abcdefghi jklm")

        try submit(in: runtime)
        runtime.handle("primary")
        XCTAssertEqual(calls.saves, [[.string("tagSaved"), .string("abcdefghi jklm")]])
        XCTAssertEqual(button(in: runtime)["enabled"], .bool(false))
        XCTAssertTrue(calls.completion.isEmpty)
        runtime.handle("tagSaved", [.string("success")])
        XCTAssertEqual(calls.completion, ["done", "ChannelParticipant.TagUpdated"])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
    }

    func testClearingOffersRemoveAndKeepsTheDraftOnFailureOrCancellation() throws {
        let (runtime, calls) = try screen(initialTag: "Helper")
        let publish = try XCTUnwrap(calls.readiness)
        publish(.bool(true))
        try input("   ", in: runtime)
        XCTAssertEqual(button(in: runtime)["title"], .string("ChannelParticipant.RemoveTag"))
        publish(.bool(true))
        XCTAssertEqual(element("tag_input", in: runtime)?.style.text, "   ")

        runtime.handle("primary")
        XCTAssertEqual(calls.saves, [[.string("tagSaved"), .string("")]])
        runtime.handle("tagSaved", [.string("error")])
        XCTAssertEqual(calls.completion, ["ChannelParticipant.TagUpdateError"])
        XCTAssertEqual(button(in: runtime)["enabled"], .bool(true))
        try submit(in: runtime)
        runtime.handle("tagSaved", [.string("cancelled")])
        XCTAssertEqual(calls.saves.count, 2)
        XCTAssertEqual(calls.completion, ["ChannelParticipant.TagUpdateError"])
        XCTAssertEqual(runtime.value(of: "saving"), .bool(false))
        XCTAssertEqual(runtime.value(of: "tagInput"), .string("   "))
    }

    func testModalMetaAndEditTitleForKeptOrChangedTags() throws {
        let (runtime, calls) = try screen(initialTag: "Helper")
        XCTAssertEqual(runtime.document.title, "ChannelParticipant.Member")
        XCTAssertEqual(runtime.document.meta["closeButton"], .bool(true))
        XCTAssertEqual(runtime.document.meta["analytics"], .string("peer_info.member"))
        XCTAssertEqual(button(in: runtime)["title"], .string("ChannelParticipant.EditTag"))
        try XCTUnwrap(calls.readiness)(.bool(true))
        try input("Admin", in: runtime)
        XCTAssertEqual(button(in: runtime)["title"], .string("ChannelParticipant.EditTag"))
        runtime.handle("primary")
        XCTAssertEqual(calls.saves, [[.string("tagSaved"), .string("Admin")]])
        runtime.handle("primary")
        XCTAssertEqual(calls.saves.count, 1)
    }
}
