import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class GroupCallInviteLinkFlowTests: XCTestCase {
    private final class Flow {
        private(set) var runtime: LoomRuntime!
        var calls: [String: [[Value]]] = [:]
        var order: [String] = []
        var replies: [String: (LoomCall, String)] = [:]

        init(shareMode: Bool = false, canRevoke: Bool = false) throws {
            let libraries = LoomTelegramLibraries.registry()
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            let source = try String(contentsOf: root.appendingPathComponent("CallsUI/Sources/CallsUI/Loom/calls.groupinvitelink.loom"), encoding: .utf8)
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            for name in ["copy", "share", "revoke", "join"] {
                stub(libraries, "groupCallInviteLink." + name, name, replies: name == "revoke")
            }
            for name in ["menu", "toast", "done"] {
                stub(libraries, "ui." + name, name, replies: name == "menu")
            }
            runtime = LoomRuntime(document: document, environment: try englishFlowEnvironment(), libraries: libraries, trust: .app)
            runtime.set("link", .string("https://t.me/call/original"))
            runtime.set("shareMode", .bool(shareMode))
            runtime.set("canRevoke", .bool(canRevoke))
            runtime.activateSources()
            _ = runtime.flush()
        }

        private func stub(_ libraries: LoomLibraries, _ function: String, _ name: String, replies: Bool) {
            libraries.implementAction(function) { [weak self] args, call in
                self?.calls[name, default: []].append(args)
                self?.order.append(name)
                if replies, let event = args.first?.asString {
                    self?.replies[name] = (call, event)
                }
            }
        }

        func reply(_ name: String, _ values: [Value]) throws {
            let (call, event) = try XCTUnwrap(replies.removeValue(forKey: name), name)
            call.send(event, values)
            let drained = XCTestExpectation(description: event)
            DispatchQueue.main.async { drained.fulfill() }
            XCTAssertEqual(XCTWaiter.wait(for: [drained], timeout: 1), .completed)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func find(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(find).first
            }
            return find(runtime.root)
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            _ = runtime.flush()
        }

        func openCall(_ link: String = "open") throws {
            let row = try XCTUnwrap(element("openCall"))
            runtime.perform(action: try XCTUnwrap(row.style.onLink), on: row, arguments: [.string(link)])
            _ = runtime.flush()
        }
    }

    func testCreatorCanReplaceInviteAndUseNewLink() throws {
        let flow = try Flow(canRevoke: true)
        try flow.tap("more")
        let menu = try XCTUnwrap(flow.calls["menu"]?.first)
        XCTAssertEqual(LoomMenuItem.parse(menu[1]).map(\.reply), [.string("copy"), .int(1), .string("revoke")])
        XCTAssertTrue(LoomMenuItem.parse(menu[1])[1].separator)
        XCTAssertTrue(LoomMenuItem.parse(menu[1])[2].destructive)
        try flow.reply("menu", [.string("revoke")])
        XCTAssertEqual(flow.calls["revoke"], [["linkRevoked", "https://t.me/call/original"]])
        XCTAssertEqual(flow.runtime.value(of: "pending"), .string("revoke"))
        XCTAssertTrue(flow.runtime.handle("linkMenuPicked", ["revoke"]))
        XCTAssertEqual(flow.calls["revoke"]?.count, 1)

        try flow.reply("revoke", ["revoked", "https://t.me/call/replacement"])
        try flow.tap("copy")
        try flow.tap("share")
        XCTAssertEqual(flow.calls["copy"], [["https://t.me/call/replacement"]])
        XCTAssertEqual(flow.calls["share"], [["https://t.me/call/replacement"]])
        XCTAssertEqual(flow.calls["toast"], [["The invite link has been revoked"], ["Copied to Clipboard"]])
        XCTAssertEqual(flow.runtime.value(of: "link"), .string("https://t.me/call/replacement"))
        XCTAssertEqual(flow.runtime.value(of: "pending"), .string(""))
    }

    func testGuestCanCopyFromMenuAndReturnAndDismiss() throws {
        let flow = try Flow()
        XCTAssertEqual(flow.runtime.renderedTexts(), [
            "Call Link", "Anyone on Telegram will be able to join your call by following this link.",
            "https://t.me/call/original", "Copy Link", "Share Link", "or",
            "Be first to join the call and add people from there.\n[Open Call >](open)",
        ])
        try flow.tap("more")
        let menu = try XCTUnwrap(flow.calls["menu"]?.first)
        XCTAssertEqual(LoomMenuItem.parse(menu[1]).map(\.reply), [.string("copy")])
        try flow.reply("menu", ["copy"])
        XCTAssertTrue(flow.runtime.handle("linkMenuPicked", ["revoke"]))
        XCTAssertTrue(flow.runtime.handle("primary"))
        try flow.tap("close")
        XCTAssertNil(flow.calls["revoke"])
        XCTAssertEqual(flow.calls["copy"], [["https://t.me/call/original"], ["https://t.me/call/original"]])
        XCTAssertEqual(flow.order, ["menu", "copy", "toast", "copy", "toast", "done"])
    }

    func testShareModeOffersSharingWithoutOpenCall() throws {
        let flow = try Flow(shareMode: true, canRevoke: true)
        XCTAssertEqual(flow.runtime.renderedTexts(), [
            "Call Link", "Anyone on Telegram can join your call by following the link below.",
            "https://t.me/call/original", "Copy Link", "Share Link",
        ])
        XCTAssertNil(flow.element("openCall"))
        XCTAssertTrue(flow.runtime.handle("link", ["open"]))
        try flow.tap("share")
        XCTAssertEqual(flow.order, ["share"])
        XCTAssertEqual(flow.calls["share"], [["https://t.me/call/original"]])
        XCTAssertEqual(flow.runtime.value(of: "pending"), .string(""))
    }

    func testOpeningTheCallImmediatelyDismissesTheInvite() throws {
        let flow = try Flow()
        try flow.openCall("other")
        XCTAssertTrue(flow.order.isEmpty)
        try flow.openCall()
        try flow.openCall()
        XCTAssertEqual(flow.calls["join"], [[]])
        XCTAssertEqual(flow.order, ["join", "done"])
    }

    func testRevocationCancellationAndFailureAllowRetry() throws {
        let flow = try Flow(canRevoke: true)
        for status in ["cancelled", "failed"] {
            try flow.tap("more")
            try flow.reply("menu", ["revoke"])
            try flow.reply("revoke", [.string(status), .null])
            XCTAssertEqual(flow.runtime.value(of: "link"), .string("https://t.me/call/original"))
            XCTAssertEqual(flow.runtime.value(of: "pending"), .string(""))
        }
        XCTAssertEqual(flow.calls["revoke"]?.count, 2)
        XCTAssertNil(flow.calls["toast"])
    }
}
