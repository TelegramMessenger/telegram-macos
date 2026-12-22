import XCTest
import PlatformServices
@testable import PlatformWindows

final class WindowsNotificationTests: XCTestCase {
    private final class Delegate: PlatformNotificationsDelegate {
        var delivered: [PlatformDeliveredNotification] = []
        var responses: [(String, PlatformNotificationResponse)] = []

        func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) {
            delivered.append(notification)
        }

        func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
            responses.append((notification.identifier, response))
        }
    }

    private final class Transport: WindowsToastTransport {
        var shown: [WindowsToast] = []
        var active: Set<WindowsToastIdentity> = []
        var observers: [(WindowsToastEvent) -> Void] = []
        var removed: [WindowsToastIdentity] = []
        var refusesNext = false
        var clearsOnShow = false

        static func valid(_ xml: String) -> Bool {
            guard xml.utf8.count <= WindowsToastBuilder.maximumPayloadBytes else { return false }
            guard xml.hasPrefix("<toast>") && xml.hasSuffix("</toast>") else { return false }
            for scalar in xml.unicodeScalars {
                let value = scalar.value
                let allowed = value == 0x9 || value == 0xA || value == 0xD
                    || (value >= 0x20 && value <= 0xD7FF)
                    || (value >= 0xE000 && value <= 0xFFFD)
                    || (value >= 0x10000 && value <= 0x10FFFF)
                if !allowed { return false }
            }
            return xml.components(separatedBy: "<text>").dropFirst().allSatisfy { part in
                guard let end = part.range(of: "</text>") else { return false }
                let text = String(part[..<end.lowerBound])
                return !text.contains("<") && !text.contains(">")
            }
        }

        func show(_ toast: WindowsToast, completion: @escaping (Bool) -> Void) {
            guard !refusesNext, Self.valid(toast.xml) else {
                refusesNext = false
                completion(false)
                return
            }
            shown.append(toast)
            if !clearsOnShow {
                active.insert(toast.identity)
            }
            completion(true)
        }

        func remove(_ identity: WindowsToastIdentity) {
            removed.append(identity)
            active.remove(identity)
        }

        func list(_ completion: @escaping ([WindowsToastIdentity]) -> Void) {
            completion(Array(active))
        }

        func observe(_ handler: @escaping (WindowsToastEvent) -> Void) -> PlatformObservation {
            observers.append(handler)
            return PlatformBlockObservation({})
        }

        func send(_ event: WindowsToastEvent) {
            observers.forEach { $0(event) }
        }
    }

    private func request(_ identifier: String, account: Int64?, body: String = "hello", category: String? = nil, dismiss: String? = nil) -> PlatformNotificationRequest {
        var info: [String: Any] = ["secret": "do-not-leak"]
        if let account { info["accountId"] = account }
        return PlatformNotificationRequest(identifier: identifier, title: "Title <&>", body: body, categoryIdentifier: category, userInfo: info, dismissButtonTitle: dismiss)
    }

    private func makeCenter(_ transport: Transport, delegate: Delegate) -> WindowsNotificationCenter {
        let center = WindowsNotificationCenter(transport: transport, isolate: { $0() }, deliver: { $0() })
        center.delegate = delegate
        return center
    }

    func testPostReplaceListRemoveAndTwoAccountsShareIdentifier() {
        let transport = Transport(), delegate = Delegate()
        let center = makeCenter(transport, delegate: delegate)
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message"))])

        var errors: [Error?] = []
        center.post(request("same", account: 1, body: "first"), completion: { errors.append($0) })
        center.post(request("same", account: 2, body: "second"), completion: { errors.append($0) })
        XCTAssertEqual(errors.count, 2)
        XCTAssertTrue(errors.allSatisfy { $0 == nil })
        XCTAssertEqual(transport.active.count, 2)
        XCTAssertEqual(delegate.delivered.map(\.identifier), ["same", "same"])
        let identities = transport.shown.map(\.identity)
        XCTAssertNotEqual(identities[0].group, identities[1].group)
        XCTAssertNotEqual(identities[0].tag, identities[1].tag)
        XCTAssertFalse(transport.shown.contains { $0.xml.contains("same") || $0.xml.contains("do-not-leak") || $0.xml.contains("accountId") })

        center.post(request("same", account: 1, body: "replaced"), completion: { errors.append($0) })
        XCTAssertNil(errors.last ?? nil)
        XCTAssertEqual(transport.shown.count, 3)
        XCTAssertEqual(transport.shown[2].identity, identities[0])
        XCTAssertTrue(transport.shown[2].xml.contains("replaced"))
        XCTAssertEqual(transport.active.count, 2)

        var listed: [PlatformDeliveredNotification] = []
        center.delivered { listed = $0 }
        XCTAssertEqual(listed.count, 2)

        center.removeDelivered(identifiers: ["same"])
        XCTAssertTrue(transport.active.isEmpty)
        XCTAssertEqual(transport.removed.count, 2)
        center.delivered { listed = $0 }
        XCTAssertTrue(listed.isEmpty)
    }

    func testOpenReplyAndDismissAreReportedOnceAndLeaveNoRecord() {
        let transport = Transport(), delegate = Delegate()
        let center = makeCenter(transport, delegate: delegate)
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message"))])
        for id in ["open", "reply", "dismiss"] {
            center.post(request(id, account: 1, category: "reply", dismiss: "Dismiss"), completion: { XCTAssertNil($0) })
        }
        XCTAssertEqual(transport.shown.count, 3)
        let openIdentity = transport.shown[0].identity, replyIdentity = transport.shown[1].identity, dismissIdentity = transport.shown[2].identity

        transport.send(.activated(openIdentity))
        transport.send(.activated(openIdentity))
        transport.send(.replied(replyIdentity, "hi"))
        transport.send(.replied(replyIdentity, "hi"))
        transport.send(.dismissed(dismissIdentity))
        transport.send(.dismissed(dismissIdentity))
        XCTAssertEqual(delegate.responses.count, 3)
        XCTAssertEqual(delegate.responses.map(\.0), ["open", "reply", "dismiss"])
        if case .replied("hi") = delegate.responses[1].1 {} else { XCTFail("expected replied") }
        var listed: [PlatformDeliveredNotification] = []
        center.delivered { listed = $0 }
        XCTAssertTrue(listed.isEmpty)
    }

    func testInvalidCharactersAndLongTextStillProduceAcceptedToast() {
        let transport = Transport(), delegate = Delegate()
        let center = makeCenter(transport, delegate: delegate)
        let nasty = "a\u{0}b\u{1}<tag>&\"quote\"'apos'\u{1F600}" + String(repeating: "x<&>", count: 5_000)
        center.post(request("long", account: nil, body: nasty), completion: { XCTAssertNil($0) })
        XCTAssertEqual(transport.shown.count, 1)
        let xml = transport.shown[0].xml
        XCTAssertTrue(Transport.valid(xml))
        XCTAssertLessThanOrEqual(xml.utf8.count, WindowsToastBuilder.maximumPayloadBytes)
        XCTAssertFalse(xml.unicodeScalars.contains { $0.value == 0 || $0.value == 1 })
        XCTAssertTrue(xml.contains("&lt;tag&gt;&amp;&quot;quote&quot;&apos;apos&apos;"))
        XCTAssertEqual(delegate.delivered.map(\.identifier), ["long"])
    }

    func testClearedToastIsNotReportedAsDelivered() {
        let transport = Transport(), delegate = Delegate()
        transport.clearsOnShow = true
        let center = makeCenter(transport, delegate: delegate)
        center.post(request("gone", account: 1), completion: { XCTAssertNil($0) })
        XCTAssertEqual(transport.shown.count, 1)
        XCTAssertTrue(delegate.delivered.isEmpty)
        var listed: [PlatformDeliveredNotification] = []
        center.delivered { listed = $0 }
        XCTAssertTrue(listed.isEmpty)
    }

    func testRejectedReplacementKeepsTheOldRecord() {
        let transport = Transport(), delegate = Delegate()
        let center = makeCenter(transport, delegate: delegate)
        center.post(request("same", account: 1, body: "old"), completion: { XCTAssertNil($0) })
        let oldIdentity = transport.shown[0].identity
        transport.refusesNext = true
        var error: Error?
        center.post(request("same", account: 1, body: "new"), completion: { error = $0 })
        XCTAssertEqual(error as? WindowsNotificationError, .rejected)
        var listed: [PlatformDeliveredNotification] = []
        center.delivered { listed = $0 }
        XCTAssertEqual(listed.map(\.identifier), ["same"])
        XCTAssertEqual(transport.active, [oldIdentity])
    }
}
