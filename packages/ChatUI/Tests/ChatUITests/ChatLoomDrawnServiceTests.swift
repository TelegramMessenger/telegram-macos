import Colors
import Foundation
import HostedRows
import InlineStickerLayer
import InputView
import LoomCore; import LoomUI
import XCTest
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomDrawnServiceTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func text(_ string: String, decorate: (NSMutableAttributedString) -> Void = { _ in }) -> TelegramTextLayout {
        let text = NSMutableAttributedString(attributedString: .initialize(string: string, color: .white, font: .systemFont(ofSize: 13)))
        decorate(text)
        return TelegramTextLayout(text, width: 300, alignment: .center)
    }

    func testServiceLayersArtworkTopicLineAndClippedInteractiveTexts() throws {
        XCTAssertFalse(ChatLoomDrawnService.handles(HostedRowItem(NSMakeSize(400, 30))))
        let assets: [ChatLoomDrawnService.Asset] = [.topicAvatar, .topicIcon]
        let owner = ChatLoomDrawnRows(textOffset: 0)
        let token = NSObject()
        let body = text("Alice joined"), inner = text("Gift")
        var service = ChatLoomDrawnService(kind: .service)
        service.layers = assets.map { .asset($0, CGRect(x: 10, y: 20, width: 36, height: 36)) } + [
            .separatorLine(CGRect(x: 0, y: 16, width: 400, height: 2), .white),
            .text("s", body, NSMakePoint(100, 6)),
            .clip(NSMakeRect(90, 40, 220, 200), radius: 24, [
                .text("gt", inner, NSMakePoint(20, 130)),
                .clip(NSMakeRect(10, 150, 80, 30), radius: 0, [.text("ga", inner, NSMakePoint(2, 3))], press: 1.03, key: "author")
            ], press: 1.03, key: "gift")
        ]
        service.regions = [(.photo, CGRect(x: 90, y: 40, width: 220, height: 200))]
        owner.begin(token, key: 7, revision: 1, palette: LoomTheme.light.identity, candidate: .service(service))
        defer { owner.end(token) }
        let registration = try XCTUnwrap(owner.registration(for: 7))
        guard case let .record(row) = registration.value, let layers = row["layers"]?.asList else { return XCTFail("Missing layers") }
        XCTAssertEqual(owner.serviceRegions[7]?.map(\.region), [.photo])
        let source = ChatLoomDrawnServiceAssets(owner: owner, fallback: nil)
        for (asset, layer) in zip(assets, layers) {
            guard case let .record(fields) = layer, case let .string(name)? = fields["s"] else { return XCTFail("Missing artwork") }
            XCTAssertTrue(fields["t"] == .string("asset") && fields["k"] == .string("asset.\(asset.rawValue)") && source.handles(name))
        }
        guard case let .record(sep) = layers[assets.count] else { return XCTFail("Missing separator") }
        XCTAssertTrue(sep["t"] == .string("separatorLine") && sep["s"] == .null && sep["w"]?.asDouble == 400)
        XCTAssertEqual(registration.texts.map(\.frame.origin), [NSMakePoint(100, 6), NSMakePoint(110, 170), NSMakePoint(102, 193)])
        XCTAssertEqual(registration.texts.map(\.role), [.body, .other, .other])
        XCTAssertFalse(registration.texts.contains { $0.selectable })
    }

    func testSharedCardArtworkReleasesWithLastLease() throws {
        let owner = ChatLoomDrawnRows(textOffset: 0, options: .init(imageLimit: 0, families: .all))
        let image = try makeChatTestImage(CGSize(width: 12, height: 12), gray: 1)
        var card = ChatLoomDrawnCard(kind: .gift, families: .serviceCards)
        card.add(.picture(image, CGRect(x: 1, y: 1, width: 12, height: 12), flipped: false))
        let first = NSObject(), second = NSObject()
        owner.begin(first, key: 1, revision: 1, palette: 0, candidate: .card(card))
        owner.begin(second, key: 2, revision: 1, palette: 0, candidate: .card(card))
        guard case let .record(row) = owner.presentation(key: 1, revision: 1),
              case let .record(group)? = row["groups"]?.asList?.first,
              case let .record(layer)? = group["layers"]?.asList?.first,
              let name = layer["s"]?.asString else { return XCTFail("Missing card picture") }
        XCTAssertEqual(owner.presentation(key: 2, revision: 1), .record(row))
        owner.stage([(1, 2)], palette: 0) { _ in .hosted }
        owner.end(second)
        XCTAssertTrue(owner.images.image(name) === image && owner.images.isReferenced(name))
        owner.finishPublication(previousCount: 0, previousCost: 0)
        XCTAssertFalse(owner.images.isReferenced(name))
        owner.end(first)
    }

    func testServiceHostLayoutOffMainPrepLinksEmbeddedAndEntityFills() throws {
        let finished = expectation(description: "Prepare off main")
        DispatchQueue.global().async {
            defer { finished.fulfill() }
            for label in ["Unread Messages", "Nicht gelesene Nachrichten", "رسائل غير مقروءة"] {
                let string = NSAttributedString.initialize(string: label, color: .white, font: .systemFont(ofSize: 13))
                let expected = ChatLoomDrawnService.hostLayout(TelegramTextLayout(string, width: 400, lineLimit: 1, alignment: .center), paletteIdentity: 0, links: [])
                #if canImport(AppKit)
                let prepared = TextSystem.prepareSingleLine(string, maxWidth: 400)
                XCTAssertEqual(prepared?.size, expected?.size)
                XCTAssertEqual(prepared?.origins, expected?.origins)
                #else
                XCTAssertNotNil(expected)
                #endif
            }
        }
        wait(for: [finished], timeout: 5.0)

        let linked = text("Alice pinned a message") { $0.add(link: "tg://user?id=1", for: $0.range, color: .white) }
        XCTAssertEqual(try XCTUnwrap(ChatLoomDrawnService.hostLayout(linked, paletteIdentity: 7, links: ChatLoomTextBubble.links(linked, prefix: "s").ranges)).links.count, 1)
        let embedded = text("clown") { $0.addAttribute(TextInputAttributes.embedded, value: "e", range: $0.range) }
        XCTAssertNotNil(ChatLoomDrawnService.hostLayout(embedded, paletteIdentity: 7, links: []))

        var span = LoomCoreTextBackend.Label.Span("Struck and underlined", font: .systemFont(ofSize: 13), color: PlatformColor.white.cgColor, underline: true)
        span.strikethrough = true
        let styled = TelegramTextLayout(LoomCoreTextBackend.Label(spans: [span]).bridged, width: 300, alignment: .center)
        let service = try XCTUnwrap(ChatLoomDrawnService.hostLayout(styled, paletteIdentity: 7, links: []))
        let bubble = try XCTUnwrap(ChatLoomTextBubble.hostLayout(styled, drawingSize: styled.layoutSize, paletteIdentity: 7))
        XCTAssertEqual(service.fills.map(\.rect), bubble.fills.map(\.rect))
        XCTAssertEqual(service.fills.count, 2)
    }
}
