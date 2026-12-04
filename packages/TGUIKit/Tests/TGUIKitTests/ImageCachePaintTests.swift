import Cocoa
import ImageIO
import ImageDecodeXPC
import ImageDecodeServer
import SwiftSignalKit
import XCTest
@testable import TGUIKit
@testable import LoomNative

final class ImageCachePaintTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!
    private let options = ImageDecodeOptions(maxPixelSize: 64)
    private var baseline: Bool { ProcessInfo.processInfo.environment["IMAGE_CACHE_PAINT_BASELINE"] == "1" }

    override func setUp() {
        TGUIKitTestBootstrap.install()
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        client = nil
        service.invalidateAll()
        listener.invalidate()
        service = nil
        listener = nil
    }

    private func arguments() -> TransformImageArguments {
        TransformImageArguments(corners: .init(), imageSize: CGSize(width: 48, height: 48), boundingSize: CGSize(width: 48, height: 48), intrinsicInsets: .init(), scale: 1)
    }

    private func encoded() -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, testImage(CGSize(width: 64, height: 64)), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func warm(_ data: Data) {
        let ready = expectation(description: "cache populated")
        client.decode(data, options: options) { result in
            XCTAssertNotNil(result?.image)
            ready.fulfill()
        }
        wait(for: [ready], timeout: 10)
    }

    private func transformation(_ data: Data, prepare: Bool, executed: ((Bool) -> Void)? = nil) -> ImageDataTransformation {
        let client = self.client!
        let options = self.options
        let preparation: ((TransformImageArguments, ImageRenderData, @escaping () -> Void) -> Void)? = prepare ? { _, _, completion in
            client.prefetchBatch([(data, options)], completion: completion)
        } : nil
        return ImageDataTransformation(data: ImageRenderData(nil, data, true), prepare: preparation, execute: { arguments, _ in
            executed?(Thread.isMainThread)
            guard let image = client.decodeSynchronously(data, options: options)?.image else { return nil }
            let context = DrawingContext(size: arguments.drawingSize, scale: arguments.scale, clear: true)
            context.withContext { $0.draw(image, in: arguments.drawingRect) }
            return context
        })
    }

    func testCachedTransformsPaintInSamePassWithAndWithoutPreparation() {
        let data = encoded()
        warm(data)
        for prepare in [false, true] {
            let view = TransformImageView()
            view.set(arguments: arguments())
            let painted = expectation(description: "cached paint")
            view.setSignal(.single(transformation(data, prepare: prepare)), synchronousLoad: true, cacheImage: { _ in painted.fulfill() })
            XCTAssertEqual(view.image != nil, !baseline)
            wait(for: [painted], timeout: 2)
            XCTAssertNotNil(view.layer?.contents)
            view.dispose()
        }
    }

    func testColdTransformsPaintAsynchronouslyWithoutPublishingProvisionalNil() {
        for prepare in [false, true] {
            let endpoint = listener.endpoint
            let cold = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
            let retained = client
            client = cold
            let data = encoded()
            let view = TransformImageView()
            let previous = testImage(CGSize(width: 8, height: 8))
            view.image = previous
            view.set(arguments: arguments())
            let painted = expectation(description: "cold paint")
            view.setSignal(.single(transformation(data, prepare: prepare)), synchronousLoad: true, cacheImage: { result in
                XCTAssertNotNil(result.image)
                painted.fulfill()
            })
            XCTAssertTrue(view.image === previous)
            wait(for: [painted], timeout: 10)
            XCTAssertFalse(view.image === previous)
            view.dispose()
            client = retained
        }
    }

    func testRetainedLargeCachedPayloadPaintsInSamePass() {
        var data = encoded()
        data.append(Data(repeating: 0, count: 300 * 1024))
        warm(data)
        for prepare in [false, true] {
            let view = TransformImageView()
            view.set(arguments: arguments())
            let painted = expectation(description: "large cached paint")
            view.setSignal(.single(transformation(data, prepare: prepare)), synchronousLoad: true, cacheImage: { _ in painted.fulfill() })
            XCTAssertEqual(view.image != nil, !baseline)
            wait(for: [painted], timeout: 2)
            view.dispose()
        }
    }

    func testCacheLookupScopeRestoresAndPropagatesNestedMisses() {
        XCTAssertFalse(ImageDecodeCacheLookup.isActive)
        let outer = ImageDecodeCacheLookup.perform {
            XCTAssertTrue(ImageDecodeCacheLookup.isActive)
            let inner = ImageDecodeCacheLookup.perform { ImageDecodeCacheLookup.recordMiss() }
            XCTAssertTrue(inner.missed)
            XCTAssertTrue(ImageDecodeCacheLookup.isActive)
            return 42
        }
        XCTAssertTrue(outer.missed)
        XCTAssertEqual(outer.value, 42)
        XCTAssertFalse(ImageDecodeCacheLookup.isActive)
    }

    func testCacheHitPaintPerformance() {
        let data = encoded()
        warm(data)
        let transform = transformation(data, prepare: true)
        let value = arguments()
        var samples: [Double] = []
        var firstPass = 0
        for iteration in 0 ..< 60 {
            let views = (0 ..< 60).map { _ -> TransformImageView in
                let view = TransformImageView()
                view.set(arguments: value)
                return view
            }
            let painted = expectation(description: "cached screenful \(iteration)")
            let count = views.count
            painted.expectedFulfillmentCount = count
            var completed = 0
            var finished: TimeInterval?
            let start = ProcessInfo.processInfo.systemUptime
            for view in views {
                view.setSignal(.single(transform), synchronousLoad: true, cacheImage: { _ in
                    completed += 1
                    if completed == count { finished = ProcessInfo.processInfo.systemUptime }
                    painted.fulfill()
                })
            }
            let immediate = views.filter { $0.image != nil }.count
            if iteration >= 10 { firstPass += immediate }
            wait(for: [painted], timeout: 2)
            let elapsed = ((finished ?? ProcessInfo.processInfo.systemUptime) - start) * 1000
            XCTAssertEqual(immediate, baseline ? 0 : views.count)
            if iteration >= 10 { samples.append(elapsed) }
            views.forEach { $0.dispose() }
        }
        samples.sort()
        print(String(format: "IMAGE_CACHE_PAINT baseline=%@ samples=%d rows=60 p50_ms=%.3f p95_ms=%.3f same_pass=%d/3000", baseline.description, samples.count, samples[samples.count / 2], samples[Int(Double(samples.count - 1) * 0.95)], firstPass))
    }
}
