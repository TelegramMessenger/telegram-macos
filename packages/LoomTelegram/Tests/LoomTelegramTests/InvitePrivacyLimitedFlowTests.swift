import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class InvitePrivacyLimitedFlowTests: XCTestCase {
    private final class Stubs {
        var updateInvitation: ((Value) -> Void)?
        var updatePremium: ((Value) -> Void)?
        var calls: [String] = []
        var sent: [[Value]] = []
    }

    private final class Flow {
        let runtime: LoomRuntime
        let stubs = Stubs()

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.privacyLimited.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            XCTAssertEqual(doc.meta["presentation"], .string("modal"))
            XCTAssertEqual(doc.meta["analytics"], .string("peer_info.invite_restricted"))
            XCTAssertEqual(doc.meta["returnKey"], .string("primary"))
            let stubs = self.stubs
            libraries.implementSource("invitePrivacy.state") { _, _, update in
                stubs.updateInvitation = update
                return {}
            }
            libraries.implementSource("account.isPremium") { _, _, update in
                stubs.updatePremium = update
                return {}
            }
            libraries.implementAction("invitePrivacy.send") { args, _ in
                stubs.calls.append("send")
                stubs.sent.append(args.first?.asList ?? [])
            }
            libraries.implementAction("navigate.premium") { args, _ in
                XCTAssertTrue(args.isEmpty)
                stubs.calls.append("premium")
            }
            libraries.implementAction("ui.done") { args, _ in
                XCTAssertTrue(args.isEmpty)
                stubs.calls.append("done")
            }
            libraries.implementAction("ui.success") { args, _ in
                XCTAssertEqual(args, [.double(0.3)])
                stubs.calls.append("success")
            }
            runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func publish(hasLink: Bool, peers: [Value], forbidden: [Value] = []) throws {
            try XCTUnwrap(stubs.updateInvitation)(.record(["ready": .bool(true), "hasLink": .bool(hasLink), "peers": .list(peers), "forbidden": .list(forbidden)]))
            _ = runtime.flush()
        }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id))
            runtime.perform(action: try XCTUnwrap(row.style.onTap), on: row)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            func search(_ element: Element) -> Element? {
                element.style.id == id ? element : element.children.lazy.compactMap(search).first
            }
            return search(runtime.root)
        }

        var title: Value? {
            guard case let .record(fields)? = runtime.value(of: "button") else { return nil }
            return fields["title"]
        }

        func submit() {
            XCTAssertTrue(runtime.handle("primary"))
            _ = runtime.flush()
        }
    }

    private func peer(_ id: String, contactRequiresPremium: Bool = false) -> Value {
        .record(["id": .string(id), "avatar": .string("peer:" + id), "title": .string(id), "name": .string(id),
                 "premiumRequiredToContact": .bool(contactRequiresPremium)])
    }

    private func forbiddenPeer(_ name: String, inviteRequiresPremium: Bool) -> Value {
        .record(["name": .string(name), "canInviteWithPremium": .bool(inviteRequiresPremium)])
    }

    func testOnlySelectedEligibleRecipientsReceiveTheLinkOnce() throws {
        let flow = try Flow()
        XCTAssertNil(flow.element("alice"))
        try flow.publish(hasLink: true, peers: [peer("alice"), peer("bob"), peer("carol", contactRequiresPremium: true), peer("bob")])
        XCTAssertEqual(flow.title, .string("InviteFailed.OK"))
        try flow.tap("alice")
        try flow.tap("carol")
        XCTAssertEqual(flow.runtime.value(of: "skipped"), .list([.string("alice")]))
        flow.submit()
        flow.submit()
        XCTAssertEqual(flow.stubs.sent, [[.string("bob")]])
        XCTAssertEqual(flow.stubs.calls, ["send", "done", "success"])
        XCTAssertEqual(flow.runtime.value(of: "finished"), .bool(true))
    }

    func testSkipSurvivesCacheChangesAndDismissesWithoutSending() throws {
        let flow = try Flow()
        let peers = [peer("alice")]
        try flow.publish(hasLink: true, peers: peers)
        try flow.tap("alice")
        XCTAssertEqual(flow.title, .string("InviteFailed.Skip"))
        try flow.publish(hasLink: false, peers: peers)
        XCTAssertEqual(flow.title, .string("Modal.OK"))
        try flow.tap("alice")
        try flow.publish(hasLink: true, peers: peers)
        XCTAssertEqual(flow.title, .string("InviteFailed.Skip"))
        XCTAssertEqual(flow.runtime.value(of: "skipped"), .list([.string("alice")]))
        flow.submit()
        XCTAssertEqual(flow.stubs.calls, ["done"])
        XCTAssertTrue(flow.stubs.sent.isEmpty)
    }

    func testUnavailableLinkAndAllBlockedBothOfferOK() throws {
        for (hasLink, blocked) in [(false, false), (true, true)] {
            let flow = try Flow()
            try flow.publish(hasLink: hasLink, peers: [peer("alice", contactRequiresPremium: blocked)])
            XCTAssertEqual(flow.title, .string("Modal.OK"))
            try flow.tap("alice")
            XCTAssertEqual(flow.runtime.value(of: "skipped"), .list([]))
            flow.submit()
            XCTAssertEqual(flow.stubs.calls, ["done"])
            XCTAssertTrue(flow.stubs.sent.isEmpty)
        }
    }

    func testTappingAgainRestoresTheRecipient() throws {
        let flow = try Flow()
        try flow.publish(hasLink: true, peers: [peer("alice"), peer("bob")])
        try flow.tap("alice")
        try flow.tap("bob")
        XCTAssertEqual(flow.title, .string("InviteFailed.Skip"))
        try flow.tap("alice")
        XCTAssertEqual(flow.title, .string("InviteFailed.OK"))
        XCTAssertEqual(flow.runtime.value(of: "skipped"), .list([.string("bob")]))
        flow.submit()
        XCTAssertEqual(flow.stubs.sent, [[.string("alice")]])
        XCTAssertEqual(flow.stubs.calls, ["send", "done", "success"])
    }

    func testPremiumOfferOpensPremiumAndDisappearsWhenSubscribed() throws {
        let flow = try Flow()
        let forbidden = (0..<5).map { forbiddenPeer("User \($0)", inviteRequiresPremium: $0 != 1) }
        try flow.publish(hasLink: false, peers: [peer("alice")], forbidden: forbidden)
        try flow.tap("premium")
        XCTAssertEqual(flow.stubs.calls, ["premium"])
        XCTAssertEqual(flow.runtime.value(of: "finished"), .bool(false))
        try XCTUnwrap(flow.stubs.updatePremium)(.bool(true))
        _ = flow.runtime.flush()
        XCTAssertNil(flow.element("premium"))
    }
}
