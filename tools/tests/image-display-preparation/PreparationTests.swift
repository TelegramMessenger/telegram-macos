import XCTest
import Foundation
import CoreGraphics
import ImageIO
import ImageDecodeXPC
import ImageDecodeServer

__MODEL__

__HELPER__

private var previewBlurPasses = 0

private func telegramFastBlurMore(_ width: Int32, _ height: Int32, _ rowBytes: Int32, _ bytes: UnsafeMutableRawPointer) {
    previewBlurPasses += 1
}

private func telegramFastBlur(_ width: Int32, _ height: Int32, _ rowBytes: Int32, _ bytes: UnsafeMutableRawPointer) {
    previewBlurPasses += 1
}

private extension CGSize {
    func aspectFitted(_ size: CGSize) -> CGSize {
        let scale = min(size.width / width, size.height / height)
        return CGSize(width: floor(width * scale), height: floor(height * scale))
    }

    func aspectFilled(_ size: CGSize) -> CGSize {
        let scale = max(size.width / width, size.height / height)
        return CGSize(width: floor(width * scale), height: floor(height * scale))
    }

    func fitted(_ size: CGSize) -> CGSize {
        return width <= size.width && height <= size.height ? self : aspectFitted(size)
    }
}

private final class DrawingContext {
    let context: CGContext
    var bytesPerRow: Int { context.bytesPerRow }
    var bytes: UnsafeMutableRawPointer { context.data! }

    init(size: CGSize, scale: CGFloat, clear: Bool = false) {
        context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo)!
    }

    func withFlippedContext(_ draw: (CGContext) -> Void) { draw(context) }
    func generateImage() -> CGImage? { context.makeImage() }
}

private struct PreviewArguments {
    let drawingSize: CGSize
}

private func photoPreview(_ data: ImageRenderData, fullSizeImage: CGImage?, thumbnailImage: CGImage?) -> CGImage? {
    let fittedSize = CGSize(width: 320, height: 160)
    let arguments = PreviewArguments(drawingSize: fittedSize)
    __PHOTO_PREVIEW__
    return blurredThumbnailImage
}

final class ImageDisplayPreparationTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var client: ImageDecodeClient!

    override func setUp() {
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
        listener = nil
        service = nil
    }

    private func jpeg(_ width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func prepare(_ data: ImageRenderData, size: CGSize, scale: CGFloat, transform: Bool = false) {
        let done = expectation(description: "prepared image batch")
        prefetchMediaImages(data, fittedSize: size, scale: scale, transform: transform, client: client) { done.fulfill() }
        wait(for: [done], timeout: 15)
    }

    func testLargePhotosArePreparedAtDisplayPixelSizeWithOriginalMetadata() throws {
        for side in [1280, 2560] {
            for scale in [CGFloat(1), CGFloat(2)] {
                let data = jpeg(side, height: side / 2)
                prepare(ImageRenderData(nil, data, true), size: CGSize(width: 320, height: 160), scale: scale)
                let result = try XCTUnwrap(client.decodeSynchronously(data, options: ImageDecodeOptions(maxPixelSize: Int(320 * scale), transform: false)))
                let image = try XCTUnwrap(result.image)
                XCTAssertEqual(image.width, Int(320 * scale))
                XCTAssertEqual(image.height, Int(160 * scale))
                XCTAssertEqual(result.originalSize, CGSize(width: side, height: side / 2))
            }
        }
    }

    func testFullAndBlurredThumbnailPrepareTogether() throws {
        let full = jpeg(2560, height: 1280)
        let thumbnail = jpeg(640, height: 320)
        prepare(ImageRenderData(thumbnail, full, true), size: CGSize(width: 320, height: 160), scale: 2)
        XCTAssertEqual(client.decodeSynchronously(full, options: ImageDecodeOptions(maxPixelSize: 640, transform: false))?.image?.width, 640)
        XCTAssertEqual(client.decodeSynchronously(thumbnail, options: ImageDecodeOptions(maxPixelSize: 150, transform: false))?.image?.width, 150)
    }

    func testCompleteOpaquePhotoWithPreviewSkipsBothBlurPasses() throws {
        let full = jpeg(1280, height: 640)
        let thumbnail = jpeg(640, height: 320)
        let data = ImageRenderData(thumbnail, full, true)
        prepare(data, size: CGSize(width: 320, height: 160), scale: 1)
        let image = try XCTUnwrap(client.decodeSynchronously(full, options: ImageDecodeOptions(maxPixelSize: 320, transform: false))?.image)
        let preview = try XCTUnwrap(client.decodeSynchronously(thumbnail, options: ImageDecodeOptions(maxPixelSize: 150, transform: false))?.image)
        previewBlurPasses = 0
        XCTAssertNil(photoPreview(data, fullSizeImage: image, thumbnailImage: preview))
        XCTAssertEqual(previewBlurPasses, 0)
    }

    func testIncompletePhotoWithPreviewRetainsBothBlurPasses() throws {
        let full = jpeg(1280, height: 640)
        let thumbnail = jpeg(640, height: 320)
        let data = ImageRenderData(thumbnail, full, false)
        prepare(data, size: CGSize(width: 320, height: 160), scale: 1)
        let image = try XCTUnwrap(client.decodeSynchronously(full, options: ImageDecodeOptions(maxPixelSize: 320, transform: false, incremental: true))?.image)
        let preview = try XCTUnwrap(client.decodeSynchronously(thumbnail, options: ImageDecodeOptions(maxPixelSize: 150, transform: false))?.image)
        previewBlurPasses = 0
        XCTAssertNotNil(photoPreview(data, fullSizeImage: image, thumbnailImage: preview))
        XCTAssertEqual(previewBlurPasses, 2)
    }

    func testCompleteTransparentPhotoWithPreviewRetainsBothBlurPasses() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 320, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: ImageDecodeLimits.colorSpace, bitmapInfo: ImageDecodeLimits.bitmapInfo))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 320, height: 160))
        let full = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(full, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let thumbnail = jpeg(640, height: 320)
        let data = ImageRenderData(thumbnail, full as Data, true)
        prepare(data, size: CGSize(width: 320, height: 160), scale: 1)
        let image = try XCTUnwrap(client.decodeSynchronously(full as Data, options: ImageDecodeOptions(maxPixelSize: 320, transform: false))?.image)
        let preview = try XCTUnwrap(client.decodeSynchronously(thumbnail, options: ImageDecodeOptions(maxPixelSize: 150, transform: false))?.image)
        previewBlurPasses = 0
        XCTAssertNotNil(photoPreview(data, fullSizeImage: image, thumbnailImage: preview))
        XCTAssertEqual(previewBlurPasses, 2)
    }

    func testIncrementalPhotoUsesSameDisplayBound() throws {
        let data = jpeg(2560, height: 1280)
        prepare(ImageRenderData(nil, data, false), size: CGSize(width: 320, height: 160), scale: 2)
        let result = try XCTUnwrap(client.decodeSynchronously(data, options: ImageDecodeOptions(maxPixelSize: 640, transform: false, incremental: true)))
        XCTAssertEqual(result.image?.width, 640)
        XCTAssertEqual(result.image?.height, 320)
    }

    func testInvalidDisplaySizeDoesNotDecodeFullImage() {
        let data = jpeg(2560, height: 1280)
        prepare(ImageRenderData(nil, data, true), size: CGSize(width: CGFloat.infinity, height: 160), scale: 2)
        XCTAssertNil(client.decodeSynchronously(data))
    }
}
