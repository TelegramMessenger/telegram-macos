import Cocoa
import ImageIO
import ImageDecodeXPC
import ImageDecodeServer
import SwiftSignalKit
import XCTest

private let graphicsThreadPool = ThreadPool(threadCount: 5, threadPriority: 1)

__PREPARATION__

final class AvatarImagePreparationTests: XCTestCase {
    func testCachedAvatarPreparationStaysInSamePassAndColdPreparationUsesWorker() {
        let service = ImageDecodeService()
        service.requiresSandbox = false
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer {
            service.invalidateAll()
            listener.invalidate()
        }
        let endpoint = listener.endpoint
        let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, testImage(CGSize(width: 64, height: 64)), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let payload = data as Data
        for cached in [false, true] {
            let prepared = expectation(description: "avatar prepared \(cached)")
            var inline = false
            let signal = avatarImagePreparation(.single((payload, false, false)), displayDimensions: CGSize(width: 48, height: 48), scale: 1, synchronousLoad: true, client: client)
            let disposable = signal.start(next: { _ in
                XCTAssertEqual(Thread.isMainThread, cached)
                if Thread.isMainThread { inline = true }
                prepared.fulfill()
            })
            XCTAssertEqual(inline, cached)
            wait(for: [prepared], timeout: 10)
            disposable.dispose()
        }
        let background = expectation(description: "asynchronous avatar remains background")
        let disposable = avatarImagePreparation(.single((payload, false, false)), displayDimensions: CGSize(width: 48, height: 48), scale: 1, synchronousLoad: false, client: client).start(next: { _ in
            XCTAssertFalse(Thread.isMainThread)
            background.fulfill()
        })
        wait(for: [background], timeout: 2)
        disposable.dispose()
    }
}
