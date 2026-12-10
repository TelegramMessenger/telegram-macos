import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

final class CommunityAddFlowTests: XCTestCase {
    private let communityId: Value = .string("9223372036854775001")
    private let peerId: Value = .string("9223372036854775002")

    private final class Calls {
        var peerArgs: [[Value]] = []
        var countArgs: [[Value]] = []
        var updatePeers: ((Value) -> Void)?
        var updateCount: ((Value) -> Void)?
        var cancelledSources: [String] = []
        var requests: [[Value]] = []
        var reply: LoomCall?
        var alerts: [String] = []
        var results: [Value] = []
    }

    private func screen(_ calls: Calls) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.add.loom"), encoding: .utf8)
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
        libraries.implementAction("community.addChat") { args, call in
            calls.requests.append(args)
            calls.reply = call
        }
        libraries.implementAction("ui.info") { args, _ in calls.alerts.append(args[0].text) }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.title, "CommunityAdd.Title")
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("CommunityAdd.Confirm"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["width"], .int(360))
        XCTAssertEqual(document.meta["height"], .int(400))
        XCTAssertEqual(document.meta["analytics"], .string("community.add_chat"))
        let environment = DefaultEnvironment(strings: [
            "CommunityAdd.Members_other": "%1$d members",
            "CommunityAdd.ErrorLimitReached": "Chat limit reached",
            "CommunityAdd.ErrorAdminRequired": "Community admin required",
            "CommunityAdd.ErrorGeneric": "Something went wrong",
        ])
        let runtime = LoomRuntime(document: document, environment: environment, initialState: ["communityId": communityId, "peerId": peerId], libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return runtime
    }

    private func publishChat(_ calls: Calls) {
        calls.updatePeers?(.list([.record([
            "id": peerId,
            "title": .string("Fixture Chat"),
            "avatar": .string("peer:" + peerId.text),
            "status": .string("channel"),
        ])]))
    }

    private func row(_ id: String, in runtime: LoomRuntime) -> Element? {
        _ = runtime.flush()
        var result: Element?
        runtime.root.forEachDescendant { if $0.style.id == id { result = $0 } }
        return result
    }

    private func tap(_ id: String, in runtime: LoomRuntime) throws {
        let row = try XCTUnwrap(row(id, in: runtime))
        runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func chatTexts(in runtime: LoomRuntime) throws -> [String] {
        var result: [String] = []
        try XCTUnwrap(row("chat", in: runtime)).forEachDescendant {
            if $0.kind == .text { result.append($0.style.text) }
        }
        return result
    }

    private func reply(_ calls: Calls, _ status: String, _ text: String? = nil) throws {
        let args = [.string(status)] + (text.map { [Value.string($0)] } ?? [])
        try XCTUnwrap(calls.reply).send("addChatResult", args)
        let delivered = expectation(description: "Loom processed \(status)")
        DispatchQueue.main.async { delivered.fulfill() }
        wait(for: [delivered], timeout: 1)
    }

    func testLoadsTheChatAndSavesVisibleByDefault() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(calls.peerArgs, [[.list([peerId])]])
        XCTAssertEqual(calls.countArgs, [[peerId]])
        XCTAssertEqual(runtime.value(of: "visible"), .bool(true))
        XCTAssertNil(row("chat", in: runtime))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(calls.requests.isEmpty)

        publishChat(calls)
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Chat"])
        calls.updateCount?(.int(41))
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Chat", "41 members"])
        calls.updateCount?(.int(0))
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Chat"])
        calls.updateCount?(.int(41))
        calls.updateCount?(.null)
        XCTAssertEqual(try chatTexts(in: runtime), ["Fixture Chat"])
        try tap("chat", in: runtime)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "phase"), .string("saving"))
        XCTAssertEqual(row("hidden", in: runtime)?.style.disabled, true)
        try tap("hidden", in: runtime)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(runtime.value(of: "visible"), .bool(true))
        XCTAssertEqual(calls.requests, [[communityId, peerId, .bool(true)]])

        try reply(calls, "added")
        XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
        XCTAssertTrue(runtime.handle("primary"))
        try reply(calls, "added")
        XCTAssertEqual(calls.requests.count, 1)
        XCTAssertEqual(calls.results, [.null])
        XCTAssertTrue(calls.alerts.isEmpty)
    }

    func testRetryPreservesHiddenVisibilityAndAcceptsAJoinRequest() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        publishChat(calls)
        try tap("hidden", in: runtime)
        XCTAssertEqual(runtime.value(of: "visible"), .bool(false))
        try tap("visible", in: runtime)
        XCTAssertEqual(runtime.value(of: "visible"), .bool(true))
        try tap("hidden", in: runtime)

        let failures: [(String, String?, String)] = [
            ("peersTooMuch", nil, "Chat limit reached"),
            ("adminRequired", nil, "Community admin required"),
            ("generic", nil, "Something went wrong"),
            ("serverProvided", "This chat is already linked", "This chat is already linked"),
        ]
        for (status, text, alert) in failures {
            XCTAssertTrue(runtime.handle("primary"))
            try reply(calls, status, text)
            XCTAssertEqual(calls.alerts.last, alert)
            XCTAssertEqual(runtime.value(of: "phase"), .string("idle"))
            XCTAssertEqual(runtime.value(of: "visible"), .bool(false))
            XCTAssertEqual(row("visible", in: runtime)?.style.disabled, false)
            XCTAssertTrue(calls.results.isEmpty)
        }

        XCTAssertTrue(runtime.handle("primary"))
        try reply(calls, "requestCreated")
        XCTAssertEqual(calls.alerts, failures.map { $0.2 })
        XCTAssertEqual(calls.requests, Array(repeating: [communityId, peerId, .bool(false)], count: 5))
        XCTAssertEqual(calls.results, [.null])
        XCTAssertEqual(runtime.value(of: "phase"), .string("finished"))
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

    func testLegacyEntriesOrderL10nKeysAndRadios() throws {
        func ids(in runtime: LoomRuntime) -> [String] {
            _ = runtime.flush()
            var out: [String] = []
            runtime.root.forEachDescendant { if !$0.style.id.isEmpty { out.append($0.style.id) } }
            return out
        }
        func texts(in runtime: LoomRuntime) -> [String] {
            _ = runtime.flush()
            var out: [String] = []
            runtime.root.forEachDescendant { if $0.kind == .text { out.append($0.style.text) } }
            return out
        }
        func radios(in runtime: LoomRuntime) -> [(role: String, selected: Bool)] {
            _ = runtime.flush()
            var out: [(role: String, selected: Bool)] = []
            runtime.root.forEachDescendant {
                if $0.kind == .image, !$0.style.checkmark.isEmpty {
                    out.append(($0.style.accessibilityRole, $0.style.value != 0))
                }
            }
            return out
        }

        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertEqual(ids(in: runtime), ["visible", "hidden"])
        XCTAssertEqual(texts(in: runtime), [
            "CommunityAdd.ChatVisibility",
            "CommunityAdd.Visible",
            "CommunityAdd.VisibleInfo",
            "CommunityAdd.Hidden",
            "CommunityAdd.HiddenInfo",
            "CommunityAdd.VisibilityFooter",
        ])
        XCTAssertEqual(radios(in: runtime).map(\.role), ["radioButton", "radioButton"])
        XCTAssertEqual(radios(in: runtime).map(\.selected), [true, false])

        publishChat(calls)
        calls.updateCount?(.int(125))
        XCTAssertEqual(ids(in: runtime), ["chat", "visible", "hidden"])
        XCTAssertEqual(texts(in: runtime), [
            "Fixture Chat",
            "125 members",
            "CommunityAdd.ChatVisibility",
            "CommunityAdd.Visible",
            "CommunityAdd.VisibleInfo",
            "CommunityAdd.Hidden",
            "CommunityAdd.HiddenInfo",
            "CommunityAdd.VisibilityFooter",
        ])
        let chatRow = try XCTUnwrap(row("chat", in: runtime))
        var avatar: Element?
        chatRow.forEachDescendant { if avatar == nil && $0.kind == .image { avatar = $0 } }
        XCTAssertEqual(avatar?.style.width, 50)
        XCTAssertEqual(avatar?.style.height, 50)

        try tap("hidden", in: runtime)
        XCTAssertEqual(radios(in: runtime).map(\.selected), [false, true])
    }
}
