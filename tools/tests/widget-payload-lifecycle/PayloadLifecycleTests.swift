import Foundation
import XCTest

struct TestStrings {
    let htmlWidgetStoreWidgetUnavailable = "Widget unavailable"
}

func strings() -> TestStrings { TestStrings() }

struct HTMLBubbleSummary {
    let plainText: String
    let isWidget: Bool

    init(_ html: String) {
        plainText = html
        isWidget = html.contains("<script")
    }
}

enum HTMLWidgetPayload {
    static var requests: [String: (String?) -> Void] = [:]

    static func decode(_ payload: Data, completion: @escaping (String?) -> Void) {
        requests[String(data: payload, encoding: .utf8)!] = completion
    }

    static func finish(_ key: String, html: String?) {
        requests.removeValue(forKey: key)?(html)
    }
}

final class PreparedHost {
    var discarded = false
    func discard() { discarded = true }
}

final class PreparedValue {
    let value = PreparedHost()
}

final class EventLog {
    var values: [String] = []
}

final class BubbleSlot {
    var drop: (() -> Void)?
    let events: EventLog

    init(_ events: EventLog) {
        self.events = events
        drop = { events.values.append("drop") }
    }

    func markLive(_ value: Bool) { events.values.append("live:\(value)") }
    func setNeedsUpdate() { events.values.append("needsUpdate") }
}

final class WidgetBubble {
    let slot: BubbleSlot
    let events: EventLog
    var html = ""

    init(_ events: EventLog) {
        self.events = events
        slot = BubbleSlot(events)
    }

    func clearSnapshot() { events.values.append("clearSnapshot") }

    func morph(html: String, completion: @escaping (Bool) -> Void) {
        self.html = html
        events.values.append("morph")
        completion(true)
    }
}

final class HTMLBubbleState {
    let lock = NSLock()
    var payloadGeneration = 0
    var loadingPayload = false
    var currentSource = ""
    var body = ""
    var summary = HTMLBubbleSummary("")
    var sourceMayHavePins = false
    var version = 0
    var twidgetLayouts = [String: Int]()
    var twidgetPrepared: PreparedValue?
    var twidgetBubble: WidgetBubble?
    var remotePreparedDrops = 0
    var notifications = 0
    var onNotify: (() -> Void)?
    let events = EventLog()

    static func containsASCII(_ value: String, _ needle: String) -> Bool { value.contains(needle) }

    func dropRemotePrepared() {
        remotePreparedDrops += 1
        events.values.append("dropRemotePrepared")
    }

    func notify() {
        XCTAssertTrue(Thread.isMainThread)
        notifications += 1
        events.values.append("notify")
        onNotify?()
    }

__LOAD__
}

final class WidgetPayloadLifecycleTests: XCTestCase {
    override func setUp() {
        HTMLWidgetPayload.requests.removeAll()
    }

    override func tearDown() {
        HTMLWidgetPayload.requests.removeAll()
    }

    private func flushMain() {
        let done = expectation(description: "main publication queue drained")
        DispatchQueue.main.async { done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testLoadReturnsBeforeReplyAndPublishesOnMain() {
        let state = HTMLBubbleState()
        state.loadWidgetPayload(Data("first".utf8))
        XCTAssertTrue(state.loadingPayload)
        XCTAssertEqual(state.currentSource, "")
        XCTAssertEqual(state.notifications, 0)
        XCTAssertNotNil(HTMLWidgetPayload.requests["first"])
        flushMain()
        XCTAssertTrue(state.loadingPayload)
        HTMLWidgetPayload.finish("first", html: "<script></script><div data-pin='a'>Hello</div>")
        XCTAssertEqual(state.currentSource, "")
        flushMain()
        XCTAssertFalse(state.loadingPayload)
        XCTAssertEqual(state.currentSource, state.body)
        XCTAssertEqual(state.summary.plainText, state.currentSource)
        XCTAssertTrue(state.summary.isWidget)
        XCTAssertTrue(state.sourceMayHavePins)
        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(state.notifications, 1)
    }

    func testNewGenerationRejectsOutOfOrderReply() {
        let state = HTMLBubbleState()
        state.loadWidgetPayload(Data("first".utf8))
        state.loadWidgetPayload(Data("second".utf8))
        HTMLWidgetPayload.finish("second", html: "new")
        flushMain()
        HTMLWidgetPayload.finish("first", html: "old")
        flushMain()
        XCTAssertEqual(state.currentSource, "new")
        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(state.notifications, 1)
    }

    func testReplyQueuedBeforeReplacementIsRejected() {
        let state = HTMLBubbleState()
        state.loadWidgetPayload(Data("first".utf8))
        HTMLWidgetPayload.finish("first", html: "old")
        state.loadWidgetPayload(Data("second".utf8))
        flushMain()
        XCTAssertEqual(state.currentSource, "")
        XCTAssertTrue(state.loadingPayload)
        HTMLWidgetPayload.finish("second", html: "new")
        flushMain()
        XCTAssertEqual(state.currentSource, "new")
        XCTAssertEqual(state.notifications, 1)
    }

    func testPendingReplyDoesNotRetainReleasedStateOrAffectReplacement() {
        weak var released: HTMLBubbleState?
        autoreleasepool {
            let state = HTMLBubbleState()
            released = state
            state.loadWidgetPayload(Data("old-state".utf8))
        }
        XCTAssertNil(released)
        let replacement = HTMLBubbleState()
        replacement.loadWidgetPayload(Data("new-state".utf8))
        HTMLWidgetPayload.finish("old-state", html: "old")
        flushMain()
        XCTAssertEqual(replacement.currentSource, "")
        XCTAssertTrue(replacement.loadingPayload)
        XCTAssertEqual(replacement.notifications, 0)
        HTMLWidgetPayload.finish("new-state", html: "new")
        flushMain()
        XCTAssertEqual(replacement.currentSource, "new")
    }

    func testFailurePublishesPlaceholderAndCompletesLoading() {
        let state = HTMLBubbleState()
        state.loadWidgetPayload(Data("invalid".utf8))
        HTMLWidgetPayload.finish("invalid", html: nil)
        flushMain()
        XCTAssertEqual(state.currentSource, "<p>Widget unavailable</p>")
        XCTAssertEqual(state.body, state.currentSource)
        XCTAssertFalse(state.loadingPayload)
        XCTAssertEqual(state.version, 1)
        XCTAssertEqual(state.notifications, 1)
    }

    func testOldFailureCannotOverwriteNewSuccess() {
        let state = HTMLBubbleState()
        state.loadWidgetPayload(Data("first".utf8))
        state.loadWidgetPayload(Data("second".utf8))
        HTMLWidgetPayload.finish("second", html: "new")
        flushMain()
        HTMLWidgetPayload.finish("first", html: nil)
        flushMain()
        XCTAssertEqual(state.currentSource, "new")
        XCTAssertEqual(state.notifications, 1)
    }

    func testPublicationDiscardsPreparedHostsAndRebuildsExistingBubble() {
        let state = HTMLBubbleState()
        let prepared = PreparedValue()
        state.twidgetPrepared = prepared
        state.twidgetLayouts = ["320|light": 200]
        let bubble = WidgetBubble(state.events)
        state.twidgetBubble = bubble
        state.loadWidgetPayload(Data("first".utf8))
        HTMLWidgetPayload.finish("first", html: "new")
        flushMain()
        XCTAssertTrue(prepared.value.discarded)
        XCTAssertNil(state.twidgetPrepared)
        XCTAssertTrue(state.twidgetLayouts.isEmpty)
        XCTAssertEqual(state.remotePreparedDrops, 1)
        XCTAssertEqual(bubble.html, "new")
        XCTAssertEqual(state.events.values, ["dropRemotePrepared", "drop", "clearSnapshot", "morph", "live:false", "needsUpdate", "notify"])
    }
}
