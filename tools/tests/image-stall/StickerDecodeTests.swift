import XCTest
import CoreGraphics
import IOSurface
@testable import ImageDecodeXPC
import SwiftSignalKit

__MODEL__

__HELPER__

private final class StickerService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    let queue = DispatchQueue(label: "StickerDecodeTests.service")
    var connections: [NSXPCConnection] = []
    var holding = true
    var pending: [() -> Void] = []
    private var decoded: [Data] = []

    var decodedInputs: [Data] { queue.sync { decoded } }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func attachBoard(_ board: IOSurface) {}
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        queue.async {
            self.decoded.append(data)
            let send = {
                if data == Data([255]) { reply(nil, nil, nil); return }
                reply(nil, Data([0, 0, 0, 255]), ["width": 1, "height": 1, "count": 1, "orientation": 1, "pixelWidth": 1, "pixelHeight": 1, "rowBytes": 4, "properties": [:]])
            }
            if self.holding { self.pending.append(send) } else { send() }
        }
    }

    func releaseReplies() {
        queue.sync {
            holding = false
            let replies = pending
            pending.removeAll()
            replies.forEach { $0() }
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        queue.sync { connections.append(connection) }
        connection.resume()
        return true
    }

    func close() {
        queue.sync {
            connections.forEach { $0.invalidate() }
            connections.removeAll()
            pending.removeAll()
        }
    }
}

final class StickerDecodeTests: XCTestCase {
    func testQrWallpaperDecodeUsesBoundedSynchronousQueue() {
        let routed: Queue = __QR_QUEUE__
        XCTAssertTrue(routed.queue === ImageDecodeClient.synchronousQueue)
    }

    func testDeferredThemeWallpaperDecodeUsesBoundedSynchronousQueue() {
        let routed = __THEME_QUEUE__
        XCTAssertTrue(routed === ImageDecodeClient.synchronousQueue)
    }

    func testStickerFirstFrameDoesNotWaitForWallpaperMigrationOrImports() {
        let blocked = DispatchSemaphore(value: 0)
        let started = expectation(description: "migration holds the import queue")
        ImageDecodeClient.synchronousQueue.async {
            started.fulfill()
            blocked.wait()
        }
        wait(for: [started], timeout: 1)
        defer { blocked.signal() }
        let ready = expectation(description: "sticker frame starts independently")
        let routed: Queue = __STICKER_QUEUE__
        routed.async { ready.fulfill() }
        wait(for: [ready], timeout: 0.5)
    }

    func testStickerRetriesUnavailableAfterWatchdogWithoutPublishingNil() {
        fixture { client, service in
            client.progressTimeout = 0.15
            let done = expectation(description: "sticker recovers without a new resource emission")
            let subscription = decodedStickerImages(.single(ImageRenderData(nil, Data([2]), true)), client: client).start(next: { value in
                XCTAssertNotNil(value.1)
                done.fulfill()
            })
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { service.releaseReplies() }
            wait(for: [done], timeout: 4)
            subscription.dispose()
        }
    }

    func testDisposedStickerCancelsBackoffAndReleasesAdmission() {
        fixture { client, service in
            client.progressTimeout = 0.1
            let reset = expectation(description: "watchdog enters backoff")
            client.log = { if $0.contains("progress watchdog") { reset.fulfill() } }
            let subscription = decodedStickerImages(.single(ImageRenderData(nil, Data([2]), true)), client: client).start(next: { _ in
                XCTFail("Disposed sticker published during recovery")
            })
            wait(for: [reset], timeout: 2)
            subscription.dispose()
            let drained = expectation(description: "cancellation releases the reservation")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                XCTAssertEqual(client.admittedRequestCount, 0)
                drained.fulfill()
            }
            wait(for: [drained], timeout: 1)
        }
    }

    func testStickerRepresentationQueueHasBoundedWidth() {
        let routed: Queue = __STICKER_QUEUE__
        let done = expectation(description: "representation work stays serial")
        done.expectedFulfillmentCount = 24
        let lock = NSLock()
        var active = 0
        var maximum = 0
        for _ in 0 ..< 24 {
            routed.async {
                lock.lock()
                active += 1
                maximum = max(maximum, active)
                lock.unlock()
                Thread.sleep(forTimeInterval: 0.002)
                lock.lock()
                active -= 1
                lock.unlock()
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(maximum, 1)
    }

    private func fixture(_ body: (ImageDecodeClient, StickerService) -> Void) {
        let service = StickerService()
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
        defer { service.close(); listener.invalidate() }
        body(client, service)
    }

    func testTwoHundredEmojiSubscriptionsReleaseWorkersBeforeRepliesArrive() {
        fixture { client, service in
            let started = expectation(description: "200 global workers return without a reply")
            started.expectedFulfillmentCount = 200
            let decoded = expectation(description: "200 thumbnails receive pixels")
            decoded.expectedFulfillmentCount = 200
            let lock = NSLock()
            var subscriptions: [Disposable] = []
            for index in 0 ..< 200 {
                DispatchQueue.global().async {
                    let data = ImageRenderData(nil, Data([UInt8(index)]), true)
                    let subscription = decodedStickerImages(.single(data), client: client).start(next: { value in
                        XCTAssertTrue(value.0 === data)
                        XCTAssertNotNil(value.1)
                        XCTAssertNil(value.2)
                        decoded.fulfill()
                    })
                    lock.lock()
                    subscriptions.append(subscription)
                    lock.unlock()
                    started.fulfill()
                }
            }
            wait(for: [started], timeout: 1)
            service.releaseReplies()
            wait(for: [decoded], timeout: 3)
            subscriptions.forEach { $0.dispose() }
        }
    }

    func testWarmEmojiPublishesInTheSamePass() {
        fixture { client, service in
            service.releaseReplies()
            let data = ImageRenderData(nil, Data([1]), true)
            let warm = expectation(description: "warm pixels")
            client.decode(Data([1])) { _ in warm.fulfill() }
            wait(for: [warm], timeout: 2)
            var published = false
            let subscription = decodedStickerImages(.single(data), client: client).start(next: { value in
                XCTAssertNotNil(value.1)
                XCTAssertTrue(Thread.isMainThread)
                published = true
            })
            XCTAssertTrue(published)
            subscription.dispose()
        }
    }

    func testDisposedEmojiDoesNotPublishLatePixels() {
        fixture { client, service in
            let subscription = decodedStickerImages(.single(ImageRenderData(nil, Data([2]), true)), client: client).start(next: { _ in
                XCTFail("Disposed thumbnail published")
            })
            subscription.dispose()
            service.releaseReplies()
            let done = expectation(description: "following decode drains")
            client.decode(Data([3])) { _ in done.fulfill() }
            wait(for: [done], timeout: 2)
        }
    }

    func testIncompleteFullSizeUsesThumbnailAndRetainsPreparedPixels() {
        fixture { client, service in
            service.releaseReplies()
            let done = expectation(description: "thumbnail only")
            var retained: CGImage?
            let subscription = decodedStickerImages(.single(ImageRenderData(Data([4]), Data([5]), false)), client: client).start(next: { value in
                XCTAssertNil(value.1)
                XCTAssertNotNil(value.2)
                retained = value.2
                done.fulfill()
            })
            wait(for: [done], timeout: 2)
            subscription.dispose()
            XCTAssertEqual(retained?.width, 1)
        }
    }

    func testCompleteFullSizeSkipsUnneededThumbnailDecode() {
        fixture { client, service in
            service.releaseReplies()
            let done = expectation(description: "full pixels without fallback work")
            let subscription = decodedStickerImages(.single(ImageRenderData(Data([4]), Data([5]), true)), client: client).start(next: { value in
                XCTAssertNotNil(value.1)
                XCTAssertNil(value.2)
                done.fulfill()
            })
            wait(for: [done], timeout: 2)
            XCTAssertEqual(service.decodedInputs, [Data([5])])
            subscription.dispose()
        }
    }

    func testFailedFullSizeDecodesThumbnailFallback() {
        fixture { client, service in
            service.releaseReplies()
            let done = expectation(description: "fallback after invalid full pixels")
            let subscription = decodedStickerImages(.single(ImageRenderData(Data([4]), Data([255]), true)), client: client).start(next: { value in
                XCTAssertNil(value.1)
                XCTAssertNotNil(value.2)
                done.fulfill()
            })
            wait(for: [done], timeout: 2)
            subscription.dispose()
        }
    }
}
