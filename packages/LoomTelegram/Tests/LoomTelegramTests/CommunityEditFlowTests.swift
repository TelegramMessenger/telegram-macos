import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class CommunityEditFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the title input (limit 128) shakes on an empty trimmed title; Done with nothing changed just closes: testValidationAndUnchangedTitle, testTitleCounterMatchesLegacyThreshold",
        "Done saves only the changed fields (updatePeerTitle, the banManageLinkedPeers default right) and closes on success; a failure shows CommunityEdit.SomethingWentWrong and keeps the draft: testDraftSurvivesRefreshAndSaveCanRetry, testSavingOneFieldPassesNilForTheOther",
        "who can add chats: All Members or Only Admins, disabled while saving: testSavingOneFieldPassesNilForTheOther",
        "Administrators (count), Pending Requests (badge, only with requests) and Removed Users (count) open their screens; Add Chat to Community shows under the community_peers_limit and picks a chat for CommunityAddController: testManagementRowsAndChatLimit",
        "a linked chat opens on click; its right click (admins) offers Remove from Community, confirmed, then unlinks and alerts on failure: testUnlinkRequiresMenuConfirmationAndRechecksPermissions",
        "Delete Community (creator only) confirms, deletes and closes; a failure alerts: testDeleteIsCreatorOnlyAndClosesOnSuccess",
        "the 90 pt photo (PeerInfoPhotoEditableView: dimmed camera overlay, 30 pt corners) picks a photo; while uploading the label reads Updating Photo in grey, the picked photo shows under the overlay with the progress ring, and a click on the photo cancels; a click on the row outside the photo picks again; an upload error alerts: testPhotoCanBePickedAndUploadCanBeCancelled",
    ]

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Environment: LoomEnvironment {
        var deletedUser = "Deleted Account"

        func localized(_ key: String) -> String {
            key == "Peer.DeletedUser" ? deletedUser : key
        }
    }

    private final class Screen {
        private final class Recorder {
            var publish: ((Value) -> Void)?
            var calls: [Call] = []
        }

        let runtime: LoomRuntime
        private let recorder: Recorder
        var calls: [Call] { recorder.calls }

        init(environment: LoomEnvironment? = nil) throws {
            let recorder = Recorder()
            self.recorder = recorder
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let file = root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.edit.loom")
            let libraries = LoomTelegramLibraries.registry()
            let document = try LoomCompiler.compile(String(contentsOf: file, encoding: .utf8),
                                                    prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
            libraries.implementSource("communityEdit.state") { [weak recorder] _, _, update in
                recorder?.publish = update
                return {}
            }
            for name in ["save", "openAdmins", "openPendingRequests", "openRemovedUsers", "pickChat", "openAddChat",
                         "removeChat", "deleteCommunity", "pickPhoto", "cancelPhotoUpload"] {
                libraries.implementAction("communityEdit." + name) { [weak recorder] args, _ in recorder?.calls.append(Call(name, args)) }
            }
            for name in ["ui.done", "ui.shake", "ui.info", "ui.confirm", "ui.menu", "navigate.chat"] {
                libraries.implementAction(name) { [weak recorder] args, _ in recorder?.calls.append(Call(name, args)) }
            }
            runtime = LoomRuntime(document: try Document(data: document.encoded()), environment: environment, libraries: libraries, trust: .app)
            runtime.activateSources()
        }

        func update(community: [String: Value] = [:], cached: [String: Value] = [:], limit: Int = 100, upload: Value = .null, localizationRevision: Int = 0) {
            let peer: [String: Value] = [
                "title": "Design Community", "avatar": "peer:101", "photoCount": .int(0),
                "isCreator": .bool(true), "adminRights": .null, "banManageLinkedPeers": .null,
            ]
            let cache: [String: Value] = [
                "adminsCount": .int(2), "pendingRequests": .int(5), "kickedCount": .int(3),
                "links": .list([
                    .record(["id": "111", "avatar": "peer:111", "title": "Core Team", "memberCount": .int(48), "visible": .bool(false)]),
                    .record(["id": "222", "avatar": "peer:222", "title": "Release Notes", "memberCount": .null, "visible": .null]),
                ]),
            ]
            recorder.publish?(.record([
                "community": .record(peer.merging(community) { _, new in new }),
                "cached": .record(cache.merging(cached) { _, new in new }),
                "stackScale": .double(1.5), "limit": .int(limit), "upload": upload,
                "localizationRevision": .int(localizationRevision),
            ]))
            _ = runtime.flush()
        }

        func row(_ id: String) -> Element? {
            runtime.realizeFixtureRows()
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(row(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func menu(_ id: String) throws {
            let row = try XCTUnwrap(row(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onMenu), on: row)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }
    }

    func testValidationAndUnchangedTitle() throws {
        let screen = try Screen()
        screen.update()
        XCTAssertEqual(screen.runtime.value(of: "title"), "Design Community")
        screen.runtime.set("title", " \n ")
        screen.event("done")
        screen.runtime.set("title", " Design Community ")
        screen.event("done")
        XCTAssertEqual(screen.calls, [Call("ui.shake", ["title"]), Call("ui.done")])
    }

    func testTitleCounterMatchesLegacyThreshold() throws {
        let screen = try Screen()
        screen.update()
        func hasCounter(_ text: String, in element: Element) -> Bool {
            (element.kind == .text && element.style.text == text) || element.children.contains { hasCounter(text, in: $0) }
        }
        screen.runtime.set("title", .string(String(repeating: "A", count: 83)))
        _ = screen.runtime.flush()
        XCTAssertFalse(hasCounter("45", in: screen.runtime.root))
        screen.runtime.set("title", .string(String(repeating: "A", count: 84)))
        _ = screen.runtime.flush()
        XCTAssertTrue(hasCounter("44", in: screen.runtime.root))
        screen.runtime.set("title", .string(String(repeating: "A", count: 128)))
        _ = screen.runtime.flush()
        XCTAssertFalse(hasCounter("0", in: screen.runtime.root))
        screen.runtime.set("title", .string(String(repeating: "A", count: 129)))
        _ = screen.runtime.flush()
        XCTAssertTrue(hasCounter("-1", in: screen.runtime.root))
    }

    func testDraftSurvivesRefreshAndSaveCanRetry() throws {
        let screen = try Screen()
        screen.update()
        screen.update(community: ["title": "Studio"])
        XCTAssertEqual(screen.runtime.value(of: "title"), "Studio")
        try screen.tap("mode_admins")
        screen.runtime.set("title", "  Design Studio  ")
        screen.update(community: ["title": "New Community"], cached: ["pendingRequests": .int(1)])
        XCTAssertEqual(screen.runtime.value(of: "title"), "  Design Studio  ")
        XCTAssertEqual(screen.runtime.value(of: "adminsOnly"), .bool(true))

        screen.event("done")
        screen.event("done")
        try screen.tap("mode_all")
        XCTAssertEqual(screen.runtime.value(of: "saving"), .bool(true))
        XCTAssertEqual(screen.runtime.value(of: "adminsOnly"), .bool(true))
        screen.event("communityEditSaved", [.bool(false)])
        XCTAssertEqual(screen.runtime.value(of: "saving"), .bool(false))
        screen.event("done")
        screen.event("communityEditSaved", [.bool(true)])
        XCTAssertEqual(screen.calls, [
            Call("save", ["Design Studio", .bool(true)]),
            Call("ui.info", ["CommunityEdit.SomethingWentWrong"]),
            Call("save", ["Design Studio", .bool(true)]),
            Call("ui.done")
        ])
        XCTAssertEqual(screen.runtime.value(of: "saving"), .bool(false))
    }

    func testEquivalentUpdatesDoNotResyncARestoredDraft() throws {
        let screen = try Screen()
        screen.update()
        screen.runtime.set("title", "Draft")
        screen.update(community: ["title": "Updated Community", "photoCount": .int(1)])
        screen.runtime.set("title", "Design Community")

        screen.update(community: ["title": "Updated Community", "photoCount": .int(2)])
        XCTAssertEqual(screen.runtime.value(of: "title"), "Design Community")

        screen.update(community: ["title": "Updated Community", "photoCount": .int(2)], cached: ["pendingRequests": .int(1)])
        XCTAssertEqual(screen.runtime.value(of: "title"), "Updated Community")
    }

    func testFallbackNamesUseTheLocalizationOfTheirSourceUpdate() throws {
        let environment = Environment()
        let screen = try Screen(environment: environment)
        let links = Value.list([.record(["id": "111", "avatar": "peer:111", "user": .record(["anonymous": .bool(false)])])])
        func chatTexts() -> [String] {
            var texts: [String] = []
            screen.row("111")?.forEachDescendant { if $0.kind == .text { texts.append($0.style.text) } }
            return texts
        }
        screen.update(cached: ["links": links])
        XCTAssertTrue(chatTexts().contains("Deleted Account"))

        environment.deletedUser = "Removed Account"
        screen.runtime.refreshEnvironment()
        _ = screen.runtime.flush()
        XCTAssertTrue(chatTexts().contains("Deleted Account"))

        screen.update(cached: ["links": links], localizationRevision: 1)
        XCTAssertTrue(chatTexts().contains("Removed Account"))
    }

    func testSavingOneFieldPassesNilForTheOther() throws {
        let screen = try Screen()
        screen.update(community: ["banManageLinkedPeers": .bool(true)])
        try screen.tap("mode_all")
        screen.event("done")
        XCTAssertEqual(screen.calls, [Call("save", [.null, .bool(false)])])

        let titleOnly = try Screen()
        titleOnly.update()
        titleOnly.runtime.set("title", "Studio")
        titleOnly.event("done")
        XCTAssertEqual(titleOnly.calls, [Call("save", ["Studio", .null])])
    }

    func testManagementRowsAndChatLimit() throws {
        let screen = try Screen()
        screen.update()
        for id in ["admins", "pending", "removed", "add_chat", "111"] {
            try screen.tap(id)
        }
        screen.event("communityEditChatPicked", ["333"])
        screen.update(cached: ["pendingRequests": .int(0)], limit: 2)
        XCTAssertNil(screen.row("add_chat"))
        XCTAssertNil(screen.row("pending"))
        screen.event("communityEditChatPicked", ["444"])
        XCTAssertEqual(screen.calls, [
            Call("openAdmins"), Call("openPendingRequests"), Call("openRemovedUsers"),
            Call("pickChat", ["CommunityEdit.AddAChatToCommunity"]), Call("navigate.chat", ["111"]), Call("openAddChat", ["333"])
        ])
    }

    func testUnlinkRequiresMenuConfirmationAndRechecksPermissions() throws {
        let screen = try Screen()
        screen.update()
        try screen.menu("111")
        screen.event("chatMenu", ["111"])
        XCTAssertEqual(screen.calls, [
            Call("ui.menu", ["chatMenu", .list([.record([
                "id": "111", "title": "CommunityEdit.RemoveFromCommunity", "icon": "menu_delete", "destructive": .bool(true)
            ])])]),
            Call("ui.confirm", ["removeConfirmed", .null, "CommunityEdit.RemoveChatConfirm", "CommunityEdit.Remove"])
        ])
        screen.event("removeConfirmed")
        screen.event("removeConfirmed")
        XCTAssertEqual(screen.calls.last, Call("removeChat", ["111"]))
        XCTAssertEqual(screen.calls.count, 3)
        XCTAssertEqual(screen.runtime.value(of: "removing"), .list(["111"]))
        screen.event("communityEditRemoved", ["111", .bool(false)])
        XCTAssertEqual(screen.runtime.value(of: "removing"), .list([]))
        XCTAssertEqual(screen.calls.last, Call("ui.info", ["CommunityEdit.SomethingWentWrong"]))

        screen.event("chatMenu", ["222"])
        screen.update(community: ["isCreator": .bool(false)])
        screen.event("removeConfirmed")
        try screen.menu("222")
        XCTAssertEqual(screen.calls.count, 5)
        XCTAssertEqual(screen.runtime.value(of: "removeTarget"), "")
    }

    func testDeleteIsCreatorOnlyAndClosesOnSuccess() throws {
        let screen = try Screen()
        screen.update(community: ["isCreator": .bool(false), "adminRights": .int(1)])
        XCTAssertNil(screen.row("delete"))
        screen.event("deleteConfirmed")
        XCTAssertTrue(screen.calls.isEmpty)

        screen.update()
        try screen.tap("delete")
        screen.event("deleteConfirmed")
        screen.event("done")
        XCTAssertEqual(screen.runtime.value(of: "deleting"), .bool(true))
        screen.event("communityEditDeleted", [.bool(false)])
        XCTAssertEqual(screen.runtime.value(of: "deleting"), .bool(false))
        screen.event("deleteConfirmed")
        screen.event("communityEditDeleted", [.bool(true)])
        XCTAssertEqual(screen.calls, [
            Call("ui.confirm", ["deleteConfirmed", "CommunityEdit.DeleteCommunity", "CommunityEdit.DeleteCommunityConfirm", "CommunityEdit.Delete"]),
            Call("deleteCommunity"), Call("ui.info", ["CommunityEdit.SomethingWentWrong"]), Call("deleteCommunity"), Call("ui.done")
        ])
        XCTAssertEqual(screen.runtime.value(of: "deleting"), .bool(false))
    }

    func testPhotoCanBePickedAndUploadCanBeCancelled() throws {
        let screen = try Screen()
        screen.update()
        func all(_ match: (Element) -> Bool) -> [Element] {
            var out: [Element] = []
            screen.runtime.root.forEachDescendant { if match($0) { out.append($0) } }
            return out
        }
        XCTAssertTrue(all { $0.kind == .radialProgress }.isEmpty)
        XCTAssertEqual(screen.row("photo")?.style.cornerRadius, 30)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "icon.communityAvatarStack" }.count, 1)
        XCTAssertEqual(screen.row("photo_stack")?.style.width, 135)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "icon.profileEditPhoto" }.count, 1)
        try screen.tap("photo")
        screen.update(upload: .record(["progress": .double(0.25), "image": "picked:3"]))
        XCTAssertEqual(all { $0.kind == .radialProgress }.count, 1)
        XCTAssertEqual(all { $0.kind == .image && $0.style.image == "picked:3" }.count, 1)
        XCTAssertTrue(all { $0.kind == .text && $0.style.text == "CommunityEdit.UpdatingPhoto" }.count == 1)
        try screen.tap("photo")
        try screen.tap("photo_row")
        screen.event("communityEditPhotoFailed")
        XCTAssertEqual(screen.calls, [Call("pickPhoto"), Call("cancelPhotoUpload"), Call("pickPhoto"), Call("ui.info", ["CommunityEdit.SomethingWentWrong"])])
    }
}
