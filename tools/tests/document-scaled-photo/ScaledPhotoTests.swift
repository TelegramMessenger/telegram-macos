import AppKit
import ImageIO
import CoreServices
import XCTest
import SwiftSignalKit

protocol MediaResource {}
protocol EncryptedMediaResource {}
final class SecretFileMediaResource: MediaResource {}
final class LocalFileMediaResource: MediaResource {}
final class LocalFileReferenceMediaResource: MediaResource {}
struct PhotoRepresentation { let resource: MediaResource }
struct CachedScaledImageRepresentation { let size: CGSize }
enum CachedMediaResourceRepresentationResult { case temporaryPath(String) }
struct MediaResourceData {
    let bytes: Data?
    func read() -> Data? {
        XCTAssertFalse(Thread.isMainThread)
        return bytes
    }
}
final class MediaBox {
    weak var account: Account?
    var data: Data?
    var cachedSizes: [CGSize] = []
    func resourceData(_ resource: MediaResource, attemptSynchronously: Bool = false) -> Signal<MediaResourceData, NoError> { .single(MediaResourceData(bytes: data)) }
    func cachedResourceRepresentation(_ resource: MediaResource, representation: CachedScaledImageRepresentation, complete: Bool, attemptSynchronously: Bool) -> Signal<MediaResourceData, NoError> {
        cachedSizes.append(representation.size)
        return fetchCachedScaledImageRepresentation(account: account!, resource: resource, representation: representation) |> map { result in
            if case let .temporaryPath(path) = result { try? FileManager.default.removeItem(atPath: path) }
            return MediaResourceData(bytes: nil)
        }
    }
}
final class Postbox { let mediaBox = MediaBox() }
final class Account {
    let postbox = Postbox()
    init() { postbox.mediaBox.account = self }
}
struct DocumentPDFPage { let image: CGImage; let imageSize: CGSize }
final class Operation {
    let data: Data
    let includeText: Bool
    let complete: (DocumentPDFPage?) -> Void
    var cancelled = false
    init(data: Data, includeText: Bool, complete: @escaping (DocumentPDFPage?) -> Void) {
        self.data = data
        self.includeText = includeText
        self.complete = complete
    }
    func cancel() { cancelled = true }
}
final class DocumentClient {
    static let shared = DocumentClient()
    var submitted: ((Operation) -> Void)?
    func renderReceivedPDFPreview(data: Data, completion: @escaping (DocumentPDFPage?) -> Void) -> Operation {
        XCTAssertFalse(Thread.isMainThread)
        let operation = Operation(data: data, includeText: false, complete: completion)
        submitted?(operation)
        return operation
    }
}
private final class ThreadPool {
    let worker: SwiftSignalKit.ThreadPool
    let starts = Atomic<Int>(value: 0)
    let deliveries = Atomic<Int>(value: 0)
    init(threadCount: Int, threadPriority: Double) {
        worker = SwiftSignalKit.ThreadPool(threadCount: threadCount, threadPriority: threadPriority)
    }
}
private func runOn<T, E>(_ pool: ThreadPool) -> (Signal<T, E>) -> Signal<T, E> {
    { signal in
        Signal { subscriber in
            _ = pool.starts.modify { $0 + 1 }
            return (signal |> SwiftSignalKit.runOn(pool.worker)).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
}
private func deliverOn<T, E>(_ pool: ThreadPool) -> (Signal<T, E>) -> Signal<T, E> {
    { signal in
        let counted = Signal<T, E> { subscriber in
            signal.start(next: { value in
                _ = pool.deliveries.modify { $0 + 1 }
                subscriber.putNext(value)
            }, error: { error in
                _ = pool.deliveries.modify { $0 + 1 }
                subscriber.putError(error)
            }, completed: {
                _ = pool.deliveries.modify { $0 + 1 }
                subscriber.putCompletion()
            })
        }
        return counted |> SwiftSignalKit.deliverOn(pool.worker)
    }
}
private let cacheThreadPool = ThreadPool(threadCount: 1, threadPriority: 0.1)
func generateImage(_ size: CGSize, contextGenerator: (CGSize, CGContext) -> Void) -> CGImage? {
    XCTAssertFalse(Thread.isMainThread)
    guard let context = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: Int(size.width * 2) * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.scaleBy(x: 2, y: 2)
    contextGenerator(size, context)
    return context.makeImage()
}
__IMPLEMENTATION__

final class ScaledPhotoTests: XCTestCase {
    override func setUp() {
        _ = cacheThreadPool.starts.swap(0)
        _ = cacheThreadPool.deliveries.swap(0)
    }
    override func tearDown() { DocumentClient.shared.submitted = nil }

    private func fixture(_ type: String) throws -> Data {
        if type == "svg" { return Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"80\" height=\"40\"><rect width=\"80\" height=\"40\" fill=\"red\"/><circle cx=\"30\" cy=\"15\" r=\"12\" fill=\"blue\"/></svg>".utf8) }
        if type == "png" {
            let image = try XCTUnwrap(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            image.setFillColor(NSColor.red.cgColor)
            image.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
            return try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(image.makeImage())).representation(using: .png, properties: [:]))
        }
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 80, height: 40)
        let pdf = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &bounds, nil))
        pdf.beginPDFPage(nil)
        pdf.setFillColor(NSColor.red.cgColor)
        pdf.fill(bounds)
        pdf.setFillColor(NSColor.blue.cgColor)
        pdf.fillEllipse(in: CGRect(x: 18, y: 3, width: 24, height: 24))
        pdf.endPDFPage()
        pdf.closePDF()
        return data as Data
    }

    private func signal(_ data: Data?, resource: MediaResource = SecretFileMediaResource()) -> Signal<CachedMediaResourceRepresentationResult, NoError> {
        let account = Account()
        account.postbox.mediaBox.data = data
        return fetchCachedScaledImageRepresentation(account: account, resource: resource, representation: CachedScaledImageRepresentation(size: CGSize(width: 20, height: 20)))
    }

    private func expectedJPEG(_ data: Data) throws -> Data {
        let image = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: 40, height: 40))
        let output = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(output, kUTTypeJPEG, 1, nil))
        CGImageDestinationSetProperties(destination, nil)
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), [kCGImageDestinationLossyCompressionQuality: Float(0.5)] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return output as Data
    }

    func testSecretPhotoPDFRequiresServiceAndPreservesJPEG() throws {
        for type in ["pdf"] {
            let bytes = try fixture(type)
            let expected = try expectedJPEG(bytes)
            let source = try XCTUnwrap(NSImage(data: bytes))
            let raster = try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let submitted = expectation(description: "document request")
            let completed = expectation(description: "cache")
            DocumentClient.shared.submitted = { request in
                XCTAssertEqual(request.data, bytes)
                XCTAssertFalse(request.includeText)
                DispatchQueue.main.async {
                    request.complete(DocumentPDFPage(image: raster, imageSize: source.size))
                }
                submitted.fulfill()
            }
            let operation = signal(bytes).start(next: { result in
                XCTAssertFalse(Thread.isMainThread)
                if case let .temporaryPath(path) = result {
                    XCTAssertEqual(try? Data(contentsOf: URL(fileURLWithPath: path)), expected)
                    try? FileManager.default.removeItem(atPath: path)
                }
            }, completed: completed.fulfill)
            wait(for: [submitted, completed], timeout: 2)
            operation.dispose()
        }
    }

    func testPrefixedSecretPhotoPDFEntersServiceBeforeAnyAppImageDecode() throws {
        for prefix in [Data([0x0b]), Data([0xef, 0xbb, 0xbf]), Data([0xfe, 0xff]), Data([0xff, 0xfe]), Data([0x78]), Data([0x3c]), Data([0x00, 0xff]), Data([0x01, 0x80, 0xff])] {
            let bytes = prefix + (try fixture("pdf"))
            let submitted = expectation(description: "prefixed PDF service request")
            let completed = expectation(description: "prefixed PDF placeholder")
            DocumentClient.shared.submitted = { request in
                XCTAssertEqual(request.data, bytes)
                request.complete(nil)
                submitted.fulfill()
            }
            let operation = signal(bytes).start(next: { _ in
                XCTFail("Received PDF reached the app image decoder")
            }, completed: completed.fulfill)
            wait(for: [submitted, completed], timeout: 2)
            operation.dispose()
        }
    }

    func testReceivedSVGKeepsBetaImageImportAndJPEGWithoutService() throws {
        let bytes = try fixture("svg")
        let expected = try expectedJPEG(bytes)
        DocumentClient.shared.submitted = { _ in XCTFail("Deferred SVG entered the service") }
        let completed = expectation(description: "beta SVG cache")
        let operation = signal(bytes).start(next: { result in
            if case let .temporaryPath(path) = result {
                XCTAssertEqual(try? Data(contentsOf: URL(fileURLWithPath: path)), expected)
                try? FileManager.default.removeItem(atPath: path)
            }
        }, completed: completed.fulfill)
        wait(for: [completed], timeout: 2)
        operation.dispose()
        XCTAssertEqual(cacheThreadPool.deliveries.with { $0 }, 0)
    }

    func testLocalPDFResourcesKeepBetaImageImportAndJPEGWithoutService() throws {
        for resource in [LocalFileMediaResource(), LocalFileReferenceMediaResource()] as [MediaResource] {
            let bytes = try fixture("pdf")
            let expected = try expectedJPEG(bytes)
            DocumentClient.shared.submitted = { _ in XCTFail("Local PDF entered the service") }
            let completed = expectation(description: "beta local PDF cache")
            let operation = signal(bytes, resource: resource).start(next: { result in
                if case let .temporaryPath(path) = result {
                    XCTAssertEqual(try? Data(contentsOf: URL(fileURLWithPath: path)), expected)
                    try? FileManager.default.removeItem(atPath: path)
                }
            }, completed: completed.fulfill)
            wait(for: [completed], timeout: 2)
            operation.dispose()
        }
        XCTAssertEqual(cacheThreadPool.deliveries.with { $0 }, 0)
    }

    func testReplyPhotoSecretResourceSelectsScaledCacheAndRequiresService() throws {
        let account = Account()
        let bytes = try fixture("pdf")
        account.postbox.mediaBox.data = bytes
        let submitted = expectation(description: "secret reply document")
        let completed = expectation(description: "secret reply placeholder")
        DocumentClient.shared.submitted = { request in
            XCTAssertEqual(request.data, bytes)
            request.complete(nil)
            submitted.fulfill()
        }
        let operation = replyPhotoThumbnail(account: account, largestRepresentation: PhotoRepresentation(resource: SecretFileMediaResource())).start(completed: completed.fulfill)
        XCTAssertEqual(account.postbox.mediaBox.cachedSizes, [CGSize(width: 160, height: 160)])
        wait(for: [submitted, completed], timeout: 2)
        operation.dispose()
    }

    func testBitmapKeepsExistingLocalPathAndJPEG() throws {
        let bytes = try fixture("png")
        let expected = try expectedJPEG(bytes)
        DocumentClient.shared.submitted = { _ in XCTFail("Bitmap entered document service") }
        let completed = expectation(description: "bitmap")
        let operation = signal(bytes).start(next: { result in
            if case let .temporaryPath(path) = result {
                XCTAssertEqual(try? Data(contentsOf: URL(fileURLWithPath: path)), expected)
                try? FileManager.default.removeItem(atPath: path)
            }
        }, completed: completed.fulfill)
        wait(for: [completed], timeout: 2)
        operation.dispose()
    }

    func testBitmapKeepsOneInitialWorkerTaskWithoutDeliveryHops() throws {
        let completed = expectation(description: "bitmap scheduling")
        let operation = signal(try fixture("png")).start(next: { result in
            if case let .temporaryPath(path) = result { try? FileManager.default.removeItem(atPath: path) }
        }, completed: completed.fulfill)
        wait(for: [completed], timeout: 2)
        operation.dispose()
        XCTAssertEqual(cacheThreadPool.starts.with { $0 }, 1)
        XCTAssertEqual(cacheThreadPool.deliveries.with { $0 }, 0)
    }

    func testFailedDocumentCompletesWithoutCacheAndHealthyBitmapRecovers() throws {
        DocumentClient.shared.submitted = { $0.complete(nil) }
        let completed = expectation(description: "placeholder")
        let operation = signal(try fixture("pdf")).start(next: { _ in XCTFail("Failed document produced cache") }, completed: completed.fulfill)
        wait(for: [completed], timeout: 2)
        operation.dispose()
        try testBitmapKeepsExistingLocalPathAndJPEG()
    }

    func testCancellationStopsServiceAndSuppressesLateCache() throws {
        let submitted = expectation(description: "request")
        let delivered = expectation(description: "late cache")
        delivered.isInverted = true
        defer { wait(for: [delivered], timeout: 0.1) }
        var request: Operation?
        DocumentClient.shared.submitted = { request = $0; submitted.fulfill() }
        let operation = signal(try fixture("pdf")).start(next: { _ in delivered.fulfill() })
        wait(for: [submitted], timeout: 2)
        let active = try XCTUnwrap(request)
        operation.dispose()
        XCTAssertTrue(active.cancelled)
        let source = try XCTUnwrap(NSImage(data: fixture("pdf")))
        active.complete(DocumentPDFPage(image: try XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil)), imageSize: source.size))
    }

    func testUnreadableResourceCompletesWithoutCache() {
        let completed = expectation(description: "unreadable")
        let operation = signal(nil).start(next: { _ in XCTFail("Unreadable data produced cache") }, completed: completed.fulfill)
        wait(for: [completed], timeout: 2)
        operation.dispose()
    }
}
