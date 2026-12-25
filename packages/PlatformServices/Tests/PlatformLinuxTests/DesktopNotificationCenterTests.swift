import Foundation
@testable import PlatformLinux
import PlatformServices
import XCTest

final class DesktopNotificationCenterTests: XCTestCase {
    private let files = FileManager.default
    private let daemon = FakeDaemon()
    private let delegate = Delegate()
    private var results: [String] = []
    private lazy var center: DesktopNotificationCenter = {
        let center = DesktopNotificationCenter(bus: daemon, isolate: { $0() }, deliver: { $0() })
        center.delegate = delegate
        return center
    }()

    func testPicturesOfAnEarlierRunAreDeleted() throws {
        let cache = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: cache) }
        let folder = try XCTUnwrap(DesktopNotificationStore.startPictures(in: cache))
        let stale = folder.deletingLastPathComponent().appendingPathComponent(String(Int32.max))
        try files.createDirectory(at: stale, withIntermediateDirectories: false)
        try Data([1]).write(to: stale.appendingPathComponent("avatar.png"))
        XCTAssertEqual(DesktopNotificationStore.startPictures(in: cache), folder)
        XCTAssertFalse(files.fileExists(atPath: stale.path))
    }

    func testPostReplaceAndRemove() throws {
        let first = try postPicture("m1", title: "one")
        _ = DesktopNotificationCenter(bus: FakeDaemon(), isolate: { $0() }, deliver: { $0() })
        XCTAssertTrue(files.fileExists(atPath: first.path))
        let second = try postPicture("m1", title: "two")
        XCTAssertFalse(files.fileExists(atPath: first.path))
        post("m2")
        XCTAssertNil(daemon.calls.last?.hints["image-path"])
        XCTAssertEqual(daemon.shown, [1: "two", 2: "m2"])
        XCTAssertEqual(delivered(), ["m1/1", "m2/1"])
        center.removeDelivered(identifiers: ["m1", "missing"])
        XCTAssertFalse(files.fileExists(atPath: second.path))
        XCTAssertEqual(daemon.shown, [2: "m2"])
        XCTAssertEqual(delivered(), ["m2/1"])
        XCTAssertEqual(delegate.log, ["delivered m1/1", "delivered m1/1", "delivered m2/1"])
        XCTAssertEqual(results, ["m1 ok", "m1 ok", "m2 ok"])
    }

    func testQuittingTakesTheNotificationsAway() {
        post("m1")
        post("m2", account: 2)
        NotificationCenter.default.post(name: Platform.current.application.notification(.willTerminate), object: nil)
        XCTAssertEqual(daemon.shown, [:])
        XCTAssertEqual(delivered(), [])
    }

    func testTheAppPlaysTheSoundWhenTheServerCannot() {
        XCTAssertEqual(sounds(of: ["default", nil, "/tone.ogg"], server: ["body"]), ["message-new-instant", "/tone.ogg"])
        XCTAssertEqual(sounds(of: ["default"], server: ["body", "sound"]), [])
        XCTAssertEqual(sounds(of: ["default"], server: ["body"], rejects: true), [])
        XCTAssertEqual(sounds(of: ["default", "/tone.ogg"], server: ["body"], pause: 60), ["message-new-instant"])
    }

    func testDoNotDisturbKeepsTheAppSilent() {
        for (isInhibited, played) in [(nil, []), (true, []), (false, ["message-new-instant"])] as [(Bool?, [String])] {
            XCTAssertEqual(sounds(of: ["default"], server: ["body", "inhibitions"], isInhibited: isInhibited), played)
        }
        XCTAssertEqual(sounds(of: ["default"], server: ["body"], isInhibited: true), [])
    }

    func testSoundsAreEnabledWithEveryServer() {
        for (names, expected) in [(["body"], true), (["sound"], true), (nil, false)] as [([String]?, Bool)] {
            let daemon = FakeDaemon()
            daemon.names = names
            var isEnabled: Bool?
            DesktopNotificationCenter(bus: daemon, isolate: { $0() }, deliver: { $0() }).soundsEnabled { isEnabled = $0 }
            XCTAssertEqual(isEnabled, expected)
        }
    }

    func testTheSameIdentifierInTwoAccountsStaysSeparate() {
        post("m1", account: 1)
        post("m1", account: 2)
        XCTAssertEqual(daemon.shown.count, 2)
        daemon.emit(.invoked(2, action: "default"))
        XCTAssertEqual(delegate.log.last, "opened m1/2")
        XCTAssertEqual(delivered(), ["m1/1"])
        XCTAssertEqual(daemon.shown.count, 1)
    }

    func testPostsWaitForTheServerAndCanBeRemovedMeanwhile() {
        daemon.holdsCapabilities = true
        post("m1")
        post("m2")
        XCTAssertEqual(pending(), ["m1/1", "m2/1"])
        center.removePending(identifiers: ["m1"])
        XCTAssertEqual(results, ["m1 cancelled"])
        daemon.answerCapabilities()
        XCTAssertEqual(daemon.shown, [1: "m2"])
        XCTAssertEqual(pending(), [])
        XCTAssertEqual(results, ["m1 cancelled", "m2 ok"])
    }

    func testQueuedReplacementOnlySubmitsLatestContentForItsAccount() {
        daemon.holdsCapabilities = true
        post("m1", title: "original")
        post("m1", account: 2, title: "other account")
        post("m1", title: "updated")
        XCTAssertEqual(pending(), ["m1/2", "m1/1"])
        daemon.answerCapabilities()
        XCTAssertEqual(daemon.calls.map(\.summary), ["other account", "updated"])
        XCTAssertEqual(results, ["m1 cancelled", "m1 ok", "m1 ok"])
        XCTAssertEqual(delivered(), ["m1/2", "m1/1"])
    }

    func testRemovalBeforeTheAcknowledgementClosesTheAlert() throws {
        daemon.holdsReplies = true
        let file = try postPicture("m1")
        XCTAssertEqual(pending(), ["m1/1"])
        center.removePending(identifiers: ["m1"])
        XCTAssertFalse(files.fileExists(atPath: file.path))
        XCTAssertEqual(results, ["m1 cancelled"])
        center.removePending(identifiers: ["m1"])
        daemon.answer(0)
        XCTAssertEqual(daemon.shown, [:])
        XCTAssertEqual(delivered() + pending(), [])
        XCTAssertEqual(delegate.log, [])
        XCTAssertEqual(results, ["m1 cancelled"])
    }

    func testRemovalCancelsAllInFlightPostsAndPreservesRepost() {
        daemon.holdsReplies = true
        post("m1", title: "first")
        post("m1", title: "second")
        center.removePending(identifiers: ["m1"])
        XCTAssertEqual(results, ["m1 cancelled", "m1 cancelled"])
        post("m1", title: "third")
        daemon.answer(0)
        daemon.answer(1)
        daemon.answer(2)
        XCTAssertEqual(results, ["m1 cancelled", "m1 cancelled", "m1 ok"])
        XCTAssertEqual(daemon.shown, [3: "third"])
        XCTAssertEqual(delivered(), ["m1/1"])
        XCTAssertEqual(delegate.log, ["delivered m1/1"])
    }

    func testCancellingRejectedReplacementStillRemovesThePreviousAlert() throws {
        let (original, refused) = try rejectedReplacement()
        center.removeDelivered(identifiers: ["m1"])
        center.removePending(identifiers: ["m1"])
        daemon.answer(0)
        XCTAssertFalse(files.fileExists(atPath: original.path))
        XCTAssertFalse(files.fileExists(atPath: refused.path))
        XCTAssertEqual(daemon.shown, [:])
        XCTAssertEqual(results, ["m1 ok", "m1 cancelled"])
        XCTAssertEqual(delivered() + pending(), [])
    }

    func testRejectedReplacementKeepsTheOriginalUnlessRemoved() throws {
        let (original, refused) = try rejectedReplacement()
        center.removePending(identifiers: ["m1"])
        daemon.answer(0)
        XCTAssertFalse(files.fileExists(atPath: refused.path))
        let rejected = try postPicture("m1", title: "retry")
        daemon.answer(1)
        XCTAssertEqual(results, ["m1 ok", "m1 cancelled", "m1 rejected"])
        XCTAssertEqual(daemon.shown, [1: "original"])
        XCTAssertEqual(delivered(), ["m1/1"])
        XCTAssertTrue(files.fileExists(atPath: original.path))
        XCTAssertFalse(files.fileExists(atPath: rejected.path))
    }

    func testInitialPostsKeepOnlyTheLastAcceptedRevisionInAnyReplyOrder() throws {
        daemon.holdsReplies = true
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            for mask in 0..<8 {
                let start = daemon.calls.count
                let events = delegate.log.count
                let accepted = (0..<3).filter { mask & (1 << $0) != 0 }
                let pictures = try (0..<3).map { revision in
                    daemon.rejects = !accepted.contains(revision)
                    return try postPicture("story", title: String(revision))
                }
                XCTAssertTrue(pictures.allSatisfy { files.fileExists(atPath: $0.path) })
                let winner = accepted.last.map(String.init)
                XCTAssertEqual(daemon.shown.count, accepted.count)
                order.forEach { daemon.answer(start + $0) }
                XCTAssertTrue(pending().isEmpty)
                XCTAssertEqual(Array(results.dropFirst(start)), order.map { accepted.contains($0) ? "story ok" : "story rejected" })
                XCTAssertEqual(daemon.shown.count, winner == nil ? 0 : 1)
                XCTAssertEqual(delegate.log.count, events + (winner == nil ? 0 : 1))
                center.delivered { XCTAssertEqual($0.map { $0.userInfo["revision"] as? String }, accepted.suffix(1).map(String.init)) }
                for (index, file) in pictures.enumerated() {
                    XCTAssertEqual(files.fileExists(atPath: file.path), String(index) == winner)
                }
                if let winner {
                    let id = try XCTUnwrap(daemon.shown.keys.first)
                    XCTAssertEqual(daemon.shown[id], winner)
                    daemon.emit(.invoked(id, action: "default"))
                    XCTAssertEqual(delegate.log.last, "opened story/1")
                    XCTAssertEqual(delegate.lastResponseRevision, winner)
                }
                XCTAssertTrue(daemon.shown.isEmpty)
                XCTAssertTrue(pictures.allSatisfy { !files.fileExists(atPath: $0.path) })
            }
        }
    }

    func testNewerSuccessReleasesThePictureOfAnUnansweredPostImmediately() throws {
        daemon.holdsReplies = true
        var image = PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([1, 2, 3, 255])))
        let hasImage = { [weak storage = image?.storage] in storage != nil }
        post("m", image: image)
        image = nil
        XCTAssertTrue(hasImage())
        let second = try postPicture("m", title: "second")
        daemon.rejects = true
        post("m", title: "third")
        daemon.answer(1)
        XCTAssertFalse(hasImage())
        XCTAssertTrue(files.fileExists(atPath: second.path))
        daemon.close(id: 2)
        XCTAssertFalse(files.fileExists(atPath: second.path))
        daemon.answer(2)
        daemon.answer(0)
        XCTAssertTrue(daemon.shown.isEmpty)
        XCTAssertTrue(delivered().isEmpty)
        XCTAssertEqual(results, ["m ok", "m rejected", "m ok"])
        XCTAssertEqual(delegate.log, ["delivered m/1"])
    }

    func testEarlyReplyToFirstPostSurvivesRejectedUpdateAndClose() {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message")
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
        daemon.holdsReplies = true
        post("m", title: "first", category: "reply")
        post("m", account: 2)
        daemon.rejects = true
        post("m", title: "second")
        daemon.answer(0)
        daemon.emit(.replied(1, text: "yes"))
        daemon.close(id: 1)
        XCTAssertTrue(delegate.log.isEmpty)
        daemon.answer(2)
        daemon.answer(1)
        XCTAssertEqual(delegate.log, ["delivered m/1", "replied yes m/1", "delivered m/2"])
        XCTAssertEqual(delegate.lastResponseRevision, "first")
        XCTAssertEqual(delivered(), ["m/2"])
        XCTAssertEqual(daemon.shown, [2: "m"])
    }

    func testCancellingAnInitialBurstDiscardsItsAcceptedBannerAndEarlyAction() throws {
        daemon.holdsReplies = true
        let first = try postPicture("m", title: "first")
        post("m", title: "second")
        daemon.emit(.invoked(1, action: "default"))
        daemon.answer(0)
        center.removePending(identifiers: ["m"])
        XCTAssertFalse(files.fileExists(atPath: first.path))
        XCTAssertEqual(daemon.shown, [2: "second"])
        post("m", title: "repost")
        daemon.answer(2)
        daemon.answer(1)
        XCTAssertEqual(daemon.shown, [3: "repost"])
        XCTAssertEqual(delegate.log, ["delivered m/1"])
        XCTAssertEqual(results, ["m ok", "m cancelled", "m ok"])
    }

    func testRestartRetriesOnlyTheLastUnansweredPostOfABurst() throws {
        daemon.holdsReplies = true
        let first = try postPicture("m", title: "first")
        let second = try postPicture("m", title: "second")
        post("m", title: "third")
        daemon.answer(0)
        daemon.holdsReplies = false
        daemon.restart()
        daemon.answer(1)
        XCTAssertFalse(files.fileExists(atPath: first.path))
        XCTAssertFalse(files.fileExists(atPath: second.path))
        XCTAssertEqual(daemon.shown, [1: "third"])
        XCTAssertEqual(results, ["m ok", "m cancelled", "m ok"])
        XCTAssertEqual(delegate.log, ["delivered m/1"])
    }

    func testRejectedEditKeepsLastAcceptedReplacementInEitherReplyOrder() throws {
        for (index, order) in [[0, 1], [3, 2]].enumerated() {
            let id = UInt32(index + 1)
            daemon.holdsReplies = false
            daemon.rejects = false
            let original = try postPicture("m", title: "original")
            daemon.holdsReplies = true
            let accepted = try postPicture("m", title: "accepted")
            daemon.rejects = true
            let refused = try postPicture("m", title: "refused")
            XCTAssertTrue(files.fileExists(atPath: accepted.path))
            order.forEach(daemon.answer)
            XCTAssertEqual(daemon.shown, [id: "accepted"])
            XCTAssertEqual(pending(), [])
            center.delivered { XCTAssertEqual($0.first?.userInfo["revision"] as? String, "accepted") }
            XCTAssertFalse(files.fileExists(atPath: original.path))
            XCTAssertFalse(files.fileExists(atPath: refused.path))
            XCTAssertTrue(files.fileExists(atPath: accepted.path))
            daemon.emit(.invoked(id, action: "default"))
            XCTAssertEqual(delegate.log.last, "opened m/1")
            XCTAssertFalse(files.fileExists(atPath: accepted.path))
            XCTAssertTrue(daemon.shown.isEmpty)
        }
    }

    func testLateReplacementDoesNotRollBackANewerSuccess() throws {
        post("m")
        daemon.holdsReplies = true
        let older = try postPicture("m", title: "older")
        let newer = try postPicture("m", title: "newer")
        daemon.answer(1)
        XCTAssertFalse(files.fileExists(atPath: older.path))
        daemon.answer(0)
        XCTAssertEqual(daemon.shown, [1: "newer"])
        center.delivered { XCTAssertEqual($0.first?.userInfo["revision"] as? String, "newer") }
        XCTAssertFalse(files.fileExists(atPath: older.path))
        XCTAssertTrue(files.fileExists(atPath: newer.path))
    }

    func testAcceptedEditReleasesOlderPicturesWhileAnotherEditIsPending() throws {
        post("m")
        post("other")
        daemon.holdsReplies = true
        var image = PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([1, 2, 3, 255])))
        let hasImage = { [weak storage = image?.storage] in storage != nil }
        post("m", image: image)
        image = nil
        let older = try postPicture("m", title: "older")
        let other = try postPicture("other", title: "separate")
        let accepted = try postPicture("m", title: "accepted")
        daemon.rejects = true
        post("m")
        post("other")
        XCTAssertTrue(hasImage())
        daemon.answer(3)
        XCTAssertFalse(hasImage())
        XCTAssertFalse(files.fileExists(atPath: older.path))
        XCTAssertTrue(files.fileExists(atPath: other.path))
        [5, 4, 2, 1, 0].forEach(daemon.answer)
        XCTAssertEqual(daemon.shown, [1: "accepted", 2: "separate"])
        XCTAssertTrue(files.fileExists(atPath: accepted.path))
        XCTAssertTrue(files.fileExists(atPath: other.path))
        XCTAssertEqual(results, ["m ok", "other ok", "m ok", "other rejected", "m rejected", "other ok", "m ok", "m ok"])
    }

    func testRemovalBeforeRejectionDoesNotCompleteTwice() {
        daemon.holdsReplies = true
        daemon.rejects = true
        post("m1")
        center.removePending(identifiers: ["m1"])
        daemon.answer(0)
        XCTAssertEqual(results, ["m1 cancelled"])
        XCTAssertEqual(delivered() + pending(), [])
    }

    func testAcknowledgementsOutOfOrderLeaveOneAlert() {
        daemon.holdsReplies = true
        post("m1", title: "one")
        post("m1", title: "two")
        daemon.answer(1)
        daemon.answer(0)
        XCTAssertEqual(daemon.shown, [2: "two"])
        XCTAssertEqual(delivered(), ["m1/1"])
        XCTAssertEqual(delegate.log, ["delivered m1/1"])
    }

    func testRestartForgetsOldAlertsAndPostsUnansweredOnesForTheNewServer() throws {
        let file = try postPicture("old")
        daemon.holdsReplies = true
        post("new", body: "1 < 2")
        XCTAssertEqual(daemon.calls.last?.body, "1 &lt; 2")
        daemon.holdsReplies = false
        daemon.names = ["body"]
        daemon.restart()
        XCTAssertFalse(files.fileExists(atPath: file.path))
        XCTAssertEqual(daemon.calls.last?.body, "1 < 2")
        XCTAssertEqual(daemon.calls.last?.actions, [])
        XCTAssertEqual(daemon.shown, [1: "new"])
        XCTAssertEqual(delivered(), ["new/1"])
        XCTAssertEqual(pending(), [])
        daemon.answer(0)
        XCTAssertEqual(results, ["old ok", "new ok"])
        XCTAssertEqual(delivered(), ["new/1"])
    }

    func testRestartCancelsRemovedPostsAndIgnoresTheOldServersCapabilities() {
        daemon.holdsReplies = true
        post("m1")
        center.removePending(identifiers: ["m1"])
        daemon.holdsCapabilities = true
        daemon.restart()
        XCTAssertEqual(results, ["m1 cancelled"])
        daemon.restart()
        daemon.answerCapabilities(["sound"])
        var sounds: [Bool] = []
        center.soundsEnabled { sounds.append($0) }
        XCTAssertEqual(sounds, [])
        daemon.answerCapabilities(["body"])
        XCTAssertEqual(sounds, [true])
        post("m2")
        XCTAssertNil(daemon.calls.last?.hints["suppress-sound"])
    }

    func testNoServerIsReportedAndRecovers() {
        daemon.names = nil
        post("m1")
        XCTAssertEqual(results, ["m1 unavailable"])
        XCTAssertFalse(center.isSupported)
        var status: [PlatformNotificationAuthorization] = []
        center.authorizationStatus { status.append($0) }
        daemon.names = ["body", "sound"]
        daemon.restart()
        center.authorizationStatus { status.append($0) }
        XCTAssertEqual(status, [.unsupported, .authorized])
        XCTAssertTrue(center.isSupported)
        post("m2", image: PlatformImage(width: 0, height: 1, storage: PlatformImage.empty.storage))
        XCTAssertNil(daemon.calls.last?.hints["image-path"])
        XCTAssertEqual(delivered(), ["m2/1"])
    }

    func testARejectedPostLeavesNoRecord() {
        daemon.rejects = true
        post("m1")
        XCTAssertEqual(results, ["m1 rejected"])
        XCTAssertEqual(delivered() + pending(), [])
        XCTAssertEqual(delegate.log, [])
    }

    func testCategoryDecidesWhetherReplyIsOffered() {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message")
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
        post("m1", category: "reply")
        post("m2")
        XCTAssertEqual(daemon.calls.map { $0.offers(.reply) }, [true, false])
        daemon.emit(.replied(2, text: "no"))
        daemon.emit(.replied(1, text: "yes"))
        daemon.emit(.replied(1, text: "again"))
        XCTAssertEqual(delegate.log.suffix(1), ["replied yes m1/1"])
        XCTAssertEqual(delivered(), ["m2/1"])
        daemon.names = ["actions"]
        daemon.restart()
        post("m3", category: "reply")
        XCTAssertEqual(daemon.calls.last?.offers(.reply), false)
    }

    func testEarlyReplySurvivesCloseAndOutOfOrderAcknowledgements() {
        let reply = PlatformNotificationReplyAction(identifier: "reply", title: "Reply", buttonTitle: "Send", placeholder: "Message")
        center.setCategories([PlatformNotificationCategory(identifier: "reply", reply: reply)])
        daemon.holdsReplies = true
        post("m", account: 1, category: "reply")
        post("m", account: 2, category: "reply")
        daemon.emit(.replied(2, text: " \n"))
        daemon.emit(.replied(2, text: " yes "))
        daemon.emit(.invoked(2, action: "default"))
        daemon.close(id: 2)
        daemon.emit(.invoked(1, action: "default"))
        XCTAssertTrue(delegate.log.isEmpty)
        daemon.answer(1)
        daemon.answer(0)
        XCTAssertEqual(delegate.log, ["delivered m/2", "replied  yes  m/2", "delivered m/1", "opened m/1"])
        XCTAssertEqual(results, ["m ok", "m ok"])
        XCTAssertTrue(daemon.shown.isEmpty)
        XCTAssertTrue(delivered().isEmpty)
    }

    func testActionDuringReplacementCannotBeRepeatedAfterAcknowledgement() {
        post("m")
        daemon.holdsReplies = true
        post("m", title: "edited")
        daemon.emit(.invoked(1, action: "default"))
        daemon.answer(0)
        XCTAssertTrue(delivered().isEmpty)
        XCTAssertTrue(daemon.shown.isEmpty)
        daemon.emit(.invoked(1, action: "default"))
        XCTAssertEqual(delegate.log.filter { $0 == "opened m/1" }.count, 1)
    }

    func testAnAlertClosedByTheUserLeavesNoRecord() throws {
        let file = try postPicture("m1")
        daemon.emit(.closed(1))
        XCTAssertFalse(files.fileExists(atPath: file.path))
        XCTAssertEqual(delivered(), [])
        XCTAssertEqual(delegate.log, ["delivered m1/1"])
    }

    func testClosingAReplacementBeforeItsAcknowledgementKeepsItClosed() {
        post("m1")
        daemon.holdsReplies = true
        post("m1", title: "updated")
        XCTAssertEqual(daemon.shown, [1: "updated"])
        daemon.close(id: 1)
        daemon.answer(0)
        XCTAssertEqual(delivered() + pending(), [])
        daemon.emit(.invoked(1, action: "default"))
        XCTAssertEqual(delegate.log, ["delivered m1/1", "delivered m1/1"])
    }

    func testStaleAcknowledgementCannotReopenAClosedReplacement() {
        post("m1")
        daemon.holdsReplies = true
        post("m1", title: "second")
        post("m1", title: "third")
        daemon.close(id: 1)
        daemon.answer(0)
        daemon.answer(1)
        XCTAssertEqual(delivered() + pending(), [])
    }

    func testReleasingTheCenterStopsObserving() {
        var owner: DesktopNotificationCenter? = DesktopNotificationCenter(bus: daemon, isolate: { $0() }, deliver: { $0() })
        XCTAssertNotNil(owner)
        XCTAssertEqual(daemon.observers, 1)
        owner = nil
        XCTAssertEqual(daemon.observers, 0)
    }

    func testReleaseBeforeIsolationRunsCompletesAllRequestsOnDeliveryQueue() {
        var work: [() -> Void] = [], delivery: [() -> Void] = []
        var owner: DesktopNotificationCenter? = DesktopNotificationCenter(bus: daemon, isolate: { work.append($0) }, deliver: { delivery.append($0) })
        var results: [String] = []
        owner?.requestAuthorization { allowed in XCTAssertFalse(allowed); results.append("access") }
        owner?.authorizationStatus { status in XCTAssertEqual(status, .unsupported); results.append("status") }
        owner?.soundsEnabled { enabled in XCTAssertFalse(enabled); results.append("sounds") }
        owner?.post(PlatformNotificationRequest(identifier: "m", title: "", body: "")) { error in
            XCTAssertEqual(error as? DesktopNotificationError, .cancelled)
            results.append("post")
        }
        owner?.delivered { items in XCTAssertTrue(items.isEmpty); results.append("delivered") }
        owner?.pending { items in XCTAssertTrue(items.isEmpty); results.append("pending") }
        owner = nil
        XCTAssertEqual(daemon.observers, 0)
        work.forEach { $0() }
        XCTAssertTrue(daemon.calls.isEmpty)
        XCTAssertTrue(results.isEmpty)
        delivery.forEach { $0() }
        XCTAssertEqual(results, ["access", "status", "sounds", "post", "delivered", "pending"])
    }

    func testReleaseCompletesRequestsWaitingForTheDaemon() {
        for connecting in [true, false] {
            let daemon = FakeDaemon()
            daemon.holdsCapabilities = connecting
            daemon.holdsReplies = true
            var delivery: [() -> Void] = []
            var owner: DesktopNotificationCenter? = DesktopNotificationCenter(bus: daemon, isolate: { $0() }, deliver: { delivery.append($0) })
            var replies: [Bool] = []
            var errors: [DesktopNotificationError?] = []
            owner?.requestAuthorization { replies.append($0) }
            owner?.post(PlatformNotificationRequest(identifier: "m", title: "", body: "")) { errors.append($0 as? DesktopNotificationError) }
            owner = nil
            XCTAssertEqual(daemon.observers, 0)
            if connecting { daemon.answerCapabilities() } else { daemon.answer(0) }
            XCTAssertTrue(replies.isEmpty)
            XCTAssertTrue(errors.isEmpty)
            delivery.forEach { $0() }
            XCTAssertEqual(replies, [!connecting])
            XCTAssertEqual(errors, [.cancelled])
        }
    }

    func testConcurrentPostsEachCompleteOnce() {
        let center = DesktopNotificationCenter(bus: daemon)
        let connected = expectation(description: "connected")
        center.requestAuthorization {
            XCTAssertTrue($0)
            connected.fulfill()
        }
        wait(for: [connected], timeout: 10)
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
            XCTAssertEqual(Set(delivered.map(\.identifier)).count, 20)
            XCTAssertEqual(delivered.count, 20)
            listed.fulfill()
        }
        wait(for: [listed], timeout: 10)
        XCTAssertEqual(daemon.shown.count, 20)
    }

    private func rejectedReplacement() throws -> (URL, URL) {
        let original = try postPicture("m1", title: "original")
        daemon.holdsReplies = true
        daemon.rejects = true
        return (original, try postPicture("m1", title: "replacement"))
    }

    private func postPicture(_ identifier: String, title: String? = nil) throws -> URL {
        let image = try XCTUnwrap(PlatformImage(width: 1, height: 1, pixels: PlatformPixels(premultipliedRGBA: Data([1, 2, 3, 255]))))
        post(identifier, title: title, image: image)
        let hint = try XCTUnwrap(daemon.calls.last?.hints["image-path"], "Missing sender picture")
        guard case let .string(uri) = hint else { throw DesktopNotificationError.rejected }
        let file = try XCTUnwrap(URL(string: uri))
        XCTAssertTrue(file.isFileURL)
        let folder = try files.attributesOfItem(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual((folder[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        XCTAssertTrue(try Data(contentsOf: file).starts(with: [137, 80, 78, 71, 13, 10, 26, 10]))
        return file
    }

    private func post(_ identifier: String, account: Int64 = 1, title: String? = nil, body: String = "", category: String? = nil, image: PlatformImage? = nil) {
        let request = PlatformNotificationRequest(identifier: identifier, title: title ?? identifier, body: body, categoryIdentifier: category,
                                                  userInfo: ["accountId": account, "revision": title ?? identifier], image: image)
        center.post(request) { [self] error in results.append("\(identifier) \(error.map { "\($0)" } ?? "ok")") }
    }

    private func sounds(of names: [String?], server: [String], isInhibited: Bool? = nil, rejects: Bool = false, pause: TimeInterval = 0) -> [String] {
        let daemon = FakeDaemon()
        (daemon.names, daemon.isInhibited, daemon.rejects) = (server, isInhibited, rejects)
        let sounds = PlayedSounds()
        let center = DesktopNotificationCenter(bus: daemon, isolate: { $0() }, deliver: { $0() }, sounds: { sounds }, soundPause: pause)
        for (index, name) in names.enumerated() { center.post(PlatformNotificationRequest(identifier: "m\(index)", title: "", body: "", soundName: name), completion: nil) }
        XCTAssertEqual(daemon.calls.count, names.count)
        return sounds.played
    }

    private func delivered() -> [String] { labels(center.delivered) }
    private func pending() -> [String] { labels(center.pending) }

    private func labels(_ read: (@escaping ([PlatformDeliveredNotification]) -> Void) -> Void) -> [String] {
        var names: [String] = []
        read { names = $0.map(label) }
        return names
    }
}

private func label(_ notification: PlatformDeliveredNotification) -> String {
    "\(notification.identifier)/\(notification.userInfo["accountId"] as? Int64 ?? 0)"
}

private final class Delegate: PlatformNotificationsDelegate {
    private(set) var log: [String] = []
    private(set) var lastResponseRevision: String?

    func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) { log.append("delivered " + label(notification)) }

    func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        lastResponseRevision = notification.userInfo["revision"] as? String
        switch response {
        case .opened: log.append("opened " + label(notification))
        case let .replied(text): log.append("replied \(text) " + label(notification))
        case .dismissedWithButton: log.append("dismissed " + label(notification))
        }
    }
}

private final class PlayedSounds: PlatformSounds, PlatformSound {
    private(set) var played: [String] = []
    private var opened = ""
    var volume: Float = 1

    func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
    func beep() {}
    func playSystemSound(contentsOf url: URL) -> Bool { false }
    func sound(named name: String) -> PlatformSound? { open(name) }
    func sound(contentsOf url: URL, byReference: Bool) -> PlatformSound? { open(url.path) }
    func sound(data: Data) -> PlatformSound? { nil }
    func play() -> Bool { played.append(opened); return true }
    func stop() -> Bool { true }

    private func open(_ sound: String) -> PlatformSound {
        opened = sound
        return self
    }
}

private final class FakeDaemon: DesktopNotificationBus {
    var names: [String]? = ["actions", "body", "body-markup", "inline-reply", "sound"]
    var holdsCapabilities = false
    var holdsReplies = false
    var rejects = false
    var isInhibited: Bool?
    private(set) var calls: [DesktopNotificationCall] = []
    private(set) var shown: [UInt32: String] = [:]
    private var lastID: UInt32 = 0
    private var handlers: [UUID: (DesktopNotificationSignal) -> Void] = [:]
    private var questions: [([String]?) -> Void] = []
    private var answers: [Int: () -> Void] = [:]
    private var heldAnswers = 0

    var observers: Int { handlers.count }

    func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation {
        let id = UUID()
        handlers[id] = handler
        return PlatformBlockObservation { [weak self] in self?.handlers[id] = nil }
    }

    func capabilities(_ reply: @escaping ([String]?) -> Void) {
        if holdsCapabilities { questions.append(reply) } else { reply(names) }
    }

    func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void) {
        calls.append(call)
        let id: UInt32?
        if rejects { id = nil }
        else if shown[replaces] != nil { id = replaces }
        else { lastID += 1; id = lastID }
        if let id { shown[id] = call.summary }
        guard holdsReplies else { return reply(id) }
        answers[heldAnswers] = { reply(id) }
        heldAnswers += 1
    }

    func close(id: UInt32) {
        if shown.removeValue(forKey: id) != nil { emit(.closed(id)) }
    }

    func isInhibited(_ reply: @escaping (Bool?) -> Void) { reply(isInhibited) }

    func emit(_ signal: DesktopNotificationSignal) { Array(handlers.values).forEach { $0(signal) } }
    func answer(_ index: Int) { answers.removeValue(forKey: index)?() }
    func answerCapabilities() { answerCapabilities(names) }
    func answerCapabilities(_ names: [String]?) { questions.removeFirst()(names) }

    func restart() {
        shown = [:]
        lastID = 0
        emit(.serverChanged)
    }
}
