import AccountTestSupport
import Foundation
import XCTest
import LoomCore
import LoomUI
import SwiftSignalKit
import LoomSignalBridge; import PlatformServices; import Colors
@testable import ChatCompactRows
@testable import ChatUI

final class ChatLoomBubbleImagesTests: XCTestCase {
    private final class Counter {
        var started = 0
        var stopped = 0
    }

    private let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16))

    private func image(_ gray: CGFloat = 1, size: CGSize = CGSize(width: 16, height: 16)) throws -> LoomPixelImage {
        try makeChatTestImage(size, gray: gray)
    }

    private func resource(cached: LoomPixelImage? = nil, full: Bool = true, fetches: Counter? = nil) -> ChatLoomImageResource {
        let fetch: (() -> Disposable)? = fetches.map { counter in
            {
                counter.started += 1
                return ActionDisposable { counter.stopped += 1 }
            }
        }
        return ChatLoomImageResource(signal: .never(), arguments: arguments,
                                     cached: .single(cached.map { TransformImageResult($0, full) }),
                                     cache: { _ in }, fetch: fetch)
    }

    #if !canImport(AppKit)
    func testAReactionShowsItsEmojiUntilThePictureArrives() throws {
        final class TextPictures: LoomTextPictureBackend {
            var drawn: [(text: LoomPlacedText, image: LoomPixelImage)] = []
            func image(of picture: LoomVectorPicture) -> LoomPixelImage? { nil }
            func image(of texts: [LoomPlacedText], width: Int, height: Int, scale: CGFloat) -> LoomPixelImage? {
                let image = LoomPixelImage(width: width, height: height, bytesPerRow: width * 4, pixels: [UInt8](repeating: 0, count: width * height * 4))
                drawn += texts.compactMap { text in image.map { (text, $0) } }
                return image
            }
        }
        let usual = LoomPictureBackends.current, pictures = TextPictures()
        defer { LoomPictureBackends.current = usual }
        LoomPictureBackends.current = pictures
        let account = try OfflineAccount.open(at: NSTemporaryDirectory() + "/" + UUID().uuidString).account
        let rows = ChatLoomDrawnRows(textOffset: 0), size = CGSize(width: 16, height: 16)
        let name = try XCTUnwrap(rows.images.sticker(localTestFile(1, mime: "image/webp", attributes: []), account: account, size: size, fallback: "👍"))
        let sticker = try XCTUnwrap(rows.hostedLayer(source: ChatLoomDrawnInlineEmoji.reactionPrefix + name, size: size))
        let (emoji, image) = try XCTUnwrap(pictures.drawn.first, "The place of the reaction is empty")
        XCTAssertEqual(emoji.layout.string, "👍")
        XCTAssertGreaterThan(min(emoji.layout.size.width, emoji.layout.size.height), 0)
        XCTAssertEqual(emoji.origin.x + emoji.layout.size.width / 2, 8, accuracy: 0.5)
        XCTAssertTrue(sticker.layer.contents as? LoomPixelImage === image)
    }
    #endif

    func testAdmissionEvictionReAdmissionAndExtraRelease() throws {
        let map = ChatLoomBubbleImages(limit: 2, idleLimit: 2)
        let first = try image(0.1), second = try image(0.2), third = try image(0.3)
        let a = try XCTUnwrap(map.admit([first])?.first)
        let b = try XCTUnwrap(map.admit([second])?.first)
        XCTAssertNil(map.admit([third]))
        map.release(a)
        XCTAssertTrue(map.image(a) === first)
        let c = try XCTUnwrap(map.admit([third])?.first)
        XCTAssertNil(map.image(a))
        XCTAssertTrue(map.image(b) === second && map.image(c) === third)
        XCTAssertNotEqual(c, a)
        XCTAssertEqual(map.admit([second])?.first, b)
        XCTAssertEqual(map.evictions, 1)

        let immediate = ChatLoomBubbleImages(limit: 1, idleLimit: 0)
        let x = try XCTUnwrap(immediate.admit([first])?.first)
        immediate.release(x)
        immediate.release(x)
        XCTAssertEqual(immediate.referenced, 0)
        XCTAssertNil(immediate.image(x))
        let y = try XCTUnwrap(immediate.admit([first])?.first)
        XCTAssertNotEqual(x, y)
        XCTAssertTrue(immediate.image(y) === first)
    }

    func testScopesResourceRequestsFetchLifecycleAndEviction() throws {
        let map = ChatLoomBubbleImages()
        let first = try image(0.1), cached = try image(0.4)
        map.beginScope()
        let a = try XCTUnwrap(map.admit([first, first]))
        XCTAssertTrue(map.request(name: "chatreplythumb:1", resource: resource(cached: cached)))
        let names = map.endScope()
        XCTAssertEqual(names, a + ["chatreplythumb:1"])
        XCTAssertTrue(map.image("chatreplythumb:1") === cached)
        XCTAssertTrue(LoomImageNames.isWatched("chatreplythumb:1"))
        map.release(names)
        XCTAssertEqual(map.referenced, 0)
        XCTAssertTrue(map.image("chatreplythumb:1") === cached)

        let counter = Counter()
        XCTAssertTrue(map.request(name: "chatreplythumb:3", resource: resource(full: false, fetches: counter)))
        XCTAssertTrue(map.request(name: "chatreplythumb:3", resource: resource(full: false, fetches: counter)))
        XCTAssertEqual(counter.started, 1)
        map.release("chatreplythumb:3")
        XCTAssertEqual(counter.stopped, 0)
        map.release("chatreplythumb:3")
        XCTAssertEqual(counter.stopped, 1)
        XCTAssertTrue(map.request(name: "chatreplythumb:3", resource: resource(full: false, fetches: counter)))
        XCTAssertEqual(counter.started, 2)
        map.release("chatreplythumb:3")

        let tight = ChatLoomBubbleImages(limit: 1, idleLimit: 0)
        XCTAssertTrue(tight.request(name: "chatreplythumb:4", resource: resource(cached: cached)))
        XCTAssertFalse(tight.request(name: "chatreplythumb:5", resource: resource(cached: cached)))
        tight.release("chatreplythumb:4")
        XCTAssertNil(tight.image("chatreplythumb:4"))
        XCTAssertFalse(LoomImageNames.isWatched("chatreplythumb:4"))
        XCTAssertTrue(tight.request(name: "chatreplythumb:5", resource: resource(cached: cached)))
        tight.release("chatreplythumb:5")
    }
}
