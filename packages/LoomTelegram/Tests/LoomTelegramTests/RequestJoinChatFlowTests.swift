import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class RequestJoinChatFlowTests: XCTestCase {
    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Calls {
        var items: [Call] = []
    }

    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String { key }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            guard let count = args.first?.asInt, let grouped = args.last?.asString else { return nil }
            switch key {
            case "Peer.Status.Subscribers_other":
                return count == 1 ? "\(grouped) subscriber" : "\(grouped) subscribers"
            case "Peer.Status.Member_other":
                return count == 1 ? "\(grouped) member" : "\(grouped) members"
            default:
                return nil
            }
        }
    }

    private func screen(_ calls: Calls, state: [String: Value] = [:]) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.requestJoin.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("format.number") { args in args[0] == .int(12_345) ? .string("12,345") : .string(args[0].text) }
        for name in ["ui.done", "ui.toast", "ui.info", "inviteJoin.request", "inviteJoin.openDestination", "inviteJoin.openChannelLimit"] {
            libraries.implementAction(name) { args, _ in calls.items.append(Call(name, args)) }
        }
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["button"], .string("RequestJoin.Button"))
        XCTAssertEqual(doc.meta["closeButton"], .bool(true))
        XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
        XCTAssertEqual(doc.meta["analytics"], .string("link.join_request"))
        let runtime = LoomRuntime(document: doc, environment: Localization(), initialState: state, libraries: libraries, trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func elements(_ root: Element) -> [Element] {
        [root] + root.children.flatMap(elements)
    }

    private func row(_ id: String, _ runtime: LoomRuntime) throws -> Element {
        try XCTUnwrap(elements(runtime.root).first { $0.style.id == id })
    }

    func testBroadcastPreviewShowsGroupedSubscribersAboutAndHighestPriorityBadge() throws {
        let runtime = try screen(Calls(), state: [
            "name": .string("Announcements"), "participants": .int(12_345), "about": .string("Public updates"),
            "channel": .bool(true), "broadcast": .bool(true), "scam": .bool(true), "fake": .bool(true), "verified": .bool(true),
        ])
        let preview = try row("preview", runtime)
        XCTAssertNil(preview.style.onTap)
        XCTAssertEqual(preview.style.accessibilityLabel, "Announcements")
        XCTAssertEqual(preview.style.accessibilityValue, .string("Mark.Scam, 12,345 subscribers, Public updates"))
        XCTAssertEqual(elements(preview).filter { $0.kind == .image }.map { $0.style.image }, ["inviteJoin:avatar", "icon.scam"])
        XCTAssertEqual(elements(preview).filter { $0.kind == .text }.map { $0.style.text }, ["Announcements", "12,345 subscribers", "Public updates"])
        let description = try row("description", runtime)
        XCTAssertNil(description.style.onTap)
        XCTAssertEqual(description.style.text, "RequestJoin.Desc.Channel")
    }

    func testGroupAndNonBroadcastChannelShowMembers() throws {
        for channel in [false, true] {
            let runtime = try screen(Calls(), state: ["name": .string("Community"), "participants": .int(1), "channel": .bool(channel)])
            let preview = try row("preview", runtime)
            XCTAssertEqual(elements(preview).filter { $0.kind == .text }.map { $0.style.text }, ["Community", "1 member"])
            XCTAssertEqual(elements(preview).filter { $0.kind == .image }.map { $0.style.image }, ["inviteJoin:avatar"])
            XCTAssertEqual(try row("description", runtime).style.text, channel ? "RequestJoin.Desc.Channel" : "RequestJoin.Desc.Group")
        }
    }

    func testPrimaryClosesBeforeSubmittingOnceAndDelayedApprovalShowsNotice() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(runtime.value(of: "phase"), .string("submitted"))
        let submission = [Call("ui.done"), Call("inviteJoin.request", [.string("joinFinished")])]
        XCTAssertEqual(calls.items, submission)
        XCTAssertTrue(runtime.handle("joinFinished", [.string("requestSent")]))
        XCTAssertTrue(runtime.handle("joinFinished", [.string("requestSent")]))
        XCTAssertEqual(calls.items, submission + [Call("ui.toast", [.string("RequestJoin.Sent")])])
        XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
    }

    func testCloseOnlyDismissesAndIgnoresLateEvents() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("joinFinished", [.string("joined")]))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.items, [Call("ui.done")])
        XCTAssertEqual(runtime.value(of: "phase"), .string("cancelled"))
    }

    func testJoinResultForwardingAndRecovery() throws {
        let statuses: [(String, Call?)] = [
            ("joined", Call("inviteJoin.openDestination")),
            ("tooMuchJoined", Call("inviteJoin.openChannelLimit")),
            ("tooMuchUsers", Call("ui.info", [.string("Group.UsersTooMuchError")])),
            ("flood", Call("ui.info", [.string("JoinLink.FloodError")])),
            ("generic", Call("ui.info", [.string("UnknownError")])),
            ("empty", nil),
        ]
        for (status, expected) in statuses {
            let calls = Calls()
            let runtime = try screen(calls)
            XCTAssertTrue(runtime.handle("primary"))
            XCTAssertTrue(runtime.handle("joinFinished", [.string(status)]))
            XCTAssertEqual(calls.items, [Call("ui.done"), Call("inviteJoin.request", [.string("joinFinished")])] + (expected.map { [$0] } ?? []), status)
            XCTAssertEqual(runtime.value(of: "phase"), .string("finished"), status)
        }
    }
}
