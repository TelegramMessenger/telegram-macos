import AppKit
import XCTest
import LoomUI
import SwiftSignalKit
import LoomAppKit; import Colors
@testable import ChatDrawnRows
@testable import ChatUI

final class ChatLoomBubbleImagesTests: XCTestCase {
    private final class Counter {
        var started = 0
        var stopped = 0
    }

    private let arguments = TransformImageArguments(corners: LoomImageOptions(), imageSize: NSSize(width: 16, height: 16), boundingSize: NSSize(width: 16, height: 16))

    private func image(_ gray: CGFloat = 1, size: CGSize = CGSize(width: 16, height: 16)) throws -> CGImage {
        try makeChatTestImage(size, gray: gray)
    }

    private func resource(cached: CGImage? = nil, full: Bool = true, fetches: Counter? = nil) -> ChatLoomImageResource {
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

    func testImageMapUniquePrefixesLookupAndKeep() throws {
        let first = ChatLoomImageMap(prefix: "slotTest", unique: true)
        let second = ChatLoomImageMap(prefix: "slotTest", unique: true)
        let iconA = try image(size: CGSize(width: 4, height: 4))
        let iconB = try image(size: CGSize(width: 6, height: 6))

        XCTAssertEqual(first.name("icon", nil), "")
        let keyA = first.name("icon", iconA)
        let keyB = first.name("badge", iconB)
        let keyOther = second.name("icon", iconA)
        XCTAssertTrue(first.handles(keyA) && first.handles(keyB) && !first.handles(keyOther) && second.handles(keyOther))
        XCTAssertNotEqual(keyA, keyOther)

        var loaded: CGImage?
        var animated = true
        XCTAssertNil(first.loadImage(keyA, size: CGSize(width: 4, height: 4), scale: 1) { loaded = $0; animated = $1 })
        XCTAssertTrue(loaded === iconA && !animated)

        first.keep([keyB])
        var pruned: CGImage? = iconA
        _ = first.loadImage(keyA, size: .zero, scale: 1) { image, _ in pruned = image }
        XCTAssertNil(pruned)
        var retained: CGImage?
        _ = first.loadImage(keyB, size: .zero, scale: 1) { image, _ in retained = image }
        XCTAssertTrue(retained === iconB)
    }
}
