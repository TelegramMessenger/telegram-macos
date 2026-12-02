import AppKit
import XCTest
import LoomUI
import SwiftSignalKit
import TGUIKit
@testable import ChatUI

final class ChatLoomBubbleImagesTests: XCTestCase {
    private func image(_ gray: CGFloat = 1) throws -> CGImage {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        bitmap.setFillColor(CGColor(gray: gray, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        return try XCTUnwrap(bitmap.makeImage())
    }

    private let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16), intrinsicInsets: NSEdgeInsets())

    private func resource(cached: CGImage? = nil, full: Bool = true, fetches: Counter? = nil) -> ChatLoomImageResource {
        var fetch: (() -> Disposable)?
        if let counter = fetches {
            fetch = { () -> Disposable in
                counter.started += 1
                return ActionDisposable { counter.stopped += 1 }
            }
        }
        return ChatLoomImageResource(signal: .never(), arguments: arguments,
                                     cached: .single(cached.map { TransformImageResult($0, full) }),
                                     cache: { _ in }, fetch: fetch)
    }

    final class Counter {
        var started = 0
        var stopped = 0
    }

    func testFlatWarningArtworkSharesOneLeaseAndRetiresEachRow() throws {
        let owner = ChatLoomDrawnRows(textOffset: 0)
        let warning = ChatUnsupportedWarningLoomLibrary.Artwork(image: try image(), frame: CGRect(x: 58, y: 4, width: 348, height: 48))
        let first = NSObject()
        let second = NSObject()
        owner.begin(first, key: 3, revision: 0, palette: 0, candidate: .unsupportedWarning(warning))
        owner.begin(second, key: 4, revision: 0, palette: 0, candidate: .unsupportedWarning(warning))
        XCTAssertEqual(owner.images.count, 1)
        XCTAssertEqual(owner.images.referenced, 1)
        XCTAssertEqual(owner.presentation(key: 3, revision: 0), owner.presentation(key: 4, revision: 0))

        owner.end(first)
        XCTAssertEqual(owner.presentation(key: 3, revision: 0), .null)
        XCTAssertEqual(owner.images.referenced, 1)
        owner.end(second)
        XCTAssertEqual(owner.presentation(key: 4, revision: 0), .null)
        XCTAssertEqual(owner.images.referenced, 0)
    }

    func testReleasedNamesStayCachedUntilTheLimitNeedsTheirSlot() throws {
        let map = ChatLoomBubbleImages(limit: 2, idleLimit: 2)
        let first = try image(0.1), second = try image(0.2), third = try image(0.3)
        let a = try XCTUnwrap(map.admit([first])?.first)
        let b = try XCTUnwrap(map.admit([second])?.first)
        XCTAssertNil(map.admit([third]), "every slot is referenced")
        map.release(a)
        XCTAssertTrue(map.image(a) === first, "an unreferenced name is kept for a row that comes back")
        let c = try XCTUnwrap(map.admit([third])?.first)
        XCTAssertNil(map.image(a), "the least recently released name makes room")
        XCTAssertTrue(map.image(b) === second)
        XCTAssertTrue(map.image(c) === third)
        XCTAssertNotEqual(c, a, "names are never reused")
        let again = try XCTUnwrap(map.admit([second])?.first)
        XCTAssertEqual(again, b)
        XCTAssertEqual(map.evictions, 1)
    }

    func testReAdmittingAnEvictedImageGetsAFreshName() throws {
        let map = ChatLoomBubbleImages(limit: 1, idleLimit: 0)
        let first = try image(0.1)
        let a = try XCTUnwrap(map.admit([first])?.first)
        map.release(a)
        XCTAssertNil(map.image(a))
        let b = try XCTUnwrap(map.admit([first])?.first)
        XCTAssertNotEqual(a, b)
        XCTAssertTrue(map.image(b) === first)
    }

    func testScopesCollectEveryNameTheirAdmissionTook() throws {
        let map = ChatLoomBubbleImages()
        let first = try image(0.1)
        map.beginScope()
        let a = try XCTUnwrap(map.admit([first, first]))
        XCTAssertTrue(map.request(name: "chatreplythumb:1", resource: resource(cached: try image(0.5))))
        let names = map.endScope()
        XCTAssertEqual(names, a + ["chatreplythumb:1"])
        map.release(names)
        XCTAssertFalse(map.isReferenced(a[0]))
        XCTAssertFalse(map.isReferenced("chatreplythumb:1"))
        XCTAssertEqual(map.referenced, 0)
    }

    func testRequestResolvesTheCachedImageAtOnceAndWatchesTheName() throws {
        let map = ChatLoomBubbleImages()
        let cached = try image(0.4)
        XCTAssertTrue(map.request(name: "chatreplythumb:2", resource: resource(cached: cached)))
        XCTAssertTrue(map.image("chatreplythumb:2") === cached)
        XCTAssertTrue(LoomImageNames.isWatched("chatreplythumb:2"))
        map.release("chatreplythumb:2")
        XCTAssertTrue(map.image("chatreplythumb:2") === cached)
    }

    func testFetchRunsOnceWhileReferenced() throws {
        let map = ChatLoomBubbleImages()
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
    }

    func testEvictionUnwatchesRequestedNames() throws {
        let map = ChatLoomBubbleImages(limit: 1, idleLimit: 0)
        XCTAssertTrue(map.request(name: "chatreplythumb:4", resource: resource(cached: try image())))
        XCTAssertFalse(map.request(name: "chatreplythumb:5", resource: resource(cached: try image())))
        map.release("chatreplythumb:4")
        XCTAssertNil(map.image("chatreplythumb:4"))
        XCTAssertFalse(LoomImageNames.isWatched("chatreplythumb:4"))
        XCTAssertTrue(map.request(name: "chatreplythumb:5", resource: resource(cached: try image())))
        map.release("chatreplythumb:5")
    }

    func testExtraReleasesAreIgnored() throws {
        let map = ChatLoomBubbleImages()
        let a = try XCTUnwrap(map.admit([try image()])?.first)
        map.release(a)
        map.release(a)
        XCTAssertEqual(map.referenced, 0)
    }
}
