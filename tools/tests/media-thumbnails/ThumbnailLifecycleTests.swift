import XCTest
import Foundation
import CoreGraphics
import CoreVideo
import SwiftSignalKit

enum MediaDecodeError: Error { case rejected, poisoned, interrupted, busy }
final class IsolatedMediaThumbnailInput {
    let identity = "resource"
    let resourceIdentity: String? = "resource-alias"
    let size: Int64 = 100
    let cancelled: () -> Bool
    init?(path: String, identity: String?, cancelled: @escaping () -> Bool) {
        XCTAssertFalse(Thread.isMainThread)
        guard !cancelled() else { return nil }
        self.cancelled = cancelled
    }
}
let openings = Atomic<[(Result<CVPixelBuffer, MediaDecodeError>) -> Void]>(value: [])
var onOpen: (() -> Void)?
final class MediaDecodeRequest {
    var cancelled = false
    func cancel() { cancelled = true }
}
let requests = Atomic<[MediaDecodeRequest]>(value: [])
final class MediaDecodeClient {
    static let shared = MediaDecodeClient()
    func firstFrame(input: IsolatedMediaThumbnailInput, size: Int64, identity: String, resourceIdentity: String? = nil, maximumSize: CGSize, completion: @escaping (Result<CVPixelBuffer, MediaDecodeError>) -> Void) -> MediaDecodeRequest {
        XCTAssertFalse(Thread.isMainThread)
        _ = openings.modify { $0 + [completion] }
        let request = MediaDecodeRequest()
        _ = requests.modify { $0 + [request] }
        onOpen?()
        return request
    }
}
enum MediaDecodeImages {
    static func thumbnailSourceSize(_ buffer: CVPixelBuffer) -> CGSize? { CGSize(width: 1920, height: 1080) }
    static func thumbnailImage(_ buffer: CVPixelBuffer) -> CGImage? {
        CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
    }
}

let webmRequests = Atomic(value: 0)
func isolatedWebmThumbnail(path: String, maximumSize: CGSize) -> Signal<CGImage?, NoError> {
    _ = webmRequests.modify { $0 + 1 }
    return .single(nil)
}
protocol MediaResource {}
struct LocalFileMediaResource: MediaResource {}
struct LocalFileReferenceMediaResource: MediaResource {}
struct LocalFileVideoMediaResource: MediaResource {}
struct LocalFileGifMediaResource: MediaResource {}
struct LocalBundleResource: MediaResource {}
struct CloudMediaResource: MediaResource {}

ROUTING_IMPLEMENTATION
THUMBNAIL_IMPLEMENTATION

final class ThumbnailLifecycleTests: XCTestCase {
    override func setUp() { _ = openings.swap([]); _ = requests.swap([]); onOpen = nil }
    override func tearDown() { onOpen = nil; _ = openings.swap([]) }

    func testWebmPreviewRetainsItsExistingAlphaRenderer() {
        _ = webmRequests.swap(0)
        let done = expectation(description: "WebM")
        let disposable = isolatedMediaThumbnail(path: "sticker.webm", maximumSize: CGSize(width: 80, height: 80), webm: true).start(completed: { done.fulfill() })
        wait(for: [done], timeout: 0.1)
        disposable.dispose()
        XCTAssertEqual(webmRequests.with { $0 }, 1)
    }

    func testLocalResourcesKeepBeta() {
        let resources: [MediaResource] = [LocalFileMediaResource(), LocalFileReferenceMediaResource(), LocalFileVideoMediaResource(), LocalFileGifMediaResource(), LocalBundleResource()]
        for resource in resources { XCTAssertFalse(requiresIsolatedVideoThumbnail(resource)) }
    }

    func testNetworkResourcesRequireIsolation() {
        XCTAssertTrue(requiresIsolatedVideoThumbnail(CloudMediaResource()))
    }

    func testBusyRetriesUntilHealthyFrameWithoutPlaceholder() {
        let opened = expectation(description: "first request")
        onOpen = { opened.fulfill() }
        let finished = expectation(description: "completed")
        let disposable = isolatedMediaThumbnail(path: "network.mp4", maximumSize: CGSize(width: 80, height: 60)).start(next: { image in
            XCTAssertEqual(image?.width, 80)
        }, completed: { finished.fulfill() })
        wait(for: [opened], timeout: 1)
        for _ in 0 ..< 3 {
            let retried = expectation(description: "retry")
            onOpen = { retried.fulfill() }
            openings.with { $0.last }?(.failure(.busy))
            wait(for: [retried], timeout: 1)
        }
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 80, 60, kCVPixelFormatType_32BGRA, nil, &buffer), kCVReturnSuccess)
        openings.with { $0.last }?(.success(buffer!))
        wait(for: [finished], timeout: 1)
        disposable.dispose()
    }

    func testPoisonAndInterruptionCompleteWithPlaceholderWithoutFallback() {
        for error in [MediaDecodeError.poisoned, .interrupted] {
            let opened = expectation(description: "open")
            onOpen = { opened.fulfill() }
            let finished = expectation(description: "placeholder")
            let disposable = isolatedMediaThumbnail(path: "network.mp4", maximumSize: CGSize(width: 80, height: 60)).start(next: { XCTAssertNil($0) }, completed: { finished.fulfill() })
            wait(for: [opened], timeout: 1)
            openings.with { $0.last }?(.failure(error))
            wait(for: [finished], timeout: 1)
            disposable.dispose()
        }
    }

    func testCancelPendingRequestSuppressesLateReplyAndRetry() {
        let opened = expectation(description: "open")
        onOpen = { opened.fulfill() }
        let disposable = isolatedMediaThumbnail(path: "network.mp4", maximumSize: CGSize(width: 80, height: 60)).start(next: { _ in XCTFail("cancelled thumbnail delivered") })
        wait(for: [opened], timeout: 1)
        disposable.dispose()
        onOpen = { XCTFail("cancelled thumbnail retried") }
        openings.with { $0.last }?(.failure(.busy))
        openings.with { $0.last }?(.failure(.poisoned))
        XCTAssertEqual(openings.with { $0.count }, 1)
    }

    func testCancelScheduledRetrySuppressesNewRequest() {
        let opened = expectation(description: "open")
        onOpen = { opened.fulfill() }
        let disposable = isolatedMediaThumbnail(path: "network.mp4", maximumSize: CGSize(width: 80, height: 60)).start(next: { _ in XCTFail("cancelled thumbnail delivered") })
        wait(for: [opened], timeout: 1)
        onOpen = { XCTFail("cancelled thumbnail retried") }
        openings.with { $0.last }?(.failure(.busy))
        disposable.dispose()
        let elapsed = expectation(description: "retry interval")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { elapsed.fulfill() }
        wait(for: [elapsed], timeout: 1)
        XCTAssertEqual(openings.with { $0.count }, 1)
    }

    func testInvalidDimensionsNeverOpenAService() {
        for size in [CGSize.zero, CGSize(width: CGFloat.nan, height: 1), CGSize(width: 2049, height: 1)] {
            let finished = expectation(description: "rejected size")
            let disposable = isolatedMediaThumbnail(path: "network.mp4", maximumSize: size).start(next: { XCTAssertNil($0) }, completed: { finished.fulfill() })
            wait(for: [finished], timeout: 1)
            disposable.dispose()
        }
        XCTAssertTrue(openings.with { $0.isEmpty })
    }
}
