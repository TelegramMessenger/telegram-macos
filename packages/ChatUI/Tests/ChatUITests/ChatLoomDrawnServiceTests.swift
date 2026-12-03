import AppKit
import CoreText
import XCTest
import ChatHistoryModel
import LoomCore
import LoomUI
import TelegramTheme
import HostedRows
import TGUIKit
@testable import ChatUI

final class ChatLoomDrawnServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, width: CGFloat = 300, extra: [NSAttributedString.Key: Any] = [:]) -> TextViewLayout {
        var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white]
        attributes.merge(extra) { _, added in added }
        let layout = TextViewLayout(NSAttributedString(string: string, attributes: attributes), alignment: .center)
        layout.measure(width: width)
        return layout
    }

    func testServiceArtworkPublishesImageSourcesWithStableLayerKeys() throws {
        let assets: [ChatLoomDrawnService.Asset] = [.photo, .topicAvatar, .topicIcon, .logAvatar]
        let owner = ChatLoomDrawnRows(textOffset: 0)
        let token = NSObject()
        var service = ChatLoomDrawnService(kind: .service)
        service.layers = assets.map { .asset($0, CGRect(x: 10, y: 20, width: 36, height: 36)) }
        owner.begin(token, key: 7, revision: 1, palette: LoomTheme.light.identity, candidate: .service(service))
        defer { owner.end(token) }
        guard let registration = owner.registration(for: 7), case let .record(row) = registration.value,
              let layers = row["layers"]?.asList else { return XCTFail("Missing service layers") }
        let source = ChatLoomDrawnServiceAssets(owner: owner, fallback: nil)
        XCTAssertEqual(layers.count, assets.count)
        for (asset, layer) in zip(assets, layers) {
            guard case let .record(fields) = layer, case let .string(name)? = fields["s"] else { return XCTFail("Missing artwork") }
            XCTAssertEqual(fields["t"], .string("asset"))
            XCTAssertEqual(fields["k"], .string("asset.\(asset.rawValue)"))
            XCTAssertTrue(source.handles(name))
        }
    }

    func testFlatWarningSharesMeasurementsAndReleasesSupersededWidths() {
        let cache = ChatUnsupportedWarningLayouts()
        let presentation = theme
        weak var original: ChatUnsupportedPapercutLayout?
        autoreleasepool {
            let wide = cache.layout(width: 420, presentation: presentation)
            original = wide
            XCTAssertTrue(cache.layout(width: 420, presentation: presentation) === wide)
            let plain = ChatCompactUnsupportedItem.makeLayout(presentation: presentation, isBubbled: false)
            plain.measure(width: 420)
            XCTAssertEqual(wide.size, plain.size)
            XCTAssertEqual(wide.pillRect(in: wide.size.bounds), plain.pillRect(in: plain.size.bounds))

            let narrow = cache.layout(width: 120, presentation: presentation)
            XCTAssertLessThan(narrow.size.width, wide.size.width)
            XCTAssertTrue(cache.layout(width: 120, presentation: presentation) === narrow)
            XCTAssertTrue(cache.layout(width: 120, presentation: presentation.withUpdatedFontSize(18)) !== narrow)
            XCTAssertEqual(wide.size, plain.size)
        }
        XCTAssertNil(original)
    }

    func testDatePillUsesTheLegacyFloorCentringAndRefusesTruncatedMonoforumDates() {
        XCTAssertEqual(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(80, 18), width: 400, height: 30, vertical: false),
                       NSMakeRect(152, 3, 96, 24))
        XCTAssertEqual(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(81, 17), width: 400, height: 30, vertical: false),
                       NSMakeRect(151, 3, 97, 23))
        XCTAssertEqual(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(80, 18), width: 400, height: 30, vertical: true),
                       NSMakeRect(192, 3, 96, 24))
        XCTAssertNil(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(300, 18), width: 400, height: 30, vertical: true))
    }

    func testListDatePillCentersInTheCappedMessageColumn() {
        XCTAssertEqual(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(80, 18), width: 1600, height: 30, vertical: false, list: true),
                       NSMakeRect(352, 3, 96, 24))
        XCTAssertEqual(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(80, 18), width: 1600, height: 30, vertical: false),
                       NSMakeRect(752, 3, 96, 24))
        XCTAssertEqual(ChatLoomDrawnService.datePillFrame(textSize: NSMakeSize(80, 18), width: 400, height: 30, vertical: false, list: true),
                       NSMakeRect(152, 3, 96, 24))
    }

    func testUnreadAndCommentsFramesMatchTheLegacyRowViews() throws {
        let unread = try XCTUnwrap(ChatLoomDrawnService.unreadFrames(textSize: NSMakeSize(100, 16), width: 400, height: 32, offset: 0))
        XCTAssertEqual(unread.background, NSMakeRect(10, 6, 380, 20))
        XCTAssertEqual(unread.text, NSMakePoint(150, 8))
        let shifted = try XCTUnwrap(ChatLoomDrawnService.unreadFrames(textSize: NSMakeSize(100, 16), width: 400, height: 32, offset: 40))
        XCTAssertEqual(shifted.text, NSMakePoint(190, 8))
        let comments = try XCTUnwrap(ChatLoomDrawnService.commentsFrames(textSize: NSMakeSize(101, 17), width: 400, height: 30))
        XCTAssertEqual(comments.box, NSMakeRect(142, 4, 117, 23))
        XCTAssertEqual(comments.text, NSMakePoint(150, 7))
    }

    func testPreparedSeparatorTextMatchesLegacyLineGeometry() throws {
        let finished = expectation(description: "Prepare Loom text off main")
        DispatchQueue.global().async {
            defer { finished.fulfill() }
            for label in ["Unread Messages", "Nicht gelesene Nachrichten", "رسائل غير مقروءة"] {
                let string = NSAttributedString(string: label, attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
                let legacy = TextViewLayout(string, maximumNumberOfLines: 1, alignment: .center)
                legacy.measure(width: 400)
                guard let expected = ChatLoomDrawnService.hostLayout(legacy, paletteIdentity: 0, links: []),
                      let prepared = TextSystem.prepareSingleLine(string, maxWidth: 400) else {
                    XCTFail("Could not shape \(label)")
                    continue
                }
                XCTAssertEqual(prepared.size, expected.size)
                XCTAssertEqual(prepared.origins, expected.origins)
                XCTAssertEqual(prepared.lines.map(CTLineGetGlyphCount), expected.lines.map(CTLineGetGlyphCount))
            }
        }
        wait(for: [finished], timeout: 5.0)
    }

    func testTopicSeparatorFramesFollowTheLegacyContainerLayout() throws {
        let topic = try XCTUnwrap(ChatLoomDrawnService.topicFrames(textSize: NSMakeSize(100, 17), chevronSize: NSMakeSize(6, 10),
                                                                   width: 400, height: 34, isTopic: true, vertical: false))
        XCTAssertEqual(topic.background, NSMakeRect(131, 6, 135, 22))
        XCTAssertEqual(topic.animation, NSMakeRect(135, 8, 18, 18))
        XCTAssertEqual(topic.text, NSMakePoint(158, 9))
        XCTAssertEqual(topic.chevron, NSMakeRect(261, 11, 6, 10))
        let peer = try XCTUnwrap(ChatLoomDrawnService.topicFrames(textSize: NSMakeSize(100, 17), chevronSize: NSMakeSize(6, 10),
                                                                  width: 400, height: 28, isTopic: false, vertical: true))
        XCTAssertEqual(peer.background, NSMakeRect(171, 2, 135, 24))
        XCTAssertEqual(peer.animation, NSMakeRect(174, 5, 18, 18))
        XCTAssertEqual(ChatLoomDrawnService.topicMaterial(dark: true), "hudWindow")
        XCTAssertEqual(ChatLoomDrawnService.topicMaterial(dark: false), "titlebar")
    }

    func testServiceHostLayoutAcceptsAutoBlocksLinksAndEmbeddedRunsButNotSpoilers() throws {
        let block = text("Alice joined the group")
        block.generateAutoBlock(backgroundColor: .black)
        XCTAssertNotNil(block.autoBlockImage.image)
        let blocked = try XCTUnwrap(ChatLoomDrawnService.hostLayout(block, paletteIdentity: 7, links: []))
        XCTAssertEqual(blocked.origins.count, block.lines.count)
        XCTAssertEqual(blocked.origins.first?.y, block.lines.first?.frame.minY)
        XCTAssertNil(ChatLoomTextBubble.hostLayout(block, drawingSize: block.layoutSize, paletteIdentity: 7))

        let linked = text("Alice pinned a message", extra: [.link: "tg://user?id=1"])
        let table = ChatLoomTextBubble.links(linked, prefix: "s")
        let host = try XCTUnwrap(ChatLoomDrawnService.hostLayout(linked, paletteIdentity: 7, links: table.ranges))
        XCTAssertEqual(host.links.count, 1)

        XCTAssertNotNil(ChatLoomDrawnService.hostLayout(text("clown", extra: [TextInputAttributes.embedded: "e"]), paletteIdentity: 7, links: []))
        XCTAssertNil(ChatLoomDrawnService.hostLayout(text("hidden", extra: [TextInputAttributes.spoiler: 1]), paletteIdentity: 7, links: []))
        let selected = text("selected")
        selected.selectedRange.range = NSRange(location: 0, length: 1)
        XCTAssertNil(ChatLoomDrawnService.hostLayout(selected, paletteIdentity: 7, links: []))
    }

    func testImageStoreDeduplicatesAndSweepsOnlyDeadOwners() throws {
        let store = ChatLoomDrawnServiceImages()
        func image() -> CGImage {
            let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            return context.makeImage()!
        }
        let shared = image()
        let first = try XCTUnwrap(store.admit(shared, key: 1, revision: 1))
        XCTAssertEqual(store.admit(shared, key: 2, revision: 1), first)
        XCTAssertTrue(ChatLoomDrawnServiceImages.image(first) === shared)
        var keep: [CGImage] = []
        for index in 0 ..< 80 {
            let picture = image()
            keep.append(picture)
            _ = store.admit(picture, key: 100 + index, revision: 1)
        }
        XCTAssertEqual(store.count, 81)
        store.sweep { key, _ in key == 2 }
        XCTAssertEqual(store.count, 1)
        store.sweep { _, _ in false }
        XCTAssertEqual(store.count, 1)
        XCTAssertTrue(ChatLoomDrawnServiceImages.image(first) === shared)
        XCTAssertNil(ChatLoomDrawnServiceImages.image("chatservice.missing.1"))
    }

    func testFamiliesParseTheServiceSwitch() {
        XCTAssertTrue(ChatLoomBubbleFamilies.all.contains(.service))
        XCTAssertEqual(ChatLoomBubbleFamilies(list: "service"), .service)
        XCTAssertFalse(ChatLoomBubbleFamilies(list: "links,reactions").contains(.service))
        XCTAssertTrue(ChatLoomBubbleFamilies.all.list.contains("service"))
    }

    func testPlainRowsStayHosted() {
        XCTAssertFalse(ChatLoomDrawnService.handles(HostedRowItem(NSMakeSize(400, 30))))
    }

    func testInteractiveTextsResolveRowLocalFramesThroughClipsAndStayUnselectable() {
        let body = text("Alice joined")
        let inner = text("Gift")
        var service = ChatLoomDrawnService(kind: .service)
        service.layers = [
            .text("s", body, NSMakePoint(100, 6)),
            .clip(NSMakeRect(90, 40, 220, 200), radius: 24, [
                .text("gt", inner, NSMakePoint(20, 130)),
                .clip(NSMakeRect(10, 150, 80, 30), radius: 0, [.text("ga", inner, NSMakePoint(2, 3))], press: 1.03, key: "author")
            ], press: 1.03, key: "gift")
        ]
        let texts = service.interactiveTexts
        XCTAssertEqual(texts.map(\.frame.origin), [NSMakePoint(100, 6), NSMakePoint(110, 170), NSMakePoint(102, 193)])
        XCTAssertEqual(texts.map(\.role), [.body, .other, .other])
        XCTAssertFalse(texts.contains { $0.selectable })
        XCTAssertTrue(texts[0].layout === body)
    }
}
