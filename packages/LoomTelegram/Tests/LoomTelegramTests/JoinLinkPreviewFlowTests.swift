import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class JoinLinkPreviewFlowTests: XCTestCase {
    private final class Calls {
        var actions: [String] = []
        var results: [Value] = []
    }

    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String { key }

        func formatted(_ key: String, _ args: [Value]) -> String? {
            guard key == "Peer.Status.Member_other", let count = args.first?.asInt,
                  let grouped = args.last?.asString else { return nil }
            return count == 1 ? "\(grouped) member" : "\(grouped) members"
        }
    }

    private func screen(_ calls: Calls, count: Int = 10, participants: Int = 4) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let path = "InviteLinksUI/Sources/InviteLinksUI/Loom/invite.joinPreview.loom"
        let source = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let people: [Value] = (0..<participants).map {
            .record(["kind": .string("user"), "firstName": .string("Member \($0)")])
        }
        libraries.implementSource("inviteJoin.preview") { _, _, update in
            update(.record(["title": .string("Telegram Community"), "count": .int(count), "participants": .list(people)]))
            return {}
        }
        libraries.implement("format.number") { args in
            args[0] == .int(12_345) ? .string("12,345") : .string(args[0].text)
        }
        libraries.implementAction("inviteJoin.join") { args, _ in calls.actions.append("join \(args[0].text)") }
        libraries.implementAction("inviteJoin.cancelJoin") { _, _ in calls.actions.append("cancel") }
        libraries.implementAction("inviteJoin.openChannelLimit") { _, _ in calls.actions.append("channelLimit") }
        libraries.implementAction("inviteJoin.openDestination") { _, _ in calls.actions.append("webView") }
        libraries.implementAction("ui.info") { args, _ in calls.actions.append("info \(args[0].text)") }
        libraries.implementAction("ui.done") { args, _ in
            calls.actions.append("done")
            calls.results.append(args.first ?? .null)
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("JoinLink.Join"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(300))
        XCTAssertEqual(document.meta["analytics"], .string("link.invite_preview"))
        let runtime = LoomRuntime(document: document, environment: Localization(), libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        var found: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { found = $0 } }
        return found
    }

    func testPreviewShowsAtMostThreeMembersAndAnOverflowAvatar() throws {
        let runtime = try screen(Calls())
        XCTAssertNotNil(element(runtime, "group"))
        XCTAssertNotNil(element(runtime, "participants"))
        XCTAssertNil(element(runtime, "participants")?.style.onTap)
        XCTAssertEqual(element(runtime, "participants")?.style.accessibilityValue, .string("Member 0, Member 1, Member 2, +7"))
        XCTAssertEqual(element(try screen(Calls(), count: 12_345), "group")?.style.accessibilityLabel, "Telegram Community\n12,345 members")
        XCTAssertEqual(element(try screen(Calls(), count: 1), "group")?.style.accessibilityLabel, "Telegram Community\n1 member")
        XCTAssertNotNil(element(runtime, "joinLinkPreview:member:0"))
        XCTAssertNotNil(element(runtime, "joinLinkPreview:member:1"))
        XCTAssertNotNil(element(runtime, "joinLinkPreview:member:2"))
        XCTAssertNil(element(runtime, "joinLinkPreview:member:3"))
        XCTAssertEqual(element(runtime, "remaining")?.style.image, "joinLinkPreview:remaining:7")
        XCTAssertNil(element(try screen(Calls(), count: 3), "remaining"))
        XCTAssertNil(element(try screen(Calls(), participants: 0), "participants"))
    }

    func testPrimaryIgnoresDuplicateTapsAndReturnsTheJoinedPeerOnce() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "phase"), .string("joining"))
        XCTAssertTrue(runtime.handle("joinFinished", [.string("joined"), .int(42)]))
        runtime.handle("primary")
        runtime.handle("joinFinished", [.string("joined"), .int(42)])
        XCTAssertEqual(calls.actions, ["join joinFinished", "done"])
        XCTAssertEqual(calls.results, [.int(42)])
        XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
    }

    func testWebViewOpensAfterTheModalClosesAndPeerlessSuccessJustCloses() throws {
        for status in ["webView", "joined"] {
            let calls = Calls()
            let runtime = try screen(calls)
            runtime.handle("primary")
            runtime.handle("joinFinished", [.string(status), .null])
            let expected = status == "webView" ? ["join joinFinished", "done", "webView"] : ["join joinFinished", "done"]
            XCTAssertEqual(calls.actions, expected)
            XCTAssertEqual(calls.results, [.null])
            XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
        }
    }

    func testFailuresAndEmptyCompletionLeaveThePreviewOpenForARetry() throws {
        let cases: [(String, [String])] = [
            ("tooMuchJoined", ["channelLimit"]),
            ("tooMuchUsers", ["info Group.UsersTooMuchError"]),
            ("flood", ["info JoinLink.FloodError"]),
            ("requestSent", ["info UnknownError"]),
            ("generic", ["info UnknownError"]),
            ("empty", []),
        ]
        for (status, feedback) in cases {
            let calls = Calls()
            let runtime = try screen(calls)
            runtime.handle("primary")
            runtime.handle("joinFinished", [.string(status), .null])
            XCTAssertEqual(runtime.value(of: "phase"), .string("preview"), status)
            XCTAssertEqual(calls.actions, ["join joinFinished"] + feedback)
            runtime.handle("primary")
            XCTAssertEqual(calls.actions, ["join joinFinished"] + feedback + ["join joinFinished"])
            XCTAssertEqual(runtime.value(of: "phase"), .string("joining"))
            XCTAssertTrue(calls.results.isEmpty)
        }
    }

    func testCloseCancelsAndSuppressesAnyLateJoinResult() throws {
        for pending in [false, true] {
            let calls = Calls()
            let runtime = try screen(calls)
            if pending { runtime.handle("primary") }
            runtime.handle("close")
            runtime.handle("joinFinished", [.string("joined"), .int(42)])
            runtime.handle("primary")
            XCTAssertEqual(calls.actions, (pending ? ["join joinFinished"] : []) + ["cancel", "done"])
            XCTAssertEqual(calls.results, [.null])
            XCTAssertEqual(runtime.value(of: "phase"), .string("closed"))
        }
    }
}
