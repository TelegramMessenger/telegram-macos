import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsNotificationCenterTests: XCTestCase {
    private let toasts = FakeToasts()
    private let delegate = Delegate()
    private var results: [String] = []
    private lazy var center = makeCenter()

    func testPostReplaceAndRemove() {
        post("m1", title: "one")
        post("m2")
        post("m1", title: "two")
        XCTAssertEqual(Set(toasts.titles), ["two", "m2"])
        XCTAssertEqual(delivered(), ["m1/1", "m2/1"])
        center.removeDelivered(identifiers: ["m1", "missing"])
        XCTAssertEqual(toasts.titles, ["m2"])
        XCTAssertEqual(delivered(), ["m2/1"])
        XCTAssertEqual(delegate.log, ["delivered m1/1", "delivered m2/1", "delivered m1/1"])
        XCTAssertEqual(results, ["m1 ok", "m2 ok", "m1 ok"])
    }

    func testTheSameIdentifierInTwoAccountsStaysSeparate() {
        post("m1", account: 1, title: "first")
        post("m1", account: 2, title: "second")
        XCTAssertEqual(toasts.titles, ["first", "second"])
        toasts.activate("second")
        XCTAssertEqual(delegate.log.last, "opened m1/2")
        XCTAssertEqual(delivered(), ["m1/1"])
        center.removeDelivered(identifiers: ["m1"])
        XCTAssertEqual(toasts.titles, [])
    }

    func testEachActionIsReportedOnceAndLeavesNoRecord() {
        offerReply()
        for (button, input, expected) in [(nil, nil, "opened"), ("Read", nil, "dismissed"), ("Send", "да", "replied да")] as [(String?, String?, String)] {
            post("m1", category: "reply", dismiss: "Read")
            let arguments = toasts.arguments("m1", button: button)
            delegate.log = []
            toasts.activate("m1", button: button, input: input)
            toasts.emit(arguments, input)
            XCTAssertEqual(delegate.log, [expected + " m1/1"])
            XCTAssertEqual(delivered(), [])
        }
    }

    func testAnEmptyReplyIsNotSent() {
        offerReply()
        for input in [nil, "", " \n", String(repeating: "🦋", count: 4097)] as [String?] {
            post("m1", category: "reply")
            delegate.log = []
            toasts.activate("m1", button: "Send", input: input)
            XCTAssertEqual(delegate.log, [])
            XCTAssertEqual(delivered(), [])
        }
    }

    func testCategoryDecidesWhetherReplyIsOffered() {
        offerReply()
        post("m1", category: "reply")
        post("m2")
        post("m3", category: "other")
        XCTAssertEqual(["m1", "m2", "m3"].map { toasts.arguments($0, button: "Send").isEmpty }, [false, true, true])
        center.setCategories([])
        post("m1", category: "reply")
        XCTAssertEqual(toasts.arguments("m1", button: "Send"), "")
    }

    func testReplacedAlertIgnoresButtonsNoLongerOffered() {
        offerReply()
        post("m1", category: "reply", dismiss: "Read")
        let reply = toasts.arguments("m1", button: "Send")
        let dismiss = toasts.arguments("m1", button: "Read")
        XCTAssertFalse(reply.isEmpty || dismiss.isEmpty)
        post("m1")
        delegate.log = []
        toasts.emit(reply, "late")
        toasts.emit(dismiss)
        XCTAssertEqual(delegate.log, [])
        XCTAssertEqual(delivered(), ["m1/1"])
        toasts.activate("m1")
        XCTAssertEqual(delegate.log, ["opened m1/1"])
    }

    func testAClickOnAReplacedAlertStillOpensIt() {
        post("m1", title: "one")
        let arguments = toasts.arguments("one")
        post("m1", title: "two")
        toasts.emit(arguments)
        XCTAssertEqual(delegate.log.last, "opened m1/1")
        XCTAssertEqual(toasts.titles, [])
    }

    func testUnknownArgumentsAreIgnored() {
        post("m1")
        let parts = toasts.arguments("m1").components(separatedBy: ".")
        XCTAssertEqual(parts.count, 3)
        for text in ["", "open", "..", "\(UUID().uuidString).\(parts[1]).open", "\(parts[0]).999.open", "\(parts[0]).\(parts[1]).delete", "\(parts[0]).\(parts[1]).open.open"] {
            toasts.emit(text)
        }
        XCTAssertEqual(delegate.log, ["delivered m1/1"])
        XCTAssertEqual(delivered(), ["m1/1"])
    }

    func testAlertsClearedInWindowsAreForgotten() {
        post("m1")
        post("m2")
        toasts.dismiss("m1")
        toasts.hidesList = true
        XCTAssertEqual(delivered(), ["m1/1", "m2/1"])
        toasts.hidesList = false
        XCTAssertEqual(delivered(), ["m2/1"])
        XCTAssertEqual(delegate.log, ["delivered m1/1", "delivered m2/1"])
    }

    func testAlertsOfAnEarlierRunAreClearedAndCannotAnswer() {
        post("m1")
        let arguments = toasts.arguments("m1")
        center = makeCenter()
        XCTAssertEqual(toasts.titles, [])
        post("m2")
        toasts.emit(arguments)
        XCTAssertEqual(delegate.log, ["delivered m1/1", "delivered m2/1"])
        XCTAssertEqual(delivered(), ["m2/1"])
    }

    func testARefusedPostLeavesTheEarlierAlertAlone() {
        toasts.hidesList = true
        toasts.refuses = true
        post("m1")
        XCTAssertEqual(delivered(), [])
        toasts.refuses = false
        post("m1", title: "one")
        toasts.refuses = true
        post("m1", title: "two")
        XCTAssertEqual(results, ["m1 refused", "m1 ok", "m1 refused"])
        XCTAssertEqual(delegate.log, ["delivered m1/1"])
        toasts.activate("one")
        XCTAssertEqual(delegate.log.last, "opened m1/1")
    }

    func testTheWindowsSettingIsReported() {
        for (setting, status, enabled, supported) in [
            (.enabled, .authorized, true, true), (.disabled, .denied, false, true), (.unavailable, .unsupported, false, false)
        ] as [(WindowsToastSetting, PlatformNotificationAuthorization, Bool, Bool)] {
            toasts.setting = setting
            var log: [Bool] = []
            center.requestAuthorization { log.append($0) }
            center.soundsEnabled { log.append($0) }
            center.authorizationStatus { log.append($0 == status) }
            XCTAssertEqual(log, [enabled, enabled, true])
            XCTAssertEqual(center.isSupported, supported)
        }
        XCTAssertFalse(makeCenter().isSupported)
    }

    func testTheAppPlaysAToneThatIsAFileAndWindowsPlaysTheDefault() {
        let files = [tone, "C:\\Sounds\\two.mp3", "/Sounds/three.ogg"]
        post([files[0], PlatformNotificationRequest.defaultSoundName, nil, files[1], "note", files[2]], to: toneCenter())
        XCTAssertEqual(sounds.played, files.map(file))
        XCTAssertEqual(toasts.silent, [true, false, true, true, false, true])
        XCTAssertEqual(toasts.questions, files.count)
    }

    func testTenQuickNotificationsPlayTheToneOnce() {
        post(Array(repeating: tone, count: 10), to: WindowsNotificationCenter(bus: toasts, isolate: { $0() }, deliver: { $0() }, sounds: { [sounds] in sounds }))
        XCTAssertEqual(sounds.played, [file(tone)])
        XCTAssertEqual(toasts.shown.count, 10)
    }

    func testWindowsPlaysItsOwnSoundUnlessItAllowsEveryNotification() {
        let center = toneCenter()
        toasts.unrestricted = false
        post([tone, nil], to: center)
        XCTAssertEqual(sounds.played, [])
        toasts.unrestricted = true
        post([tone], to: center)
        XCTAssertEqual(sounds.played, [file(tone)])
        XCTAssertEqual(toasts.silent, [false, true, true])
    }

    func testABusThatCannotTellWhatWindowsAllowsLeavesTheSoundToWindows() {
        post([tone], to: WindowsNotificationCenter(bus: PlainToasts(toasts), isolate: { $0() }, deliver: { $0() }, sounds: { [sounds] in sounds }))
        XCTAssertEqual(sounds.played, [])
        XCTAssertEqual(toasts.silent, [false])
    }

    func testAToastThatIsNotShownPlaysNothing() {
        toasts.refuses = true
        post([tone], to: toneCenter())
        XCTAssertEqual(sounds.played, [])
        XCTAssertEqual(toasts.posted, [])
    }

    func testReleasingTheCenterStopsObserving() {
        var owner: WindowsNotificationCenter? = makeCenter()
        XCTAssertNotNil(owner)
        XCTAssertEqual(toasts.observers, 1)
        owner = nil
        XCTAssertEqual(toasts.observers, 0)
    }

    func testQueuedRepliesSurviveReleaseWithoutPostingAnOrphanToast() {
        var work: [() -> Void] = []
        var delivery: [() -> Void] = []
        var owner: WindowsNotificationCenter? = WindowsNotificationCenter(bus: toasts, isolate: { work.append($0) }, deliver: { delivery.append($0) })
        var replies: [Bool] = []
        owner?.requestAuthorization { replies.append(!$0) }
        owner?.authorizationStatus { replies.append($0 == .unsupported) }
        owner?.soundsEnabled { replies.append(!$0) }
        owner?.post(PlatformNotificationRequest(identifier: "m", title: "", body: "")) { replies.append($0 != nil) }
        owner?.delivered { replies.append($0.isEmpty) }
        owner?.pending { replies.append($0.isEmpty) }
        owner = nil
        XCTAssertEqual(toasts.observers, 0)
        work.forEach { $0() }
        XCTAssertTrue(replies.isEmpty)
        delivery.forEach { $0() }
        XCTAssertEqual(replies, Array(repeating: true, count: 6))
        XCTAssertTrue(toasts.posted.isEmpty)
    }

    func testConcurrentPostsEachCompleteOnce() {
        let center = WindowsNotificationCenter(bus: toasts)
        let completed = expectation(description: "completed")
        completed.expectedFulfillmentCount = 200
        completed.assertForOverFulfill = true
        DispatchQueue.concurrentPerform(iterations: 200) { index in
            center.post(PlatformNotificationRequest(identifier: "m\(index % 20)", title: "", body: "", userInfo: ["accountId": Int64(1)])) { error in
                XCTAssertNil(error)
                completed.fulfill()
            }
        }
        wait(for: [completed], timeout: 10)
        let listed = expectation(description: "listed")
        center.delivered { delivered in
            XCTAssertEqual(delivered.count, 20)
            XCTAssertEqual(Set(delivered.map(\.identifier)).count, 20)
            listed.fulfill()
        }
        wait(for: [listed], timeout: 10)
        XCTAssertEqual(toasts.shown.count, 20)
    }

    private let tone = "C:/Users/Someone/AppData/Roaming/Telegram/media/tone"
    private let sounds = PlayedSounds()

    private func toneCenter() -> WindowsNotificationCenter {
        WindowsNotificationCenter(bus: toasts, isolate: { $0() }, deliver: { $0() }, sounds: { [sounds] in sounds }, soundPause: 0)
    }

    private func post(_ tones: [String?], to center: WindowsNotificationCenter) {
        for tone in tones { center.post(PlatformNotificationRequest(identifier: UUID().uuidString, title: "", body: "", soundName: tone), completion: nil) }
    }

    private func file(_ path: String) -> String { URL(fileURLWithPath: path).path }

    private func makeCenter() -> WindowsNotificationCenter {
        let center = WindowsNotificationCenter(bus: toasts, isolate: { $0() }, deliver: { $0() })
        center.delegate = delegate
        return center
    }

    private func offerReply() {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message")
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
    }

    private func post(_ identifier: String, account: Int64 = 1, title: String? = nil, category: String? = nil, dismiss: String? = nil) {
        let request = PlatformNotificationRequest(identifier: identifier, title: title ?? identifier, body: "", categoryIdentifier: category,
                                                  userInfo: ["accountId": account], dismissButtonTitle: dismiss)
        center.post(request) { [self] error in results.append("\(identifier) \(error.map { "\($0)" } ?? "ok")") }
    }

    private func delivered() -> [String] {
        var names: [String] = []
        center.delivered { names = $0.map(label) }
        return names
    }
}

private func label(_ notification: PlatformDeliveredNotification) -> String {
    "\(notification.identifier)/\(notification.userInfo["accountId"] as? Int64 ?? 0)"
}

private final class Delegate: PlatformNotificationsDelegate {
    var log: [String] = []

    func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) { log.append("delivered " + label(notification)) }

    func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        switch response {
        case .opened: log.append("opened " + label(notification))
        case let .replied(text): log.append("replied \(text) " + label(notification))
        case .dismissedWithButton: log.append("dismissed " + label(notification))
        }
    }
}
