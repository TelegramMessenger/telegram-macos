import AppKit
import Postbox
import TelegramCore
import XCTest
@testable import NewsUI

final class NewsTelemetryTests: XCTestCase {
    private func message(_ id: Int32, channel: Int64 = 77) -> MessageId {
        return MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(channel)), namespace: Namespaces.Message.Cloud, id: id)
    }

    func testEmbeddedChannelOpenKeepsRecommendationAndReportsChannelOpen() {
        let origin = self.message(12)
        let recommendation = EngineFeedRecommendation(messageId: origin, id: 551, rank: 3)
        XCTAssertEqual(
            NewsEmbeddedPostDestination(peerId: origin.peerId, messageId: nil, origin: origin, recommendation: recommendation),
            .channel(origin.peerId, recommendation, reportOpen: true)
        )
        let neighbour = self.message(13)
        XCTAssertEqual(
            NewsEmbeddedPostDestination(peerId: neighbour.peerId, messageId: neighbour, origin: origin, recommendation: recommendation),
            .post(neighbour, recommendation)
        )
        let unrelated = self.message(14, channel: 78)
        XCTAssertEqual(
            NewsEmbeddedPostDestination(peerId: unrelated.peerId, messageId: nil, origin: origin, recommendation: recommendation),
            .channel(unrelated.peerId, nil, reportOpen: false)
        )
    }

    func testMountedNativePostRebuildsActionHandlerWhenRecommendationChanges() {
        let id = self.message(12)
        let slot = NewsNativePostSlot(frame: .zero)
        var reports: [Int64] = []
        var click: (() -> Void)?
        func content(response: Int64) -> NewsNativePostContent {
            return NewsNativePostContent(key: "same rendered post", size: .zero, textOrigin: .zero, fontSize: 12, collapsedHeight: nil, canRevealText: false, makeView: {
                click = { reports.append(response) }
                return NSView()
            })
        }
        slot.update(content(response: 551), recommendation: .init(messageId: id, id: 551, rank: 3), surface: .feed)
        click?()
        slot.update(content(response: 552), recommendation: .init(messageId: id, id: 552, rank: 1), surface: .feed)
        click?()
        XCTAssertEqual(reports, [551, 552])
    }

    func testAlbumMemberRangesUseOnlyVisibleParts() {
        let viewport = CGRect(x: 0, y: 75, width: 200, height: 100)
        var first = NewsAlbumReadGeometry()
        first.add(fullHeight: 120, frame: CGRect(x: 0, y: 40, width: 100, height: 50), viewport: viewport)
        first.add(fullHeight: 250, frame: CGRect(x: 0, y: 100, width: 100, height: 250), viewport: viewport)
        XCTAssertEqual(first.fullHeight, 370)
        XCTAssertEqual(first.visibleRanges, [35..<50, 120..<195])

        var second = NewsAlbumReadGeometry()
        second.add(fullHeight: 250, frame: CGRect(x: 220, y: 100, width: 100, height: 250), viewport: viewport)
        XCTAssertEqual(second.fullHeight, 250)
        XCTAssertFalse(second.isVisible)
    }
}
