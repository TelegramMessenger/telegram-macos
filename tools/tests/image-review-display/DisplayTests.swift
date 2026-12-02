import Cocoa
import ImageIO
@testable import ImageDecodeXPC
import ImageDecodeServer
import SwiftSignalKit
import Svg
import XCTest

private var testClient: ImageDecodeClient!
private let graphicsThreadPool = ThreadPool(threadCount: 2, threadPriority: 1)
public struct ImageCorners {}
public struct TransformImageArguments {
    let imageSize: NSSize
    let boundingSize: NSSize
    init() {
        imageSize = .zero
        boundingSize = .zero
    }
    init(corners: ImageCorners, imageSize: NSSize, boundingSize: NSSize, intrinsicInsets: NSEdgeInsets) {
        self.imageSize = imageSize
        self.boundingSize = boundingSize
    }
}
private struct ColorPalette {
    var isDark = false
}
public final class DrawingContext {
    let image: CGImage?
    init(image: CGImage?) { self.image = image }
    func generateImage() -> CGImage? { image }
}

__MODEL__

private func remoteImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?, sourceIdentity: String? = nil) -> RemoteImageSource? {
    RemoteImageSource(data: data as Data, sourceIdentity: sourceIdentity, client: testClient)
}

__WALLPAPER__

__AVATAR__

__GALLERY__

private extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}

private extension CGSize {
    var bounds: CGRect { CGRect(origin: .zero, size: self) }
}

private func generateImage(_ size: CGSize, contextGenerator: (CGSize, CGContext) -> Void) -> CGImage? {
    guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    contextGenerator(size, context)
    return context.makeImage()
}

private final class WallpaperPreviewHarness {
    struct State {
        var imageRevision = 0
    }
    let imageDisposable = MetaDisposable()
    var state = State()
    var loadedImage: CGImage?
    var ready: (() -> Void)?
    var publications = 0
    func mutate(_ update: (inout State) -> Void) {
        XCTAssertTrue(Thread.isMainThread)
        update(&state)
        publications += 1
        ready?()
    }
    deinit {
        imageDisposable.dispose()
    }
    __PREVIEW__
}

final class ImageReviewDisplayTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: ImageDecodeService!
    private var diagnostics: ImageDecodeDiagnostics!

    override func setUp() {
        service = ImageDecodeService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        diagnostics = ImageDecodeDiagnostics()
        testClient = ImageDecodeClient(diagnostics: diagnostics) { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        testClient = nil
        service.invalidateAll()
        listener.invalidate()
        listener = nil
        service = nil
    }

    private func image(width: Int = 1600, height: Int = 800) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func jpeg(width: Int = 1600, height: Int = 800) -> Data {
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image(width: width, height: height), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func rgba(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        bytes.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return bytes
    }

    func testPreviewCallerPreparesColdSynchronousJPEG() {
        XCTAssertTrue(Thread.isMainThread)
        for prominent in [false, true] {
            let preview = WallpaperPreviewHarness()
            let ready = expectation(description: "selected wallpaper")
            preview.ready = { ready.fulfill() }
            let data = ImageRenderData(nil, jpeg(), true)
            let signal = chatWallpaperInternal(.single(data), prominent: prominent, scale: 2, drawPatternOnly: false, palette: ColorPalette())
            preview.loadImage(signal, palette: ColorPalette(), boundingSize: CGSize(width: 800, height: 400), isPattern: false, intensity: 40)
            wait(for: [ready], timeout: 10)
            XCTAssertEqual(preview.loadedImage?.width, prominent ? 960 : 1600)
            XCTAssertEqual(preview.publications, 1)
        }
    }

    func testLargeWallpaperPreparationRetainsPixelsBeyondClientCacheLimit() throws {
        let preview = WallpaperPreviewHarness()
        let ready = expectation(description: "large wallpaper")
        preview.ready = { ready.fulfill() }
        let data = ImageRenderData(nil, jpeg(width: 4096, height: 2304), true)
        let signal = chatWallpaperInternal(.single(data), prominent: false, scale: 2, drawPatternOnly: false, palette: ColorPalette())
        preview.loadImage(signal, palette: ColorPalette(), boundingSize: CGSize(width: 2048, height: 1152), isPattern: false, intensity: 40)
        wait(for: [ready], timeout: 10)
        let image = try XCTUnwrap(preview.loadedImage)
        XCTAssertEqual(image.width, 4096)
        XCTAssertEqual(image.height, 2304)
        XCTAssertGreaterThan(image.bytesPerRow * image.height, 32 * 1024 * 1024)
        XCTAssertEqual(diagnostics.snapshot().replies, 1)
    }

    func testLargeWallpaperFallbackPreparationRetainsPixelsBeyondClientCacheLimit() throws {
        let preview = WallpaperPreviewHarness()
        let ready = expectation(description: "large fallback wallpaper")
        preview.ready = { ready.fulfill() }
        let data = ImageRenderData(jpeg(width: 4096, height: 2304), nil, false)
        let signal = chatWallpaperInternal(.single(data), prominent: false, scale: 2, drawPatternOnly: false, palette: ColorPalette())
        preview.loadImage(signal, palette: ColorPalette(), boundingSize: CGSize(width: 2048, height: 1152), isPattern: false, intensity: 40)
        wait(for: [ready], timeout: 10)
        let image = try XCTUnwrap(preview.loadedImage)
        XCTAssertEqual(image.width, 4096)
        XCTAssertEqual(image.height, 2304)
        XCTAssertGreaterThan(image.bytesPerRow * image.height, 32 * 1024 * 1024)
        XCTAssertEqual(diagnostics.snapshot().replies, 1)
    }

    func testLargeWallpaperPreparedPixelsSurviveRepeatedDrawingAndReleaseWithTransformation() throws {
        let data = ImageRenderData(nil, jpeg(width: 4096, height: 2304), true)
        let loaded = expectation(description: "prepared large wallpaper")
        var transform: ImageDataTransformation?
        let disposable = chatWallpaperInternal(.single(data), prominent: false, scale: 2, drawPatternOnly: false, palette: ColorPalette()).start(next: { value in
            transform = value
            value.prepare?(TransformImageArguments(), data) { loaded.fulfill() }
        })
        wait(for: [loaded], timeout: 10)
        weak var pixels: CGImage?
        autoreleasepool {
            for width in [2048, 1024, 640] {
                let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: CGSize(width: 4096, height: 2304), boundingSize: CGSize(width: width, height: width), intrinsicInsets: NSEdgeInsets())
                var inline = false
                transform?.prepare?(arguments, data) { inline = true }
                XCTAssertTrue(inline)
                let image = transform?.execute(arguments, data)?.generateImage()
                XCTAssertEqual(image?.width, 4096)
                XCTAssertEqual(image?.height, 2304)
                pixels = image
            }
        }
        XCTAssertNotNil(pixels)
        XCTAssertEqual(diagnostics.snapshot().replies, 1)
        transform = nil
        disposable.dispose()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertNil(pixels)
    }

    func testFailedWallpaperPreparationRetriesBeforeRendering() {
        let data = ImageRenderData(jpeg(), Data([0xff, 0x00, 0xff, 0x00]), true)
        let loaded = expectation(description: "initial failed wallpaper")
        var transform: ImageDataTransformation?
        let disposable = chatWallpaperInternal(.single(data), prominent: false, scale: 2, drawPatternOnly: false, palette: ColorPalette()).start(next: { value in
            transform = value
            value.prepare?(TransformImageArguments(), data) { loaded.fulfill() }
        })
        wait(for: [loaded], timeout: 10)
        let replies = diagnostics.snapshot().replies
        let retried = expectation(description: "retried failed wallpaper")
        transform?.prepare?(TransformImageArguments(), data) {
            XCTAssertFalse(Thread.isMainThread)
            retried.fulfill()
        }
        wait(for: [retried], timeout: 10)
        XCTAssertEqual(diagnostics.snapshot().replies, replies + 1)
        disposable.dispose()
    }

    func testPreviewCallerWaitsForPreparationAndDrawsOffMain() {
        let preview = WallpaperPreviewHarness()
        let ready = expectation(description: "prepared preview")
        preview.ready = { ready.fulfill() }
        var complete: (() -> Void)?
        let pixels = image()
        let transform = ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
            XCTAssertFalse(Thread.isMainThread)
            return DrawingContext(image: pixels)
        })
        preview.loadImage(.single(transform), palette: ColorPalette(), boundingSize: pixels.size, isPattern: false, intensity: 40)
        XCTAssertEqual(preview.publications, 0)
        XCTAssertNotNil(complete)
        complete?()
        wait(for: [ready], timeout: 10)
        XCTAssertEqual(preview.loadedImage?.width, 1600)
    }

    func testPreviewCallerDiscardsNilTransformationWithoutClearingCurrentFrame() {
        let preview = WallpaperPreviewHarness()
        let pixels = image()
        preview.loadedImage = pixels
        let executed = expectation(description: "Invalidated transformation executed")
        let published = expectation(description: "Invalidated result is not published")
        published.isInverted = true
        preview.ready = { published.fulfill() }
        let transform = ImageDataTransformation(execute: { _, _ in
            executed.fulfill()
            return nil
        })
        preview.loadImage(.single(transform), palette: ColorPalette(), boundingSize: pixels.size, isPattern: true, intensity: 40)
        wait(for: [executed, published], timeout: 0.2)
        XCTAssertTrue(preview.loadedImage === pixels)
        XCTAssertEqual(preview.publications, 0)
    }

    func testAvatarCallerRendersColdDownloadedPatternAfterTakeDisposesSource() throws {
        let data = jpeg(width: 64, height: 32)
        var subscriber: Subscriber<ImageRenderData, NoError>?
        let disposed = Atomic(value: false)
        let source = Signal<ImageRenderData, NoError> {
            subscriber = $0
            return ActionDisposable { _ = disposed.swap(true) }
        }
        let transformations = chatWallpaperInternal(source, prominent: false, scale: 1, drawPatternOnly: false, palette: ColorPalette())
        let rendered = expectation(description: "Avatar pattern background")
        let queue = ImageDecodeClient.synchronousQueue
        queue.suspend()
        var output: CGImage?
        let disposable = avatarPatternBackground(transformations, arguments: TransformImageArguments()).start(next: { image in
            XCTAssertTrue(disposed.with { $0 })
            output = image
            rendered.fulfill()
        })
        subscriber?.putNext(ImageRenderData(nil, nil, false))
        subscriber?.putNext(ImageRenderData(nil, data, true))
        XCTAssertTrue(disposed.with { $0 })
        queue.resume()
        wait(for: [rendered], timeout: 10)
        disposable.dispose()
        let image = try XCTUnwrap(output)
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 32)
        let reference = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
        XCTAssertLessThanOrEqual(zip(rgba(image), rgba(reference)).map { abs(Int($0) - Int($1)) }.max() ?? 0, 2)
    }

    func testPreviewCallerCancellationDropsLatePreparation() {
        let preview = WallpaperPreviewHarness()
        var complete: (() -> Void)?
        let transform = ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
            XCTFail("cancelled preview drawn")
            return nil
        })
        preview.loadImage(.single(transform), palette: ColorPalette(), boundingSize: CGSize(width: 800, height: 400), isPattern: false, intensity: 40)
        preview.imageDisposable.dispose()
        XCTAssertNotNil(complete)
        complete?()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(preview.publications, 0)
    }

    func testPreviewCallerReplacementDropsPreviousPreparation() {
        let preview = WallpaperPreviewHarness()
        let ready = expectation(description: "replacement preview")
        preview.ready = { ready.fulfill() }
        var complete: (() -> Void)?
        let first = ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
            XCTFail("old preview drawn")
            return nil
        })
        preview.loadImage(.single(first), palette: ColorPalette(), boundingSize: CGSize(width: 800, height: 400), isPattern: false, intensity: 40)
        let pixels = image()
        let replacement = ImageDataTransformation(execute: { _, _ in DrawingContext(image: pixels) })
        preview.loadImage(.single(replacement), palette: ColorPalette(), boundingSize: pixels.size, isPattern: false, intensity: 40)
        XCTAssertNotNil(complete)
        complete?()
        wait(for: [ready], timeout: 10)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(preview.publications, 1)
        XCTAssertEqual(preview.loadedImage?.width, 1600)
    }

    func testPreviewCallerNewResourceEmissionDropsPreviousPreparation() {
        let preview = WallpaperPreviewHarness()
        let ready = expectation(description: "latest resource")
        preview.ready = { ready.fulfill() }
        var emit: ((ImageDataTransformation) -> Void)?
        let signal = Signal<ImageDataTransformation, NoError> { subscriber in
            emit = { subscriber.putNext($0) }
            return EmptyDisposable
        }
        preview.loadImage(signal, palette: ColorPalette(), boundingSize: CGSize(width: 800, height: 400), isPattern: false, intensity: 40)
        var complete: (() -> Void)?
        emit?(ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
            XCTFail("old resource drawn")
            return nil
        }))
        let pixels = image()
        emit?(ImageDataTransformation(execute: { _, _ in DrawingContext(image: pixels) }))
        XCTAssertNotNil(complete)
        complete?()
        wait(for: [ready], timeout: 10)
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(preview.publications, 1)
        XCTAssertEqual(preview.loadedImage?.width, 1600)
    }

    func testPreviewCallerReleaseDropsPendingPreparation() {
        weak var releasedPreview: WallpaperPreviewHarness?
        var complete: (() -> Void)?
        autoreleasepool {
            let preview = WallpaperPreviewHarness()
            releasedPreview = preview
            let transform = ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
                XCTFail("released preview drawn")
                return nil
            })
            preview.loadImage(.single(transform), palette: ColorPalette(), boundingSize: CGSize(width: 800, height: 400), isPattern: false, intensity: 40)
        }
        XCTAssertNil(releasedPreview)
        XCTAssertNotNil(complete)
        complete?()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    func testPreviewCallerDarkPatternRetainsIntensityPixels() throws {
        let preview = WallpaperPreviewHarness()
        let ready = expectation(description: "dark pattern")
        preview.ready = { ready.fulfill() }
        let pixels = image()
        let transform = ImageDataTransformation(execute: { _, _ in DrawingContext(image: pixels) })
        preview.loadImage(.single(transform), palette: ColorPalette(isDark: true), boundingSize: pixels.size, isPattern: true, intensity: 40)
        wait(for: [ready], timeout: 10)
        let image = try XCTUnwrap(preview.loadedImage)
        let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
        XCTAssertEqual(image.width, 1600)
        XCTAssertEqual(Array(bytes.prefix(4)), [0, 0, 0, 153])
    }

    func testColdSynchronousWallpaperPreparesCompletePixels() {
        for prominent in [false, true] {
            let ready = expectation(description: "wallpaper pixels")
            let data = ImageRenderData(nil, jpeg(), true)
            let disposable = chatWallpaperInternal(.single(data), prominent: prominent, scale: 2, drawPatternOnly: false, palette: ColorPalette()).start(next: { transform in
                let draw = {
                    let image = transform.execute(TransformImageArguments(), transform.data)?.generateImage()
                    XCTAssertEqual(image?.width, prominent ? 960 : 1600)
                    ready.fulfill()
                }
                if let prepare = transform.prepare {
                    prepare(TransformImageArguments(), transform.data, draw)
                } else {
                    draw()
                }
            })
            wait(for: [ready], timeout: 10)
            disposable.dispose()
        }
    }

    func testWarmWallpaperPreparationCompletesInline() {
        let data = ImageRenderData(nil, jpeg(), true)
        let loaded = expectation(description: "initial wallpaper")
        var transform: ImageDataTransformation?
        let disposable = chatWallpaperInternal(.single(data), prominent: false, scale: 2, drawPatternOnly: false, palette: ColorPalette()).start(next: { value in
            transform = value
            if let prepare = value.prepare {
                prepare(TransformImageArguments(), data) { loaded.fulfill() }
            } else {
                loaded.fulfill()
            }
        })
        wait(for: [loaded], timeout: 10)
        var inline = false
        transform?.prepare?(TransformImageArguments(), data) { inline = true }
        XCTAssertTrue(inline)
        XCTAssertNotNil(transform?.execute(TransformImageArguments(), data)?.generateImage())
        disposable.dispose()
        var newTransformInline = false
        let warmed = chatWallpaperInternal(.single(data), prominent: false, scale: 2, drawPatternOnly: false, palette: ColorPalette()).start(next: { value in
            value.prepare?(TransformImageArguments(), data) { newTransformInline = true }
            XCTAssertTrue(newTransformInline)
            XCTAssertNotNil(value.execute(TransformImageArguments(), data)?.generateImage())
        })
        warmed.dispose()
    }

    func testGalleryWaitsForPreparationAndDrawsOffMain() {
        let ready = expectation(description: "gallery poster")
        var complete: (() -> Void)?
        var draws = 0
        let pixels = image()
        let transform = ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
            XCTAssertFalse(Thread.isMainThread)
            draws += 1
            return DrawingContext(image: pixels)
        })
        let disposable = galleryPoster(.single(transform), arguments: TransformImageArguments()).start(next: { image in
            XCTAssertNotNil(image)
            ready.fulfill()
        })
        XCTAssertEqual(draws, 0)
        XCTAssertNotNil(complete)
        complete?()
        wait(for: [ready], timeout: 10)
        XCTAssertEqual(draws, 1)
        disposable.dispose()
    }

    func testGalleryCancellationDropsLatePreparation() {
        var complete: (() -> Void)?
        let transform = ImageDataTransformation(prepare: { _, _, completion in complete = completion }, execute: { _, _ in
            XCTFail("cancelled poster drawn")
            return nil
        })
        let disposable = galleryPoster(.single(transform), arguments: TransformImageArguments()).start(next: { _ in XCTFail("cancelled poster published") })
        disposable.dispose()
        XCTAssertNotNil(complete)
        complete?()
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
    }

    func testRatingBadgeBackgroundAndBorderHaveVisiblePixels() throws {
        let scales: [CGFloat] = [__SCALES__]
        for (index, part) in ["outer", "inner"].enumerated() {
            let url = URL(fileURLWithPath: __ROOT__).appendingPathComponent("Resources/levels/profile_level1_\(part).svg")
            let data = try Data(contentsOf: url)
            let image = try XCTUnwrap(drawSvgImage(data, CGSize(width: 26, height: 26), nil, nil, scales[index], false))
            var rect = CGRect(x: 0, y: 0, width: 26, height: 26)
            let pixels = try XCTUnwrap(image.cgImage(forProposedRect: &rect, context: nil, hints: nil))
            XCTAssertGreaterThan(pixels.width, 0)
            XCTAssertGreaterThan(pixels.height, 0)
            let bytes = try XCTUnwrap(pixels.dataProvider?.data) as Data
            XCTAssertTrue(bytes.contains(where: { $0 != 0 }))
        }
    }
}
