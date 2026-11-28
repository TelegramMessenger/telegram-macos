import AppKit
import ImageIO
import XCTest
import SwiftSignalKit

private let resourcesQueue = Queue(name: "ImageEditorExportTests")
private var decodedImage: CGImage?
private var exportedImage: CGImage?
private var encodingSucceeds = true
private var videoSucceeds = true
private var compositionSucceeds = true
private var capturedVideoRect: CGRect?
private var capturedExportData: EditedImageData?

enum ImageDecodeColorSpace { case displayP3 }

func isolatedEditorImage(contentsOf: URL) -> CGImage? {
    return decodedImage
}

extension CGImage {
    var size: CGSize { CGSize(width: width, height: height) }
}

private func testExportToTemp(_ image: CGImage) -> URL? {
    exportedImage = image
    return encodingSucceeds ? URL(fileURLWithPath: "/fixture/export.jpeg") : nil
}

final class EditedPhotoVideos {
    static let shared = EditedPhotoVideos()
    func add(path: String) {}
}

enum ImageOrientation { case up, down, left, right, leftMirrored, rightMirrored, downMirrored }

struct EditedImageData: Equatable {
    struct Image: Equatable {
        var multiplier: CGSize
    }
    var originalUrl = URL(fileURLWithPath: "/fixture/original.png")
    var orientation: ImageOrientation?
    var images: [Image] = []
    var hasntData = false
    var hasAnimatedStickers = false

    static func makeImage(_ image: CGImage, data: EditedImageData, interface: Bool, applyPainting: Bool) -> CGImage? {
        capturedExportData = data
        return compositionSucceeds ? image : nil
    }

    private static func renderAnimatedPhoto(data: EditedImageData, image: @escaping () -> CGImage?, selectedRect: @escaping (CGImage) -> CGRect, exportData: ((CGImage) -> EditedImageData)? = nil) -> Signal<URL?, NoError> {
        if let image = image() {
            capturedVideoRect = selectedRect(image)
            capturedExportData = exportData?(image)
        }
        return .single(videoSucceeds ? URL(fileURLWithPath: "/fixture/export.mp4") : nil)
    }
__EXPORT__
}

final class EditorExportTests: XCTestCase {
    override func setUp() {
        exportedImage = nil
        decodedImage = nil
        encodingSucceeds = true
        videoSucceeds = true
        compositionSucceeds = true
        capturedVideoRect = nil
        capturedExportData = nil
    }

    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 4096, height: 2048, bitsPerComponent: 8, bytesPerRow: 4096 * 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: [1, 0, 0, 1])!)
        context.fill(CGRect(x: 0, y: 0, width: 4096, height: 2048))
        context.setFillColor(CGColor(colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, components: [0, 1, 0, 1])!)
        context.fill(CGRect(x: 3584, y: 0, width: 512, height: 2048))
        return try XCTUnwrap(context.makeImage())
    }

    private func export(_ data: EditedImageData = EditedImageData(), rect: CGRect = CGRect(x: 7000, y: 1000, width: 1000, height: 2000), size: CGSize = CGSize(width: 8000, height: 4000), animated: Bool = false) -> [EditedImageExportResult] {
        let completed = expectation(description: "export completes")
        var values: [EditedImageExportResult] = []
        let disposable = EditedImageData.generateNewUrl(data: data, selectedRect: rect, selectedImageSize: size, allowsAnimation: animated).start(next: { values.append($0) }, completed: { completed.fulfill() })
        wait(for: [completed], timeout: 2)
        disposable.dispose()
        return values
    }

    func testLargePreviewRightEdgeExportsMatchingPixels() throws {
        decodedImage = try image()
        XCTAssertEqual(export(), [.success(URL(fileURLWithPath: "/fixture/export.jpeg"))])
        let image = try XCTUnwrap(exportedImage)
        XCTAssertEqual(image.width, 512)
        XCTAssertEqual(image.height, 1024)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.displayP3)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertLessThan(pixels[0], 5)
        XCTAssertGreaterThan(pixels[1], 250)
    }

    func testEditorCompositingRetainsDisplayP3ColorsAndEightBitChannels() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let image = try XCTUnwrap(editImageCanvasGenerateImage(CGSize(width: 32, height: 16), colorSpace: space, flipped: true) { size, context in
            context.setFillColor(CGColor(colorSpace: space, components: [0, 1, 0, 1])!)
            context.fill(CGRect(origin: .zero, size: size))
        })
        let composited = try XCTUnwrap(editImageCanvasGenerateImage(image.size, colorSpace: image.colorSpace) { size, context in
            context.draw(image, in: CGRect(origin: .zero, size: size))
        })
        XCTAssertTrue(CFEqual(try XCTUnwrap(composited.colorSpace), space))
        XCTAssertEqual(composited.bitsPerComponent, 8)
        XCTAssertEqual(composited.bitsPerPixel, 32)
        XCTAssertEqual(composited.dataProvider?.data as Data?, image.dataProvider?.data as Data?)
    }

    func testOrdinarySRGBCompositionAndExportRemainEightBitJPEG() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let image = try XCTUnwrap(editImageCanvasGenerateImage(CGSize(width: 32, height: 16), colorSpace: space) { size, context in
            context.setFillColor(CGColor(colorSpace: space, components: [0, 1, 0, 1])!)
            context.fill(CGRect(origin: .zero, size: size))
        })
        XCTAssertEqual(image.bitsPerComponent, 8)
        XCTAssertEqual(image.bitsPerPixel, 32)
        XCTAssertFalse(image.bitmapInfo.contains(.floatComponents))
        XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace), space))
        let url = try XCTUnwrap(editImageExportToTemp(image))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "jpeg")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.jpeg")
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.bitsPerComponent, 8)
    }

    private func extendedImage() throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 16, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [-0.2, 1.1, 0.1, 1])))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
        return try XCTUnwrap(context.makeImage())
    }

    private func extendedComponents(_ image: CGImage) throws -> [Float] {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let components = try XCTUnwrap(context.data).assumingMemoryBound(to: Float.self)
        return (0 ..< 4).map { components[$0] }
    }

    func testExtendedSourceCompositingKeepsHalfFloatPixelsAndOutOfGamutComponents() throws {
        let source = try extendedImage()
        let once = try XCTUnwrap(editImageCanvasGenerateImage(source.size, colorSpace: source.colorSpace, flipped: true) { size, context in
            context.draw(source, in: CGRect(origin: .zero, size: size))
        })
        let twice = try XCTUnwrap(editImageCanvasGenerateImage(once.size, colorSpace: once.colorSpace) { size, context in
            context.draw(once, in: CGRect(origin: .zero, size: size))
        })
        XCTAssertEqual(twice.bitsPerComponent, 16)
        XCTAssertEqual(twice.bitsPerPixel, 64)
        XCTAssertTrue(twice.bitmapInfo.contains(.floatComponents))
        let original = try extendedComponents(source)
        let composited = try extendedComponents(twice)
        for component in 0 ..< 4 { XCTAssertEqual(composited[component], original[component], accuracy: 0.002) }
    }

    func testExtendedExportWritesReadableTIFFWithoutClippingAndReportsWriteFailure() throws {
        let source = try extendedImage()
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try XCTUnwrap(editImageExportToTemp(source, directory: directory))
        XCTAssertEqual(url.pathExtension, "tiff")
        let decodedSource = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(decodedSource) as String?, "public.tiff")
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(decodedSource, 0, nil))
        XCTAssertTrue(decoded.bitmapInfo.contains(.floatComponents))
        let original = try extendedComponents(source)
        let exported = try extendedComponents(decoded)
        for component in 0 ..< 4 { XCTAssertEqual(exported[component], original[component], accuracy: 0.002) }
        XCTAssertNil(editImageExportToTemp(source, directory: directory.appendingPathComponent("missing")))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).count, 1)
    }

    func testDecodeCropAndEncodingFailuresEmitFailureThenComplete() throws {
        XCTAssertEqual(export(), [.failure])
        decodedImage = try image()
        XCTAssertEqual(export(rect: CGRect(x: 9000, y: 0, width: 100, height: 100)), [.failure])
        XCTAssertEqual(export(rect: .zero), [.failure])
        compositionSucceeds = false
        XCTAssertEqual(export(), [.failure])
        compositionSucceeds = true
        encodingSucceeds = false
        XCTAssertEqual(export(), [.failure])
    }

    func testAnimatedExportFailureDoesNotSilentlyExportAStillImage() throws {
        decodedImage = try image()
        var data = EditedImageData()
        data.hasAnimatedStickers = true
        videoSucceeds = false
        XCTAssertEqual(export(data, animated: true), [.failure])
        XCTAssertNil(exportedImage)
    }

    func testWholeLargePreviewRetainsNoEditResult() throws {
        decodedImage = try image()
        var data = EditedImageData()
        data.hasntData = true
        XCTAssertEqual(export(data, rect: CGRect(x: 0, y: 0, width: 8000, height: 4000)), [.success(data.originalUrl)])
        XCTAssertNil(exportedImage)
    }

    func testLegacyOverlaysScaleAlongWithExportPixels() throws {
        decodedImage = try image()
        var data = EditedImageData()
        data.images = [.init(multiplier: CGSize(width: 2, height: 3))]
        _ = export(data)
        XCTAssertEqual(capturedExportData?.images.first?.multiplier, CGSize(width: 1.024, height: 1.536))
    }

    func testAnimatedExportScalesCropAfterRotation() throws {
        decodedImage = try image()
        var data = EditedImageData()
        data.orientation = .right
        data.hasAnimatedStickers = true
        _ = export(data, rect: CGRect(x: 1000, y: 7000, width: 2000, height: 1000), size: CGSize(width: 4000, height: 8000), animated: true)
        XCTAssertEqual(capturedVideoRect, CGRect(x: 512, y: 3584, width: 1024, height: 512))
    }

    func testJPEGEncodingOnlySucceedsAfterWritingAReadableFile() throws {
        let source = try image()
        let directory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try XCTUnwrap(editImageExportToTemp(source, directory: directory))
        XCTAssertEqual(url.pathExtension, "jpeg")
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 0)
        XCTAssertNotNil(NSImage(contentsOf: url))
        XCTAssertNil(editImageExportToTemp(source, directory: directory.appendingPathComponent("missing")))
    }

    func testCropValidationAndClipping() {
        let size = CGSize(width: 4096, height: 2048)
        XCTAssertNil(editImageExportRect(CGRect(x: CGFloat.infinity, y: 0, width: 10, height: 10), selectedImageSize: size, outputImageSize: size))
        XCTAssertNil(editImageExportRect(CGRect(x: 0, y: 0, width: 10, height: 10), selectedImageSize: .zero, outputImageSize: size))
        let clipped = editImageExportRect(CGRect(x: 7990, y: 0, width: 20, height: 100), selectedImageSize: CGSize(width: 8000, height: 4000), outputImageSize: size)
        XCTAssertEqual(clipped?.minX ?? 0, 4090.88, accuracy: 0.0001)
        XCTAssertEqual(clipped?.maxX, 4096)
        XCTAssertEqual(clipped?.height ?? 0, 51.2, accuracy: 0.0001)
    }
}

private var exportErrors = 0
private func showModalText(for window: Int, text: String) { exportErrors += 1 }
private enum KeyHandlerResult { case invoked }
private class ModalBase {
    func returnKeyAction() -> KeyHandlerResult { .invoked }
}
private final class ExportModal: ModalBase {
    let exportDisposable = MetaDisposable()
    let editState = Atomic(value: EditedImageData())
    let resultValue = Promise<(URL, EditedImageData?)>()
    var markAsClosed = false
    var isExporting = false
    var exportGeneration: UInt64 = 0
    var closed = false
    var allowsAnimation = false
    var confirm: ((Signal<URL, NoError>, @escaping () -> Void) -> Void)?
    let genericView = (selectedRect: CGRect(x: 7000, y: 1000, width: 1000, height: 2000), selectedImageSize: CGSize(width: 8000, height: 4000))
    let context = ModalContext()
    func close() { closed = true; markAsClosed = true; exportDisposable.set(nil) }
    deinit { exportDisposable.dispose() }
__MODAL_EXPORT__
}
private struct ModalContext { let window = 1 }

final class EditorExportLifecycleTests: XCTestCase {
    func testFailureKeepsEditorAndEditsThenRetryPublishesOnlyEditedURL() throws {
        exportErrors = 0
        decodedImage = nil
        encodingSucceeds = true
        let modal = ExportModal()
        _ = modal.editState.modify { data in
            var data = data
            data.orientation = .right
            return data
        }
        var results: [(URL, EditedImageData?)] = []
        let subscription = modal.resultValue.get().start(next: { results.append($0) })
        defer { subscription.dispose() }
        _ = modal.returnKeyAction()
        let failed = expectation(description: "failure delivered")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { failed.fulfill() }
        wait(for: [failed], timeout: 2)
        XCTAssertEqual(exportErrors, 1)
        XCTAssertTrue(results.isEmpty)
        XCTAssertFalse(modal.closed)
        XCTAssertFalse(modal.markAsClosed)
        XCTAssertFalse(modal.isExporting)
        XCTAssertNotNil(modal.editState.with { $0.orientation })
        decodedImage = try XCTUnwrap(CGContext(data: nil, width: 4096, height: 2048, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        _ = modal.returnKeyAction()
        let succeeded = expectation(description: "retry delivered")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { succeeded.fulfill() }
        wait(for: [succeeded], timeout: 2)
        XCTAssertTrue(modal.closed)
        XCTAssertEqual(results.count, 1)
        XCTAssertEqual(results.first?.0, URL(fileURLWithPath: "/fixture/export.jpeg"))
        XCTAssertNotNil(results.first?.1)
    }
}

private extension Int { func copy() -> Int { self } }

private final class ExportCanvas {
    var isClosing = false
    var isExporting = false
    var state = (editingEntityId: Optional<Int>.none, touches: [1, 2], entities: ["blur"])
    let exportDisposable = MetaDisposable()
    var exportImage: (([Int], [String], @escaping () -> Bool, @escaping (Bool) -> Void) -> Disposable)?
    var updates = 0
    var closed = false
    let window: Int? = 1
    func finishTextEditing(commit: Bool) {}
    func saveToolSettings() {}
    func updatedImage(_ touches: [Int], _ entities: [String]) { updates += 1 }
    func close() { isClosing = true; closed = true; exportDisposable.set(nil) }
    deinit { exportDisposable.dispose() }
__CANVAS_EXPORT__
}

final class PaintExportLifecycleTests: XCTestCase {
    func testPaintingFailureKeepsCanvasAndEditsForRetry() {
        exportErrors = 0
        let canvas = ExportCanvas()
        var completions: [(Bool) -> Void] = []
        var cancellations = 0
        canvas.exportImage = { touches, entities, _, completion in
            XCTAssertEqual(touches, [1, 2])
            XCTAssertEqual(entities, ["blur"])
            completions.append(completion)
            return ActionDisposable { cancellations += 1 }
        }
        canvas.done()
        canvas.done()
        XCTAssertEqual(completions.count, 1)
        XCTAssertTrue(canvas.isExporting)
        completions[0](false)
        XCTAssertFalse(canvas.closed)
        XCTAssertFalse(canvas.isClosing)
        XCTAssertFalse(canvas.isExporting)
        XCTAssertEqual(canvas.updates, 0)
        XCTAssertEqual(exportErrors, 1)
        canvas.done()
        XCTAssertEqual(completions.count, 2)
        completions[1](true)
        XCTAssertTrue(canvas.closed)
        XCTAssertEqual(canvas.updates, 1)
        XCTAssertEqual(cancellations, 2)
    }

    func testNewPaintChangesInvalidatePendingExportBeforePreviewPublication() {
        let canvas = ExportCanvas()
        var isCurrent: (() -> Bool)?
        var completion: ((Bool) -> Void)?
        canvas.exportImage = { _, _, current, callback in
            isCurrent = current
            completion = callback
            return EmptyDisposable
        }
        canvas.done()
        XCTAssertTrue(isCurrent?() == true)
        canvas.state.touches.append(3)
        XCTAssertTrue(isCurrent?() == false)
        completion?(false)
        XCTAssertFalse(canvas.closed)
        XCTAssertEqual(canvas.state.touches, [1, 2, 3])
        XCTAssertEqual(canvas.updates, 0)
    }

    func testClosingCanvasCancelsExportAndRejectsLateOutput() {
        let canvas = ExportCanvas()
        var completion: ((Bool) -> Void)?
        var cancelled = false
        canvas.exportImage = { _, _, _, callback in
            completion = callback
            return ActionDisposable { cancelled = true }
        }
        canvas.done()
        canvas.close()
        completion?(true)
        XCTAssertTrue(cancelled)
        XCTAssertEqual(canvas.updates, 0)
    }
}

private var compositionAllocation = 0
private var failedCompositionAllocation: Int?
private var blurSucceeds = true
private var orientationSucceeds = true
private func controlledGenerateImage(_ size: CGSize, colorSpace: CGColorSpace?, flipped: Bool = false, draw: (CGSize, CGContext) -> Void) -> CGImage? {
    compositionAllocation += 1
    if compositionAllocation == failedCompositionAllocation { return nil }
    return editImageCanvasGenerateImage(size, colorSpace: colorSpace, flipped: flipped, draw: draw)
}
private func editImageCanvasBlurredImage(_ image: CGImage) -> CGImage? { blurSucceeds ? image : nil }
private enum PaintAction { case blur, blurAll }
private struct Paint { let action: PaintAction }
private struct Entity {}
private func applyPaints(_ paintings: [Paint], for context: CGContext, imageSize: CGSize, blurImage: CGImage?) {}
private func applyEntities(_ entities: [Entity], for context: CGContext, size: CGSize) {}
private extension CGImage {
    func createMatchingBackingDataWithImage(orienation: ImageOrientation, keepColorSpace: Bool) -> CGImage? { orientationSucceeds ? self : nil }
}
private extension NSImage {
    func precomposed(flipVertical: Bool) -> CGImage { cgImage(forProposedRect: nil, context: nil, hints: nil)! }
}
private extension CGRect {
    func apply(multiplier: CGSize) -> CGRect { self }
}
private struct StrictComposition {
    struct Image { let img: NSImage; let rect: CGRect; let multiplier: CGSize }
    var orientation: ImageOrientation?
    var isHorizontalFlipped = false
    var paintings: [Paint] = []
    var entities: [Entity] = []
    var images: [Image] = []
__COMPOSITION__
}

final class StrictCompositionTests: XCTestCase {
    private func image() throws -> CGImage {
        try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    }
    override func setUp() {
        compositionAllocation = 0
        failedCompositionAllocation = nil
        blurSucceeds = true
        orientationSucceeds = true
    }
    func testPaintAndOverlayAllocationFailureNeverReturnsOriginal() throws {
        let source = try image()
        var data = StrictComposition()
        data.entities = [Entity()]
        for allocation in [1, 2] {
            compositionAllocation = 0
            failedCompositionAllocation = allocation
            XCTAssertNil(StrictComposition.makeImage(source, data: data, interface: false))
        }
        data.entities = []
        data.images = [.init(img: NSImage(cgImage: source, size: source.size), rect: CGRect(origin: .zero, size: source.size), multiplier: CGSize(width: 1, height: 1))]
        compositionAllocation = 0
        failedCompositionAllocation = 1
        XCTAssertNil(StrictComposition.makeImage(source, data: data, interface: false))
    }
    func testBlurAndOrientationFailureNeverReturnsUnredactedImage() throws {
        let source = try image()
        var data = StrictComposition()
        data.paintings = [.init(action: .blur)]
        blurSucceeds = false
        XCTAssertNil(StrictComposition.makeImage(source, data: data, interface: false))
        data.paintings = []
        data.orientation = .right
        orientationSucceeds = false
        XCTAssertNil(StrictComposition.makeImage(source, data: data, interface: false))
    }
}
