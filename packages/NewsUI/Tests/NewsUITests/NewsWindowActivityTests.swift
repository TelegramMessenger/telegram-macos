import CoreGraphics
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import NewsUI

final class NewsWindowActivityTests: XCTestCase {
    private final class FakeWindow {}

    private var previous: PlatformServicing!
    private var windows: HeadlessWindows!
    private let first = FakeWindow()
    private let second = FakeWindow()

    override func setUp() {
        super.setUp()
        previous = Platform.current
        windows = HeadlessWindows()
        windows.applicationIsActive = true
        Platform.install(Platform.headless(windows: windows))
        for window in [first, second] {
            windows.update(window) { $0 = PlatformWindowState(isKey: true, isVisible: true, isOrderedIn: true) }
        }
    }

    override func tearDown() {
        Platform.install(previous)
        super.tearDown()
    }

    private final class Feed {
        let activity: NewsWindowActivity
        let tracking: NewsReadTracking
        var trace: [String] = []

        init(_ window: AnyObject) {
            activity = NewsWindowActivity(window)
            tracking = NewsReadTracking(window: activity, service: SilentNewsFeedService(), surface: .feed)
            activity.observe(focus: { [weak self] in self?.track("focus") }, occlusion: { [weak self] in self?.track("occlusion") })
        }

        func track(_ event: String) {
            var reads = false
            tracking.update(visible: { reads = true; return nil })
            trace.append("\(event) \(reads ? "reads" : "stops")\(activity.isVisible ? "" : " covered")")
        }

        func transitions(_ change: () -> Void) -> [String] {
            trace = []
            change()
            return trace
        }
    }

    func testReadingFollowsFocusAndOcclusionOnce() {
        let feed = Feed(first)
        XCTAssertEqual(windows.observationCount(of: first), 1)
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isKey = false } }, ["focus stops"])
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isMinimized = true; $0.isVisible = false } }, ["occlusion stops covered"])
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isMinimized = false } }, [])
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isKey = true } }, ["focus stops covered"])
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isVisible = true } }, ["occlusion reads"])
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isVisible = false } }, ["occlusion stops covered"])
        XCTAssertEqual(feed.transitions { windows.update(first) { $0.isVisible = true } }, ["occlusion reads"])
    }

    func testApplicationActivityStaysSeparateFromTheWindow() {
        let feed = Feed(first)
        XCTAssertTrue(feed.activity.isReading)
        XCTAssertEqual(feed.transitions { windows.applicationIsActive = false }, [])
        XCTAssertFalse(feed.activity.isReading)
        XCTAssertTrue(feed.activity.isVisible)
        windows.applicationIsActive = true
        XCTAssertTrue(feed.activity.isReading)
    }

    func testAFeedThatIsNotShownNeverReads() {
        let feed = Feed(first)
        feed.tracking.update(visible: nil)
        XCTAssertTrue(feed.activity.isReading)
        XCTAssertEqual(feed.trace, [])
    }

    func testFeedsFollowTheirOwnWindowAndReleaseIt() {
        var feed: Feed? = Feed(first)
        let other = Feed(second)
        XCTAssertEqual(feed?.transitions { windows.update(second) { $0.isKey = false } }, [])
        XCTAssertEqual(other.trace, ["focus stops"])
        feed?.activity.observe(focus: {}, occlusion: {})
        XCTAssertEqual(windows.observationCount(of: first), 1)
        feed = nil
        XCTAssertEqual(windows.observationCount(of: first), 0)
        XCTAssertEqual(windows.observationCount, 1)
    }
}

private final class SilentNewsFeedService: NewsFeedService {
    func makeForYouFeed() -> ForYouFeedContext { fatalError() }
    func makeAddedFeed() -> AddedFeedContext { fatalError() }
    func hidingHiddenChats(_ state: Signal<AddedFeedContext.State, NoError>) -> Signal<AddedFeedContext.State, NoError> { state }
    func resolveMessages(ids: [MessageId]) -> Signal<NewsResolvedMessages, NoError> { .never() }
    func search(query: String, limit: Int32) -> Signal<[EngineFeedEntry]?, NoError> { .never() }
    func interestCategories() -> Signal<EngineInterestCategories?, NoError> { .never() }
    func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> { .never() }
    func vote(_ vote: NewsPostVote, messageId: MessageId) -> Signal<Bool, NoError> { .never() }
    func reportEvent(_ action: EngineFeedAction, messageId: MessageId, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32) {}
    func reportReadMetrics(peerId: PeerId, metrics: [TelegramMessageReadMetric]) -> Signal<Never, NoError> { .never() }
    func feedSettings() -> Signal<EngineFeedSettings?, NoError> { .never() }
    func refreshFeedSettings() {}
    func setSelectedTab(openAdded: Bool) {}
    func translatePosts(ids: [MessageId], toLanguage: String) -> Signal<Never, NoError> { .never() }
    func setChannelHidden(peerId: PeerId, hidden: Bool) -> Signal<Never, EngineFeedSettingsError> { .never() }
}
