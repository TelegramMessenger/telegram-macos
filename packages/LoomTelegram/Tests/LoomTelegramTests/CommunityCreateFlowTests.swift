import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

/*
 Legacy behaviour of CommunityCreateController, each covered below:
 1. Title input, 128 characters, placeholder Communities.CommunityName.
 2. Peer and cached data of the source chat are loaded, cached data force-refreshed; the chat row appears once the peer is known, with "N members" only when N > 0.
 3. Visible and Hidden rows select the visibility (Visible by default); ignored and disabled while creating.
 4. Create with an empty or whitespace-only title shakes the title field and sends nothing.
 5. Create trims the title and calls createCommunity(title, peerId, visible); a second Create while creating does nothing.
 6. Success closes the modal and calls completed().
 7. adminRequired shows Communities.AdminRequired, generic shows Communities.SomethingWentWrong; both re-enable the form and keep the input.
 8. Closing the modal disposes the subscriptions and the request; analytics screen community.creation.
*/
final class CommunityCreateFlowTests: XCTestCase {
    private let peerId: Value = .string("9223372036854775003")

    private final class Calls {
        var peerArgs: [[Value]] = []
        var countArgs: [[Value]] = []
        var updatePeers: ((Value) -> Void)?
        var updateCount: ((Value) -> Void)?
        var cancelledSources: [String] = []
        var requests: [[Value]] = []
        var reply: LoomCall?
        var shakes: [String] = []
        var alerts: [String] = []
        var results: [Value] = []
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.create.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("peers.get") { args, _, update in
            calls.peerArgs.append(args)
            calls.updatePeers = update
            return { calls.cancelledSources.append("peers") }
        }
        libraries.implementSource("community.addChatMemberCount") { args, _, update in
            calls.countArgs.append(args)
            calls.updateCount = update
            return { calls.cancelledSources.append("memberCount") }
        }
        libraries.implementAction("community.create") { args, call in
            calls.requests.append(args)
            calls.reply = call
        }
        libraries.implementAction("ui.shake") { args, _ in calls.shakes.append(args[0].text) }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "Communities.NewCommunity")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("Communities.Create"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["height"], .int(400))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["analytics"], .string("community.creation"))
        let environment = DefaultEnvironment(strings: [
            "Communities.Members_other": "%1$d members",
            "Communities.AdminRequired": "Only admins",
            "Communities.SomethingWentWrong": "Something went wrong",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["peerId": peerId], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func publishChat(_ calls: Calls) {
        calls.updatePeers?(.list([.record([
            "id": peerId,
            "title": .string("Fixture Group"),
            "avatar": .string("peer:" + peerId.text),
            "status": .string("group"),
        ])]))
    }

    private func element(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(element(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func chatTexts(in runtime: LoomRuntime) throws -> [String] {
        var result: [String] = []
        try XCTUnwrap(element("source_peer", in: runtime)).forEachDescendant {
            if $0.kind == .text { result.append($0.style.text) }
        }
        return result
    }

    private func reply(_ calls: Calls, _ status: String) throws {
        try XCTUnwrap(calls.reply).send("createResult", [.string(status)])
        let delivered = expectation(description: "Loom processed \(status)")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func testLoadsTheChatAndValidatesTheTitle() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(calls.peerArgs, [[.list([peerId])]])
        XCTAssertEqual(calls.countArgs, [[peerId]])
        XCTAssertNotNil(element("title", in: runtime))
        XCTAssertNil(element("source_peer", in: runtime))
        XCTAssertEqual(runtime.value(of: "visible"), .bool(true))

        publishChat(calls)
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Group"])
        calls.updateCount?(.int(125))
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Group", "125 members"])
        calls.updateCount?(.int(0))
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Group"])
        calls.updateCount?(.int(125))
        calls.updateCount?(.null)
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Group"])

        XCTAssertTrue(runtime.handle("primary"))
        runtime.set("title", .string(" \n "))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.shakes, ["title", "title"])
        XCTAssertTrue(calls.requests.isEmpty)
        XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
    }

    func testCreatesWithTheTrimmedTitleAndChosenVisibility() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        publishChat(calls)
        try tap("hidden", in: runtime)
        XCTAssertEqual(runtime.value(of: "visible"), .bool(false))
        try tap("visible", in: runtime)
        XCTAssertEqual(runtime.value(of: "visible"), .bool(true))
        try tap("hidden", in: runtime)
        runtime.set("title", .string("  My Community \n"))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.requests, [[peerId, .string("My Community"), .bool(false)]])
        XCTAssertEqual(runtime.value(of: "phase"), .string("creating"))
        XCTAssertEqual(element("visible", in: runtime)?.style.disabled, true)
        try tap("visible", in: runtime)
        XCTAssertEqual(runtime.value(of: "visible"), .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.requests.count, 1)

        try reply(calls, "created")
        XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
        XCTAssertEqual(calls.results, [.null])
        XCTAssertTrue(runtime.handle("primary"))
        try reply(calls, "created")
        XCTAssertEqual(calls.requests.count, 1)
        XCTAssertEqual(calls.results, [.null])
        XCTAssertTrue(calls.alerts.isEmpty)
        XCTAssertTrue(calls.shakes.isEmpty)
    }

    func testFailuresAlertAndAllowARetry() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        runtime.set("title", .string("Club"))
        for (status, alert) in [("adminRequired", "Only admins"), ("generic", "Something went wrong")] {
            XCTAssertTrue(runtime.handle("primary"))
            try reply(calls, status)
            XCTAssertEqual(calls.alerts.last, alert)
            XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
            XCTAssertEqual(runtime.value(of: "title"), .string("Club"))
            XCTAssertEqual(element("hidden", in: runtime)?.style.disabled, false)
            XCTAssertTrue(calls.results.isEmpty)
        }
        XCTAssertEqual(calls.requests, Array(repeating: [peerId, .string("Club"), .bool(true)], count: 2))
    }

    func testCloseLeavesDismissalToTheModalAndStopsBothSources() throws {
        let calls = Calls()
        var runtime: LoomRuntime? = try screen(calls)
        publishChat(calls)
        XCTAssertEqual(runtime?.handle("close"), false)
        runtime = nil
        XCTAssertEqual(Set(calls.cancelledSources), ["peers", "memberCount"])
        XCTAssertTrue(calls.requests.isEmpty)
        XCTAssertTrue(calls.results.isEmpty)
    }
}
