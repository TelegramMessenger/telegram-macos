import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram

// Legacy behaviour (LinkInvationController):
// - loading spinner until the chat's exported invite link is known
// - the link row (no action), the group or channel description under it
// - Copy Link copies the link and shows "Copied to Clipboard"
// - Revoke asks (group or channel text, Revoke button) and only then revokes the permanent link; the new link replaces the old one
// - Share Link opens the share picker with the link
// - title "Invite Link"
final class InvitePermanentFlowTests: XCTestCase {
    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("InviteLinksUI/Sources/InviteLinksUI/Loom/invite.permanent.loom"), encoding: .utf8)
    }

    private func find(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        var found: [Element] = []
        func visit(_ e: Element) { if match(e) { found.append(e) }; e.children.forEach(visit) }
        visit(runtime.root)
        return found
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { $0.kind == .text }.map { $0.style.text }
    }

    private func ids(_ runtime: LoomRuntime) -> [String] {
        find(runtime) { ["link", "description", "copy", "revoke", "share"].contains($0.style.id) }.map { $0.style.id }
    }

    private func state(_ link: String?, channel: Bool = false) -> Value {
        .record(["link": link.map(Value.string) ?? .null, "peerKind": .string(channel ? "broadcast" : "group")])
    }

    private func make(_ calls: @escaping (String) -> Void) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("invitePermanent.state") { _, _, update in
            push = update
            return {}
        }
        libraries.implementAction("invitePermanent.copy") { _, _ in calls("copy") }
        libraries.implementAction("invitePermanent.share") { _, _ in calls("share") }
        libraries.implementAction("invitePermanent.revoke") { _, _ in calls("revoke") }
        libraries.implementAction("ui.toast") { args, _ in calls("toast:" + args[0].text) }
        libraries.implementAction("ui.confirm") { args, _ in calls("confirm:" + args[0].text + ":" + args[2].text + ":" + args[3].text) }
        let source = try source()
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .user), "invitePermanent needs app trust")
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.title, "Telegram.LinkInvationController")
        XCTAssertNil(doc.meta["presentation"])
        let environment = DefaultEnvironment(strings: [
            "GroupInvation.CopyLink": "Copy Link",
            "GroupInvation.Revoke": "Revoke",
            "GroupInvation.Share": "Share Link",
            "GroupInvation.GroupDescription": "Group description",
            "GroupInvation.ChannelDescription": "Channel description",
            "LinkInvation.Group.Confirm.Revoke": "Revoke group link?",
            "LinkInvation.Channel.Confirm.Revoke": "Revoke channel link?",
            "LinkInvation.Confirm.Ok": "Revoke",
            "Share.Link.Copied": "Copied to Clipboard",
        ])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        return (runtime, { push?($0); _ = runtime.flush() })
    }

    private func handle(_ runtime: LoomRuntime, _ name: String, _ args: [Value] = []) {
        _ = runtime.handle(name, args)
        _ = runtime.flush()
    }

    func testLoadingUntilTheLinkIsKnown() throws {
        let (runtime, push) = try make { _ in }
        XCTAssertEqual(ids(runtime), [])
        push(state(nil))
        XCTAssertEqual(ids(runtime), [])
        push(state("https://t.me/+abc"))
        XCTAssertEqual(ids(runtime), ["link", "description", "copy", "revoke", "share"])
        XCTAssertEqual(texts(runtime), ["https://t.me/+abc", "Group description", "Copy Link", "Revoke", "Share Link"])
        push(state("https://t.me/+abc", channel: true))
        XCTAssertTrue(texts(runtime).contains("Channel description"))
    }

    func testLinkRowHasNoAction() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("https://t.me/+abc"))
        handle(runtime, "open", [.string("link")])
        XCTAssertEqual(calls, [])
    }

    func testCopyAndShare() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("https://t.me/+abc"))
        handle(runtime, "open", [.string("copy")])
        XCTAssertEqual(calls, ["copy", "toast:Copied to Clipboard"])
        calls = []
        handle(runtime, "open", [.string("share")])
        XCTAssertEqual(calls, ["share"])
    }

    func testRevokeAsksFirst() throws {
        var calls: [String] = []
        let (runtime, push) = try make { calls.append($0) }
        push(state("https://t.me/+abc"))
        handle(runtime, "open", [.string("revoke")])
        XCTAssertEqual(calls, ["confirm:revokeConfirmed:Revoke group link?:Revoke"])
        handle(runtime, "revokeConfirmed")
        XCTAssertEqual(calls, ["confirm:revokeConfirmed:Revoke group link?:Revoke", "revoke"])
        calls = []
        push(state("https://t.me/+new", channel: true))
        XCTAssertTrue(texts(runtime).contains("https://t.me/+new"))
        handle(runtime, "open", [.string("revoke")])
        XCTAssertEqual(calls, ["confirm:revokeConfirmed:Revoke channel link?:Revoke"])
    }
}
