import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class DesktopNotificationTests: XCTestCase {
    private let full = DesktopNotificationCapabilities(["actions", "body", "body-markup", "inline-reply", "sound"])
    private let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message")

    func testCallUsesOnlyWhatTheServerSupports() {
        let request = PlatformNotificationRequest(identifier: "a", title: "A & B", subtitle: "Group", body: "1 < 2 & 3", soundName: PlatformNotificationRequest.defaultSoundName,
                                                  userInfo: ["secret": "hidden"], dismissButtonTitle: "Read")
        let rich = DesktopNotificationCall(request, reply: reply, capabilities: full)
        XCTAssertEqual(rich.summary, "A & B")
        XCTAssertEqual(rich.body, "Group\n1 &lt; 2 &amp; 3")
        XCTAssertEqual(rich.actions, ["default", "", "dismiss", "Read", "inline-reply", "Reply"])
        XCTAssertEqual(rich.hints, ["category": .string("im.received"), "sound-name": .string("message-new-instant"),
                                    "x-kde-reply-placeholder-text": .string("Message"), "x-kde-reply-submit-button-text": .string("Send")])
        let plain = DesktopNotificationCall(request, reply: reply, capabilities: DesktopNotificationCapabilities(["body", "actions"]))
        XCTAssertEqual(plain.body, "Group\n1 < 2 & 3")
        XCTAssertEqual(plain.actions, ["default", "", "dismiss", "Read"])
        XCTAssertEqual(plain.hints, ["category": .string("im.received")])
        let bare = DesktopNotificationCall(request, reply: reply, capabilities: DesktopNotificationCapabilities([]))
        XCTAssertEqual(bare.body, "")
        XCTAssertEqual(bare.actions, [])
    }

    func testBusStringsKeepTextAfterEmbeddedNulls() {
        let request = PlatformNotificationRequest(identifier: "a", title: "A\0B", subtitle: "C\0D", body: "1\0<2", soundName: "/tmp/a\0b.ogg", dismissButtonTitle: "Re\0ad")
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Re\0ply", buttonTitle: "Se\0nd", placeholder: "Ty\0pe")
        let call = DesktopNotificationCall(request, reply: reply, capabilities: full)
        XCTAssertEqual(call.summary, "A\u{FFFD}B")
        XCTAssertEqual(call.body, "C\u{FFFD}D\n1\u{FFFD}&lt;2")
        XCTAssertEqual(call.actions, ["default", "", "dismiss", "Re\u{FFFD}ad", "inline-reply", "Re\u{FFFD}ply"])
        XCTAssertEqual(call.hints["x-kde-reply-placeholder-text"], .string("Ty\u{FFFD}pe"))
        XCTAssertEqual(call.hints["x-kde-reply-submit-button-text"], .string("Se\u{FFFD}nd"))
        XCTAssertNil(call.hints["sound-file"])
        XCTAssertEqual(call.hints["sound-name"], .string("message-new-instant"))
        XCTAssertEqual(DesktopNotificationCall(request, reply: nil, capabilities: DesktopNotificationCapabilities(["body"])).body, "C\u{FFFD}D\n1\u{FFFD}<2")
    }

    func testSoundHints() {
        func hints(_ sound: String?) -> [String: DesktopNotificationCall.Hint] {
            DesktopNotificationCall(PlatformNotificationRequest(identifier: "a", title: "", body: "", soundName: sound), reply: nil, capabilities: full).hints
        }
        XCTAssertEqual(hints(nil)["suppress-sound"], .flag(true))
        XCTAssertEqual(hints("/tmp/a.ogg")["sound-file"], .string("/tmp/a.ogg"))
        XCTAssertEqual(hints("note")["sound-name"], .string("message-new-instant"))
    }

    func testTheSameIdentifierInTwoAccountsStaysSeparate() {
        var log = Log(capabilities: full)
        log.post("m1", account: 1)
        log.post("m1", account: 2)
        log.acknowledge(1, id: 10)
        log.acknowledge(2, id: 11)
        XCTAssertEqual(log.commands, ["notify 1 replaces 0", "notify 2 replaces 0"])
        log.invoke(11, "default")
        XCTAssertEqual(log.events, ["delivered m1/1", "delivered m1/2", "opened m1/2"])
        XCTAssertEqual(log.delivered, ["m1/1"])
    }

    func testReplacementKeepsOneRecordWhenAcknowledgementsArriveOutOfOrder() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.post("m1")
        log.acknowledge(2, id: 21)
        log.acknowledge(1, id: 20)
        XCTAssertEqual(log.commands, ["notify 1 replaces 0", "notify 2 replaces 0", "close 20"])
        XCTAssertEqual(log.delivered, ["m1/1"])
        log.post("m1")
        log.post("m1")
        log.acknowledge(4, id: 21)
        log.acknowledge(3, id: 21)
        XCTAssertEqual(log.commands.suffix(2), ["notify 3 replaces 21", "notify 4 replaces 21"])
        XCTAssertEqual(log.delivered, ["m1/1"])
        XCTAssertEqual(log.pending, [])
    }

    func testRemovalBeforeDeliveryClosesTheLateNotification() {
        var log = Log(capabilities: full)
        log.post("m1")
        XCTAssertEqual(log.store.removePending(identifiers: ["m1"]), [1])
        XCTAssertEqual(log.pending, [])
        log.acknowledge(1, id: 30)
        XCTAssertEqual(log.commands.last, "close 30")
        XCTAssertEqual(log.events, [])
        XCTAssertEqual(log.delivered, [])
    }

    func testRemovingAReplacementAlsoClosesTheAlertItOverwrote() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.acknowledge(1, id: 30)
        log.post("m1")
        log.store.removePending(identifiers: ["m1"])
        log.acknowledge(2, id: 30)
        XCTAssertEqual(log.commands.last, "close 30")
        XCTAssertEqual(log.delivered, [])
    }

    func testRemovingADeliveredAlertKeepsItsReplacement() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.acknowledge(1, id: 30)
        log.post("m1")
        log.removeDelivered("m1")
        XCTAssertEqual(log.commands.last, "notify 2 replaces 30")
        log.acknowledge(2, id: 30)
        XCTAssertEqual(log.delivered, ["m1/1"])
        log.post("m1")
        log.removeDelivered("m1")
        log.fail(3)
        XCTAssertEqual(log.commands.last, "close 30")
        XCTAssertEqual(log.delivered + log.pending, [])
    }

    func testReplacementWithNewIDClosesOnlyRemovedAlerts() {
        var original = Log(capabilities: full)
        original.post("m1")
        original.acknowledge(1, id: 30)
        original.post("m1")
        let calls = original.commands
        var normal = original
        normal.acknowledge(2, id: 31)
        XCTAssertEqual(normal.commands, calls)
        XCTAssertEqual(normal.delivered, ["m1/1"])

        original.removeDelivered("m1")
        for cancelled in [false, true] {
            var log = original
            if cancelled { log.store.removePending(identifiers: ["m1"]) }
            var closed = log
            closed.store.closed(id: 30)
            closed.acknowledge(2, id: 31)
            XCTAssertEqual(closed.commands, cancelled ? calls + ["close 31"] : calls)

            log.acknowledge(2, id: 31)
            XCTAssertEqual(log.commands, calls + (cancelled ? ["close 30", "close 31"] : ["close 30"]))
            XCTAssertEqual(log.delivered, cancelled ? [] : ["m1/1"])
            XCTAssertEqual(log.pending, [])
        }
    }

    func testClosedAlertIsNotClosedAgainWhenCancelledReplacementFails() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.acknowledge(1, id: 30)
        log.post("m1")
        log.removeDelivered("m1")
        log.store.removePending(identifiers: ["m1"])
        log.store.closed(id: 30)
        log.fail(2)
        XCTAssertEqual(log.commands, ["notify 1 replaces 0", "notify 2 replaces 30"])
    }

    func testLosingTheServerDropsEveryRecordAndReturnsUnsentPosts() {
        var log = Log(capabilities: full)
        log.post("old")
        log.acknowledge(1, id: 5)
        log.post("new")
        XCTAssertEqual(log.store.serverLost(), [2])
        XCTAssertEqual(log.delivered + log.pending, [])
        log.post("new")
        XCTAssertEqual(log.commands.last, "notify 3 replaces 0")
        log.acknowledge(2, id: 5)
        XCTAssertEqual(log.delivered, [])
        log.acknowledge(3, id: 5)
        XCTAssertEqual(log.delivered, ["new/1"])
        log.invoke(5, "default")
        XCTAssertEqual(log.events, ["delivered old/1", "delivered new/1", "opened new/1"])
    }

    func testEarlyActionsUseOnlyButtonsOfferedByTheMatchingPost() {
        var log = Log(capabilities: full, reply: reply)
        log.post("a", dismiss: "Read")
        log.reply = nil
        log.post("b")
        log.reply(8, "wrong account")
        log.invoke(8, "dismiss")
        log.invoke(8, "default")
        log.invoke(7, "dismiss")
        log.invoke(7, "dismiss")
        log.acknowledge(2, id: 8)
        log.acknowledge(1, id: 7)
        XCTAssertEqual(log.events, ["delivered b/1", "opened b/1", "delivered a/1", "dismissed a/1"])
        XCTAssertEqual(log.commands.suffix(2), ["close 8", "close 7"])
    }

    func testEarlySignalsCannotAnswerLaterPostsOrSurviveRestart() {
        var log = Log(capabilities: full, reply: reply)
        log.post("first")
        log.reply(5, "old")
        log.post("later")
        log.acknowledge(2, id: 5)
        log.invoke(6, "default")
        _ = log.store.serverLost()
        log.post("restarted")
        log.acknowledge(3, id: 6)
        XCTAssertEqual(log.events, ["delivered later/1", "delivered restarted/1"])
        XCTAssertEqual(log.delivered, ["restarted/1"])
    }

    func testCancelledSupersededAndFailedPostsDiscardEarlyReplies() {
        var log = Log(capabilities: full, reply: reply)
        log.post("cancelled")
        log.reply(1, "cancelled")
        log.store.removePending(identifiers: ["cancelled"])
        log.acknowledge(1, id: 1)
        log.post("failed")
        log.reply(2, "failed")
        log.fail(2)
        log.post("edited")
        log.reply(3, "old")
        log.post("edited")
        log.acknowledge(3, id: 3)
        log.acknowledge(4, id: 4)
        XCTAssertEqual(log.events, ["delivered edited/1"])
        XCTAssertEqual(log.delivered, ["edited/1"])
    }

    func testCloseBeforeActionAndOversizedEarlyReplyAreIgnored() {
        var log = Log(capabilities: full, reply: reply)
        log.post("a")
        log.store.closed(id: 1)
        log.invoke(1, "default")
        log.acknowledge(1, id: 1)
        log.post("b")
        log.reply(2, String(repeating: "🦋", count: 4097))
        log.reply(2, "valid")
        log.acknowledge(2, id: 2)
        XCTAssertEqual(log.events, ["delivered a/1", "delivered b/1", "replied valid b/1"])
        XCTAssertEqual(log.commands.filter { $0.hasPrefix("close") }, ["close 2"])
    }

    func testEarlyActionLimitResetsWhenTheLastPostFails() {
        var log = Log(capabilities: full)
        log.post("lost")
        for id in UInt32(1)...64 { log.invoke(id, "default") }
        log.fail(1)
        log.post("new")
        log.invoke(65, "default")
        log.acknowledge(2, id: 65)
        XCTAssertEqual(log.events, ["delivered new/1", "opened new/1"])
    }

    func testEachActionIsReportedOnce() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.acknowledge(1, id: 1)
        log.invoke(1, "snooze")
        log.invoke(2, "default")
        log.invoke(1, "dismiss")
        XCTAssertEqual(log.events, ["delivered m1/1"])
        log.invoke(1, "default")
        log.invoke(1, "default")
        log.store.closed(id: 1)
        XCTAssertEqual(log.events, ["delivered m1/1", "opened m1/1"])
        XCTAssertEqual(log.delivered, [])
    }

    func testDismissButtonAndReply() {
        var log = Log(capabilities: full, reply: reply)
        log.post("m1", dismiss: "Read")
        log.post("m2")
        log.acknowledge(1, id: 1)
        log.acknowledge(2, id: 2)
        log.invoke(1, "dismiss")
        log.reply(2, "")
        log.reply(2, " \n\t")
        XCTAssertEqual(log.delivered, ["m2/1"])
        log.reply(2, " hi ")
        log.reply(2, "again")
        XCTAssertEqual(log.events.suffix(2), ["dismissed m1/1", "replied  hi  m2/1"])
        var unsupported = Log(capabilities: DesktopNotificationCapabilities(["actions"]), reply: reply)
        unsupported.post("m1")
        unsupported.acknowledge(1, id: 1)
        unsupported.reply(1, "hi")
        XCTAssertEqual(unsupported.events, ["delivered m1/1"])
        XCTAssertEqual(unsupported.delivered, ["m1/1"])
    }

    func testAnAlertClosedByTheUserLeavesNoRecordAndNoResponse() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.acknowledge(1, id: 1)
        log.store.closed(id: 1)
        log.post("m2")
        log.store.closed(id: 2)
        log.acknowledge(2, id: 2)
        XCTAssertEqual(log.events, ["delivered m1/1", "delivered m2/1"])
        XCTAssertEqual(log.delivered + log.pending, [])
    }

    func testClosingTheOldIDKeepsAReplacementWithANewID() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.acknowledge(1, id: 30)
        log.post("m1")
        log.store.closed(id: 30)
        log.acknowledge(2, id: 31)
        XCTAssertEqual(log.delivered, ["m1/1"])
        log.post("m1")
        XCTAssertEqual(log.commands.last, "notify 3 replaces 31")
        log.store.closed(id: 31)
        log.post("m1")
        XCTAssertEqual(log.commands.last, "notify 4 replaces 0")
    }

    func testAFailedPostLeavesNoRecord() {
        var log = Log(capabilities: full)
        log.post("m1")
        log.fail(1)
        log.post("m2")
        log.acknowledge(2, id: 0)
        XCTAssertEqual(log.delivered + log.pending + log.events, [])
    }

    func testUserInfoComesBackUnchanged() {
        var store = DesktopNotificationStore()
        let request = PlatformNotificationRequest(identifier: "a", title: "", body: "", userInfo: ["accountId": Int64(7), "timestamp": Int32(9)])
        _ = store.post(request, call: DesktopNotificationCall(request, reply: nil, capabilities: full))
        _ = store.acknowledge(ticket: 1, id: 1)
        XCTAssertEqual(store.delivered.first?.userInfo["accountId"] as? Int64, 7)
        XCTAssertEqual(store.delivered.first?.userInfo["timestamp"] as? Int32, 9)
    }
}

private struct Log {
    let capabilities: DesktopNotificationCapabilities
    var reply: PlatformNotificationReplyAction?
    var store = DesktopNotificationStore()
    var commands: [String] = []
    var events: [String] = []

    init(capabilities: DesktopNotificationCapabilities, reply: PlatformNotificationReplyAction? = nil) {
        self.capabilities = capabilities
        self.reply = reply
    }

    var delivered: [String] { store.delivered.map(Self.name) }
    var pending: [String] { store.pending.map(Self.name) }

    mutating func post(_ identifier: String, account: Int64 = 1, dismiss: String? = nil) {
        let request = PlatformNotificationRequest(identifier: identifier, title: "", body: "", userInfo: ["accountId": account], dismissButtonTitle: dismiss)
        record(store.post(request, call: DesktopNotificationCall(request, reply: reply, capabilities: capabilities)))
    }

    mutating func acknowledge(_ ticket: UInt64, id: UInt32) { record(store.acknowledge(ticket: ticket, id: id)) }
    mutating func fail(_ ticket: UInt64) { record(store.fail(ticket: ticket)) }
    mutating func invoke(_ id: UInt32, _ action: String) { record(store.invoked(id: id, action: action)) }
    mutating func reply(_ id: UInt32, _ text: String) { record(store.replied(id: id, text: text)) }
    mutating func removeDelivered(_ identifier: String) { record(store.removeDelivered(identifiers: [identifier])) }

    private mutating func record(_ update: DesktopNotificationStore.Update) {
        commands += update.commands.map { command in
            switch command {
            case let .notify(ticket, replaces, _): return "notify \(ticket) replaces \(replaces)"
            case let .close(id): return "close \(id)"
            }
        }
        events += update.events.map { event in
            switch event {
            case let .delivered(notification): return "delivered " + Self.name(notification)
            case let .response(notification, .opened): return "opened " + Self.name(notification)
            case let .response(notification, .replied(text)): return "replied \(text) " + Self.name(notification)
            case let .response(notification, .dismissedWithButton): return "dismissed " + Self.name(notification)
            }
        }
    }

    private static func name(_ notification: PlatformDeliveredNotification) -> String {
        "\(notification.identifier)/\(notification.userInfo["accountId"] as? Int64 ?? 0)"
    }
}
