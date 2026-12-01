import AppKit
import Postbox
import TelegramCore
import XCTest
#if canImport(ChatUI)
@testable import ChatUI
#endif

final class NewsRecommendationVisitTests: XCTestCase {
    private func message(_ id: Int32, peer: Int64 = 77) -> MessageId {
        return MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(peer)), namespace: Namespaces.Message.Cloud, id: id)
    }

    func testOpenedAndNeighbourInheritTheSameResponseAndRank() {
        let post = self.message(10)
        let recommendation = EngineFeedRecommendation(messageId: post, id: 551, rank: 3)
        let visit = NewsRecommendationVisit(recommendation: recommendation)
        XCTAssertEqual(visit.attribution(for: post), .init(recommendation: recommendation, role: .opened))
        XCTAssertEqual(visit.attribution(for: self.message(11)), .init(recommendation: recommendation, role: .neighbour))
        XCTAssertNil(visit.attribution(for: self.message(11, peer: 78)))
        if ProcessInfo.processInfo.environment["NEWS_TELEMETRY_PROOF"] == "1" {
            print("NEWS_PROOF|Channel visit|post 10 opened, post 11 neighbour; both retain response 551 / rank 3")
        }
    }

    func testExpiresOnlyAfterMoreThanFiveMinutesInBackground() {
        let post = self.message(10)
        var uptime: TimeInterval = 100
        let visit = NewsRecommendationVisit(recommendation: .init(messageId: post, id: 551, rank: 3), uptime: { uptime })
        visit.didResignActive()
        uptime += 300
        visit.didBecomeActive()
        XCTAssertNotNil(visit.attribution(for: post))
        visit.didResignActive()
        uptime += 301
        visit.didBecomeActive()
        XCTAssertNil(visit.attribution(for: post))
    }

    func testIndependentNavigationAndNewRecommendationEndPreviousVisit() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        let post = self.message(10)
        let first = NewsRecommendationVisit(recommendation: .init(messageId: post, id: 551, rank: 3))
        let next = NewsRecommendationVisit(recommendation: .init(messageId: post, id: 552, rank: 1))
        NewsRecommendationVisit.enterChannel(in: window, visit: first)
        NewsRecommendationVisit.enterChannel(in: window, visit: first)
        XCTAssertNotNil(first.attribution(for: post))
        NewsRecommendationVisit.enterChannel(in: window, visit: next)
        XCTAssertNil(first.attribution(for: post))
        XCTAssertNotNil(next.attribution(for: post))
        NewsRecommendationVisit.enterChannel(in: window, visit: nil)
        XCTAssertNil(next.attribution(for: post))
    }
}
