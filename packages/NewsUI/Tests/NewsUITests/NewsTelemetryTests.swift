import Foundation
import InputDataUI
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import TelegramCore
import XCTest
@testable import NewsUI

final class NewsTelemetryTests: XCTestCase {
    private func message(_ id: Int32, channel: Int64 = 77) -> MessageId { MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(channel)), namespace: Namespaces.Message.Cloud, id: id) }

    func testTheFeedIsCutAtItsTopCornersOnlyWhereThePageDoesNotFillTheScreen() throws {
        for fillsScreen in [true, false] {
            let runtime = LoomRuntime(document: try LoomScreenSource.bundled(id: "news.home", bundle: .module).bundledDocument(), initialState: ["width": 330, "height": 700, "modernChrome": true, "fillsScreen": .bool(fillsScreen)], libraries: LoomTelegramLibraries.registry(), trust: .app)
            _ = runtime.flush()
            var corner: CGFloat?
            runtime.root.forEachDescendant { if $0.style.id == "feedPages" { corner = LoomCornerGeometry($0.style.corners, fallback: $0.style.cornerRadius)?.topLeading } }
            XCTAssertEqual(corner, fillsScreen ? 0 : 20)
        }
    }

    func testEmbeddedChannelOpenKeepsRecommendationAndReportsChannelOpen() {
        let origin = self.message(12)
        let recommendation = EngineFeedRecommendation(messageId: origin, id: 551, rank: 3)
        XCTAssertEqual(NewsEmbeddedPostDestination(peerId: origin.peerId, messageId: nil, origin: origin, recommendation: recommendation), .channel(origin.peerId, recommendation, reportOpen: true))
        let neighbour = self.message(13)
        XCTAssertEqual(NewsEmbeddedPostDestination(peerId: neighbour.peerId, messageId: neighbour, origin: origin, recommendation: recommendation), .post(neighbour, recommendation))
        let unrelated = self.message(14, channel: 78)
        XCTAssertEqual(NewsEmbeddedPostDestination(peerId: unrelated.peerId, messageId: nil, origin: origin, recommendation: recommendation), .channel(unrelated.peerId, nil, reportOpen: false))
    }

    func testMountedNativePostRebuildsActionHandlerWhenRecommendationChanges() throws {
        let id = self.message(12)
        let component = try String(contentsOf: URL(fileURLWithPath: #filePath).appendingPathComponent("../../../Sources/NewsUI/Loom/news.post.slot.loom").standardized, encoding: .utf8)
        let document = try LoomCompiler.compile(component + """

        state item = nil
        if item != nil { NewsPostSlot(body: item, key: 5) }
        """, trust: .app)
        var reports: [Int64] = []
        var click: (() -> Void)?
        var content: NewsNativePostContent?
        let crop = CGRect(x: -12, y: -4, width: 300, height: 220)
        let slot = LoomView(document: document, frame: CGRect(x: 0, y: 0, width: 245, height: 60), media: { _, _ in content.flatMap { post in post.makeView.map { NewsPostSlotControl(post, makeView: $0) } } }, trust: .app)
        func update(response: Int64, recommendation: Int64, surface: EngineFeedSurface = .feed) {
            let post = NewsNativePostContent(key: "same rendered post", size: crop.size, textOrigin: .zero, collapsedHeight: nil, makeView: {
                click = { reports.append(response) }
                return LoomHostView(frame: crop)
            })
            content = post
            let mount = post.mountKey(recommendation: .init(messageId: id, id: recommendation, rank: 3), surface: surface)
            slot.runtime.set("item", .record(["source": .string("news-body:5"), "mount": .string(mount), "w": .int(245), "h": .int(60)]))
            slot.updateNow()
        }
        update(response: 551, recommendation: 551)
        let first = try XCTUnwrap(slot.element(id: "news_post_native_5").flatMap { slot.nativeView(for: $0) })
        XCTAssertEqual(first.frame, crop)
        #if os(macOS)
        XCTAssertNotNil(first.layer?.mask)
        #endif
        update(response: 999, recommendation: 551)
        XCTAssertTrue(first.superview === slot)
        click?()
        update(response: 552, recommendation: 552)
        click?()
        XCTAssertNil(first.superview)
        update(response: 553, recommendation: 552, surface: .added)
        click?()
        XCTAssertEqual(reports, [551, 552, 553])
        slot.runtime.set("item", .null)
        slot.updateNow()
        XCTAssertNil(slot.element(id: "news_post_native_5"))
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
