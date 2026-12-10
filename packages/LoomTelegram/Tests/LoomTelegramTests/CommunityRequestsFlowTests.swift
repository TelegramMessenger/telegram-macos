import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class CommunityRequestsFlowTests: XCTestCase {
    private final class Calls {
        var publish: ((Value) -> Void)?
        var stopCount = 0
        var updates: [[Value]] = []
        var batches: [[Value]] = []
        var loadMoreCount = 0
        var confirmations: [[Value]] = []
        var confirm: (() -> Void)?
        var previews: [[Value]] = []
        var messageRequester: (() -> Void)?
        var navigation: [String] = []
        var results: [Value] = []
    }

    private func screen(_ calls: Calls, lazy: Bool = false) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("CommunityUI/Sources/CommunityUI/Loom/community.requests.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("communityRequests.state") { _, _, update in
            calls.publish = update
            return { calls.stopCount += 1 }
        }
        libraries.implementAction("communityRequests.update") { args, _ in calls.updates.append(args) }
        libraries.implementAction("communityRequests.updateAll") { args, _ in calls.batches.append(args) }
        libraries.implementAction("communityRequests.loadMore") { _, _ in calls.loadMoreCount += 1 }
        libraries.implementAction("communityRequests.previewPrivate") { args, call in
            calls.previews.append(args)
            calls.messageRequester = { call.send(args[1].text, [.string("199")]) }
        }
        libraries.implementAction("ui.confirm") { args, call in
            calls.confirmations.append(args)
            calls.confirm = { call.send(args[0].text, []) }
        }
        libraries.implementAction("ui.done") { args, _ in calls.results.append(args.first ?? .null) }
        libraries.implementAction("navigate.chat") { args, _ in calls.navigation.append(args[0].text) }

        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let document = try Document(data: compiled.encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["button"], .string("CommunityRequests.AddAll"))
        XCTAssertEqual(document.meta["cancelButton"], .string("CommunityRequests.DeclineAll"))
        XCTAssertEqual(document.meta["buttonLayout"], .string("glass"))
        XCTAssertEqual(document.meta["analytics"], .string("community.requests"))

        let runtime = LoomRuntime(document: document, lazy: lazy, libraries: libraries, trust: .app)
        runtime.activateSources()
        return runtime
    }

    private func find(_ runtime: LoomRuntime, _ matches: @escaping (Element) -> Bool) -> Element? {
        _ = runtime.flush()
        func visit(_ element: Element) -> Element? {
            if matches(element) { return element }
            return element.children.lazy.compactMap(visit).first
        }
        return visit(runtime.root)
    }

    private func find(_ runtime: LoomRuntime, id: String) -> Element? {
        find(runtime) { $0.style.id == id }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let row = try XCTUnwrap(find(runtime, id: id), id)
        runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
        _ = runtime.flush()
    }

    private func waitForReply() {
        let reply = expectation(description: "Loom callback delivered")
        DispatchQueue.main.async { reply.fulfill() }
        wait(for: [reply], timeout: 1)
    }

    private func request(_ id: String, visible: Bool, members: Value) -> Value {
        .record([
            "id": .string(id), "peer": .record(["title": "Lab Group"]),
            "requester": .record(["user": .bool(true), "firstName": "Maya"]),
            "visible": .bool(visible), "members": members,
        ])
    }

    private func state(_ requests: Value, approvalRequired: Bool = false) -> Value {
        .record(["requests": requests, "hasLoadedOnce": .bool(true), "banManageLinkedPeers": .bool(approvalRequired)])
    }

    func testLargeRequestListBuildsRowsOnDemand() throws {
        let calls = Calls()
        let runtime = try screen(calls, lazy: true)
        calls.publish?(state(.list((0..<10_000).map { request(String($0), visible: true, members: .int(10)) })))
        _ = runtime.flush()
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        XCTAssertEqual(list.rowCount, 10_000)
        XCTAssertTrue(list.children.isEmpty)

        _ = try XCTUnwrap(runtime.realize(list, row: 9_999))
        try tap(runtime, "add-9999")
        XCTAssertEqual(calls.updates, [[.string("9999"), .bool(true)]])
        XCTAssertEqual(list.children.count, 1)
    }

    func testLoadingPaginationAndSingleRequestDecisions() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let publicRequest = request("101", visible: true, members: .int(10))
        let privateRequest = request("102", visible: false, members: .null)
        XCTAssertNotNil(find(runtime, id: "loading"))
        XCTAssertNil(find(runtime, id: "empty"))

        calls.publish?(state(.list([publicRequest, privateRequest])))
        XCTAssertNil(find(runtime, id: "loading"))
        XCTAssertTrue(runtime.handle("loadMore", [.string("list")]))
        XCTAssertEqual(calls.loadMoreCount, 1)
        try tap(runtime, "add-101")
        try tap(runtime, "decline-102")
        XCTAssertEqual(calls.updates, [[.string("101"), .bool(true)], [.string("102"), .bool(false)]])
        let row = try XCTUnwrap(find(runtime, id: "request-102"))
        let accessibilityAction = try XCTUnwrap(row.style.onAccessibilityAction)
        runtime.perform(action: accessibilityAction, on: row, arguments: [.int(1)])
        XCTAssertEqual(calls.updates.last, [.string("102"), .bool(true)])
        XCTAssertEqual(calls.results, [])
        XCTAssertEqual(calls.navigation, [])
        XCTAssertEqual(calls.previews, [])

        calls.publish?(state(.list([])))
        XCTAssertNotNil(find(runtime, id: "empty"))
        XCTAssertNil(find(runtime, id: "request-101"))
        XCTAssertNil(find(runtime, id: "request-102"))
        XCTAssertEqual(runtime.value(of: "data"), state(.list([])))
        runtime.stopSources()
        XCTAssertEqual(calls.stopCount, 1)
    }

    func testBothBulkActionsRequireConfirmationAndKeepTheScreenOpen() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        let pending = state(.list([request("101", visible: true, members: .int(10))]))
        calls.publish?(pending)

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("cancel"))
        XCTAssertEqual(calls.confirmations, [
            [.string("addAllConfirmed"), .null, .string("CommunityRequests.AddAllConfirm")],
            [.string("declineAllConfirmed"), .null, .string("CommunityRequests.DeclineAllConfirm")],
        ])
        XCTAssertEqual(calls.batches, [])
        calls.confirm?()
        waitForReply()
        XCTAssertTrue(runtime.handle("primary"))
        calls.confirm?()
        waitForReply()
        XCTAssertEqual(calls.batches, [[.bool(false)], [.bool(true)]])
        XCTAssertEqual(calls.results, [])
        XCTAssertEqual(runtime.value(of: "data"), pending)
    }

    func testPublicChatOpensDirectlyAndPrivatePreviewWaitsForMessageChoice() throws {
        let requests: Value = .list([request("101", visible: true, members: .null),
                                     request("102", visible: false, members: .int(10))])

        let publicCalls = Calls()
        let publicScreen = try screen(publicCalls)
        publicCalls.publish?(state(requests))
        try tap(publicScreen, "request-101")
        XCTAssertEqual(publicCalls.results, [.null])
        XCTAssertEqual(publicCalls.navigation, ["101"])
        XCTAssertEqual(publicCalls.previews, [])

        let privateCalls = Calls()
        let privateScreen = try screen(privateCalls)
        privateCalls.publish?(state(requests))
        try tap(privateScreen, "request-102")
        XCTAssertEqual(privateCalls.previews, [[.string("102"), .string("messageRequester")]])
        XCTAssertEqual(privateCalls.navigation, [])
        XCTAssertEqual(privateCalls.results, [])
        privateCalls.messageRequester?()
        waitForReply()
        XCTAssertEqual(privateCalls.results, [.null])
        XCTAssertEqual(privateCalls.navigation, ["199"])
        XCTAssertEqual(privateScreen.value(of: "data"), state(requests))
    }

    func testApprovalLinkReturnsTheSettingsResult() throws {
        let calls = Calls()
        let runtime = try screen(calls)
        XCTAssertNil(find(runtime, id: "approval"))
        calls.publish?(state(.list([]), approvalRequired: true))
        XCTAssertNotNil(find(runtime, id: "approval"))
        let footer = try XCTUnwrap(find(runtime) { $0.style.onLink != nil })
        let link = try XCTUnwrap(footer.style.onLink)
        runtime.perform(action: link, on: footer, arguments: [.string("other")])
        XCTAssertEqual(calls.results, [])
        runtime.perform(action: link, on: footer, arguments: [.string("settings")])
        XCTAssertEqual(calls.results, [.string("settings")])
        XCTAssertEqual(calls.navigation, [])
        XCTAssertEqual(runtime.value(of: "data"), state(.list([]), approvalRequired: true))
    }
}
