import AppKit
import ImageIO
import CoreServices
import XCTest
import SwiftSignalKit
import DocumentXPC

struct DocumentPDFPage {
    let image: CGImage
    let imageSize: CGSize
}
final class Operation {
    let data: Data
    let complete: (DocumentPDFPage?) -> Void
    var cancelled = false
    init(data: Data, complete: @escaping (DocumentPDFPage?) -> Void) { self.data = data; self.complete = complete }
    func cancel() { cancelled = true }
}
final class SVGOperation {
    let input: DocumentWallpaperInput
    let complete: (DocumentWallpaperResult?) -> Void
    var cancelled = false
    init(input: DocumentWallpaperInput, complete: @escaping (DocumentWallpaperResult?) -> Void) { self.input = input; self.complete = complete }
    func cancel() { cancelled = true }
}
final class DocumentClient {
    static let shared = DocumentClient()
    var operations: [Operation] = []
    var svgOperations: [SVGOperation] = []
    func wallpaperSVG(data: Data, size: CGSize, pattern: DocumentImagePreview?, render: Bool, completion: @escaping (DocumentWallpaperResult?) -> Void) -> SVGOperation {
        let operation = SVGOperation(input: .init(data: data, size: size, pattern: pattern, render: render), complete: completion)
        svgOperations.append(operation)
        submitted?()
        return operation
    }
    var submitted: (() -> Void)?
    func renderPDFNatural(data: Data, includeText: Bool, completion: @escaping (DocumentPDFPage?) -> Void) -> Operation {
        XCTAssertFalse(includeText)
        let operation = Operation(data: data, complete: completion)
        operations.append(operation)
        submitted?()
        return operation
    }
}
enum MediaBoxContent {
    static func read(path: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: path)) }
    @discardableResult static func write(_ data: Data, to path: String) -> Bool { (try? data.write(to: URL(fileURLWithPath: path), options: .atomic)) != nil }
}
enum ApiEnvironment { static var containerURL: URL? }
struct ResourceID { let stringRepresentation = "wallpaper" }
struct TelegramMediaResource { let id = ResourceID() }
struct WallpaperSettings { var intensity: Int32? = 25; var colors: [Int32] = []; var stringValue: String { "settings" } }
struct Account { var postbox = Postbox() }
struct File { let resource = TelegramMediaResource() }
struct Representation { let resource = TelegramMediaResource() }
enum Wallpaper { case image([Representation], WallpaperSettings), file(String, File, WallpaperSettings, Bool, Int?), color }
func largestImageRepresentation(_ values: [Representation]) -> Representation? { values.first }
private let resourcesQueue = Queue(name: "wallpaper-crop-tests")
typealias MediaResource = TelegramMediaResource
struct MediaResourceData {
    let bytes: Data
    var storagePath: String { "fixture" }
    func read() -> Data? { bytes }
}
struct PatternDimensions { let size: CGSize }
struct WallpaperPattern { var dimensions: PatternDimensions? }
struct CachedPatternWallpaperMaskRepresentation { var size: CGSize?; var pattern: WallpaperPattern? }
struct CachedBlurredWallpaperRepresentation {}
enum CachedMediaResourceRepresentationResult { case temporaryPath(String) }
private let cacheThreadPool = ThreadPool(threadCount: 1, threadPriority: 0.1)
func arc4random64() -> UInt64 { UInt64.random(in: 0 ... UInt64.max) }
func blurredImage(_ image: CGImage, radius: CGFloat) -> CGImage? { image }
func drawSvgImageNano(_ data: Data, _ size: CGSize, _ slots: [[String: Any]]) -> NSImage? { patternImage }
func makeLottieImage(from data: Data, key: String, size: CGSize) -> NSImage? { patternImage }
var patternImage: NSImage?
var unzippedPattern: Data?
enum StarGift { struct UniqueGift { let slug: String } }
final class Postbox {
    var path = "unused"
    var mediaBox: Postbox { self }
    func completedResourceStoragePath(_ resource: TelegramMediaResource) -> String? { path }
    func cachedRepresentationStoragePath(_ id: ResourceID, representation: CachedPatternWallpaperMaskRepresentation) -> String { path }
    func resourceStoragePath(_ resource: TelegramMediaResource) -> String { path }
}
func TGGUnzipData(_ data: Data?, _ maximum: Int) -> Data? { unzippedPattern }
func svgSlotsDataFromSVG(_ data: Data, _ size: CGSize) -> [String: String]? { nil }
extension CGSize { var bounds: CGRect { CGRect(origin: .zero, size: self) } }
extension NSImage {
    var _cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
    var jpegCGImage: CGImage? { _cgImage }
}
func generateImage(_ size: CGSize, contextGenerator: (CGSize, CGContext) -> Void, scale: CGFloat) -> CGImage? {
    guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: Int(size.width) * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    contextGenerator(size, context)
    return context.makeImage()
}
__IMPLEMENTATION__

final class WallpaperTests: XCTestCase {
    var directory: URL!
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        ApiEnvironment.containerURL = directory
        DocumentClient.shared.operations = []
        DocumentClient.shared.svgOperations = []
        DocumentClient.shared.submitted = nil
        unzippedPattern = nil
        patternImage = nil
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }
    func pdf() throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 100, height: 200)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.fill(bounds)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
    func bitmap() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 200, bitsPerComponent: 8, bytesPerRow: 400, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        return try XCTUnwrap(context.makeImage())
    }
    func testPDFUsesServiceAndCancellationSuppressesDelivery() throws {
        let bytes = try pdf()
        var delivered = false
        let disposable = wallpaperImage(bytes).start(next: { _ in delivered = true })
        let operation = try XCTUnwrap(DocumentClient.shared.operations.first)
        XCTAssertEqual(operation.data, bytes)
        disposable.dispose()
        XCTAssertTrue(operation.cancelled)
        operation.complete(.init(image: try bitmap(), imageSize: CGSize(width: 100, height: 200)))
        XCTAssertFalse(delivered)
    }
    func testBitmapFastPathPreservesSizeAndDoesNotEnterService() throws {
        let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: bitmap()).representation(using: .png, properties: [:]))
        var image: NSImage?
        let disposable = wallpaperImage(bytes).start(next: { image = $0 })
        defer { disposable.dispose() }
        XCTAssertEqual(image?.size, CGSize(width: 100, height: 200))
        XCTAssertTrue(DocumentClient.shared.operations.isEmpty)
    }
    func testUnblurredCacheStoresOnlyRenderedPixelsIncludingExistingVectorCache() throws {
        for existing in [false, true] {
            DocumentClient.shared.operations = []
            let bytes = try pdf()
            let input = directory.appendingPathComponent("received")
            try bytes.write(to: input)
            let cache = directory.appendingPathComponent("Wallpapers")
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            let output = cache.appendingPathComponent("wallpapersettings_isDark__0.png")
            if existing { try bytes.write(to: output) }
            let submitted = expectation(description: "helper")
            DocumentClient.shared.submitted = { submitted.fulfill() }
            let completed = expectation(description: "cache ready")
            var path: String?
            let disposable = moveWallpaperToCache(postbox: Postbox(), path: input.path, resource: TelegramMediaResource(), settings: WallpaperSettings()).start(next: { path = $0 }, completed: { completed.fulfill() })
            defer { disposable.dispose() }
            wait(for: [submitted], timeout: 1)
            let request = try XCTUnwrap(DocumentClient.shared.operations.first)
            request.complete(.init(image: try bitmap(), imageSize: CGSize(width: 100, height: 200)))
            wait(for: [completed], timeout: 2)
            let cached = try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(path)))
            XCTAssertNotEqual(cached, bytes)
            XCTAssertNotNil(NSBitmapImageRep(data: cached))
            let dark = try Data(contentsOf: cache.appendingPathComponent("wallpapersettings_isDark__1.png"))
            XCTAssertNotNil(NSBitmapImageRep(data: dark))
        }
    }
    func testFailureCompletesWithoutPublishingRawCacheAndNextRequestRecovers() throws {
        let input = directory.appendingPathComponent("received")
        try pdf().write(to: input)
        let submitted = expectation(description: "helper")
        DocumentClient.shared.submitted = { submitted.fulfill() }
        let completed = expectation(description: "failed cache")
        let disposable = moveWallpaperToCache(postbox: Postbox(), path: input.path, resource: TelegramMediaResource(), settings: WallpaperSettings()).start(next: { _ in XCTFail("Failure published cache") }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [submitted], timeout: 1)
        try XCTUnwrap(DocumentClient.shared.operations.first).complete(nil)
        wait(for: [completed], timeout: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Wallpapers/wallpapersettings_isDark__0.png").path))
        DocumentClient.shared.submitted = nil
        let recovered = expectation(description: "next image")
        let next = wallpaperImage(try pdf()).start(next: { XCTAssertNotNil($0); recovered.fulfill() })
        defer { next.dispose() }
        try XCTUnwrap(DocumentClient.shared.operations.last).complete(.init(image: bitmap(), imageSize: CGSize(width: 100, height: 200)))
        wait(for: [recovered], timeout: 2)
    }

    func testBlurAndPatternFallbackSubmitPDFOffMainAndWriteBitmapFiles() throws {
        let data = MediaResourceData(bytes: try pdf())
        let routes = [
            fetchCachedBlurredWallpaperRepresentation(account: Account(), resource: TelegramMediaResource(), resourceData: data, representation: CachedBlurredWallpaperRepresentation()),
            fetchCachedPatternWallpaperMaskRepresentation(account: Account(), resource: TelegramMediaResource(), resourceData: data, representation: CachedPatternWallpaperMaskRepresentation(), modelData: nil, patternData: nil)
        ]
        for route in routes {
            let submitted = expectation(description: "received document")
            DocumentClient.shared.submitted = { XCTAssertFalse(Thread.isMainThread); submitted.fulfill() }
            let finished = expectation(description: "rendered wallpaper")
            var path: String?
            let disposable = route.start(next: { result in
                if case let .temporaryPath(value) = result { path = value }
            }, completed: { finished.fulfill() })
            defer { disposable.dispose() }
            wait(for: [submitted], timeout: 2)
            try XCTUnwrap(DocumentClient.shared.operations.last).complete(.init(image: bitmap(), imageSize: CGSize(width: 100, height: 200)))
            wait(for: [finished], timeout: 2)
            let url = URL(fileURLWithPath: try XCTUnwrap(path))
            defer { try? FileManager.default.removeItem(at: url) }
            let raster = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: url)))
            XCTAssertEqual(raster.pixelsWide, 100)
            XCTAssertEqual(raster.pixelsHigh, 200)
        }
    }

    func testPatternSVGUsesAttributedServiceAndPreservesPatternPixels() throws {
        unzippedPattern = Data("<?xml?><svg/>".utf8)
        patternImage = NSImage(cgImage: try bitmap(), size: CGSize(width: 100, height: 200))
        let submitted = expectation(description: "SVG service")
        DocumentClient.shared.submitted = { submitted.fulfill() }
        let completed = expectation(description: "pattern output")
        var path: String?
        let disposable = fetchCachedPatternWallpaperMaskRepresentation(account: Account(), resource: TelegramMediaResource(), resourceData: MediaResourceData(bytes: Data([0x1f, 0x8b])), representation: CachedPatternWallpaperMaskRepresentation(pattern: WallpaperPattern()), modelData: nil, patternData: MediaResourceData(bytes: Data([1]))).start(next: { result in
            if case let .temporaryPath(value) = result { path = value }
        }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [submitted], timeout: 2)
        let request = try XCTUnwrap(DocumentClient.shared.svgOperations.last)
        XCTAssertEqual(request.input.data, unzippedPattern)
        XCTAssertTrue(request.input.render)
        XCTAssertNotNil(request.input.pattern?.makeImage())
        XCTAssertNil(path)
        request.complete(.init(image: DocumentImagePreview(image: try bitmap(), size: CGSize(width: 100, height: 200)), metadata: nil))
        wait(for: [completed], timeout: 2)
        let url = URL(fileURLWithPath: try XCTUnwrap(path))
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNotNil(NSBitmapImageRep(data: try Data(contentsOf: url)))
    }

    func testGiftMetadataUsesServiceAndCancellationSuppressesLateWrite() throws {
        unzippedPattern = Data("<?xml?><svg/>".utf8)
        let input = directory.appendingPathComponent("bitmap")
        try XCTUnwrap(NSBitmapImageRep(cgImage: bitmap()).representation(using: .png, properties: [:])).write(to: input)
        let postbox = Postbox()
        postbox.path = input.path
        let submitted = expectation(description: "gift metadata")
        DocumentClient.shared.submitted = { submitted.fulfill() }
        var published = false
        let operation = moveWallpaperToCache(postbox: postbox, path: input.path, resource: TelegramMediaResource(), settings: WallpaperSettings(), gift: .init(slug: "gift")).start(next: { _ in published = true })
        wait(for: [submitted], timeout: 2)
        let request = try XCTUnwrap(DocumentClient.shared.svgOperations.last)
        XCTAssertFalse(request.input.render)
        XCTAssertEqual(request.input.data, unzippedPattern)
        operation.dispose()
        XCTAssertTrue(request.cancelled)
        request.complete(.init(image: nil, metadata: nil))
        XCTAssertFalse(published)
    }

    func testApplyImportsOriginalPDFForFileImageAndLegacyPatternCache() throws {
        let input = directory.appendingPathComponent("received")
        try pdf().write(to: input)
        let postbox = Postbox()
        postbox.path = input.path
        for wallpaper in [Wallpaper.file("slug", File(), WallpaperSettings(), false, nil), .image([Representation()], WallpaperSettings()), .file("slug", File(), WallpaperSettings(), true, nil)] {
            let submitted = expectation(description: "apply helper")
            DocumentClient.shared.submitted = { XCTAssertFalse(Thread.isMainThread); submitted.fulfill() }
            var result: NSImage?
            let completed = expectation(description: "prepared crop source")
            let operation = wallpaperCropSource(wallpaper, account: Account(postbox: postbox)).start(next: { result = $0 }, completed: { completed.fulfill() })
            defer { operation.dispose() }
            wait(for: [submitted], timeout: 2)
            try XCTUnwrap(DocumentClient.shared.operations.last).complete(.init(image: bitmap(), imageSize: CGSize(width: 100, height: 200)))
            wait(for: [completed], timeout: 2)
            XCTAssertNotNil(result?._cgImage)
        }
    }

    func testBitmapCacheRetainsExactOriginalBytes() throws {
        let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: bitmap()).representation(using: .png, properties: [:]))
        let input = directory.appendingPathComponent("received")
        try bytes.write(to: input)
        let completed = expectation(description: "bitmap cache")
        var path: String?
        let disposable = moveWallpaperToCache(postbox: Postbox(), path: input.path, resource: TelegramMediaResource(), settings: WallpaperSettings()).start(next: { path = $0 }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [completed], timeout: 2)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: XCTUnwrap(path))), bytes)
        XCTAssertTrue(DocumentClient.shared.operations.isEmpty)
    }
}
