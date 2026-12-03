
import SwiftSignalKit

private let markdownImageURLAttribute = NSAttributedString.Key("NSImageURL")

struct DocumentPDFPage {
    let image: CGImage
}

final class DocumentOperation {
    let data: Data
    let includeText: Bool
    let complete: (DocumentPDFPage?) -> Void
    let createdOnMain = Thread.isMainThread
    var cancelled = false
    init(data: Data, includeText: Bool, complete: @escaping (DocumentPDFPage?) -> Void) {
        self.data = data
        self.includeText = includeText
        self.complete = complete
    }
    func cancel() { cancelled = true }
}

struct MarkdownValue {
    let data: Data
    func makeAttributedString(baseURL: URL?) -> NSAttributedString? {
        if #available(macOS 12.0, *) { return try? NSAttributedString(markdown: data, options: .init(), baseURL: baseURL) }
        return nil
    }
}
final class MarkdownOperation {
    let data: Data
    let complete: (MarkdownValue?) -> Void
    let createdOnMain = Thread.isMainThread
    var cancelled = false
    init(data: Data, complete: @escaping (MarkdownValue?) -> Void) { self.data = data; self.complete = complete }
    func cancel() { cancelled = true }
}

final class DocumentClient {
    static let shared = DocumentClient()
    static let fast = DocumentClient()
    var deferMarkdown = false
    private var storedMarkdown: [MarkdownOperation] = []
    var markdownRequests: [MarkdownOperation] {
        get { lock.lock(); defer { lock.unlock() }; return storedMarkdown }
        set { lock.lock(); storedMarkdown = newValue; lock.unlock() }
    }
    func importMarkdown(data: Data, completion: @escaping (MarkdownValue?) -> Void) -> MarkdownOperation {
        let request = MarkdownOperation(data: data, complete: completion)
        lock.lock()
        storedMarkdown.append(request)
        lock.unlock()
        if !deferMarkdown {
            DispatchQueue.global().async { completion(MarkdownValue(data: data)) }
        }
        return request
    }
    private let lock = NSLock()
    private var storedRequests: [DocumentOperation] = []
    var requests: [DocumentOperation] {
        get { lock.lock(); defer { lock.unlock() }; return storedRequests }
        set { lock.lock(); storedRequests = newValue; lock.unlock() }
    }
    func renderPDFNatural(data: Data, includeText: Bool, completion: @escaping (DocumentPDFPage?) -> Void) -> DocumentOperation {
        let request = DocumentOperation(data: data, includeText: includeText, complete: completion)
        lock.lock()
        storedRequests.append(request)
        lock.unlock()
        return request
    }
}

__PREPARATION__

final class MarkdownAsyncTests: XCTestCase {
    override func setUp() { DocumentClient.shared.requests = [] }

    private func pdf() throws -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 100, height: 200)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    private func bitmap(width: Int = 100, height: Int = 200) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return try XCTUnwrap(context.makeImage())
    }

    private func url(_ data: Data, mime: String = "image/png") -> String {
        "data:\(mime);base64,\(data.base64EncodedString())"
    }

    private func text(_ urls: [String]) -> NSAttributedString {
        let value = NSMutableAttributedString(string: String(repeating: "x ", count: urls.count))
        for (index, url) in urls.enumerated() {
            value.addAttribute(markdownImageURLAttribute, value: url, range: NSRange(location: index * 2, length: 1))
        }
        return value
    }

    func testSpoofedPNGAndExplicitPDFWaitForServiceThenReturnRaster() throws {
        for mime in ["image/png", "application/pdf"] {
            DocumentClient.shared.requests = []
            let data = try pdf()
            let key = url(data, mime: mime)
            var outputs: [[String: MarkdownResolvedImageSource]?] = []
            let disposable = markdownPrepareDataImages(text([key]), limits: MarkdownSafetyLimits()).start(next: { outputs.append($0) })
            XCTAssertTrue(outputs.isEmpty)
            let request = try XCTUnwrap(DocumentClient.shared.requests.first)
            XCTAssertEqual(request.data, data)
            XCTAssertFalse(request.includeText)
            request.complete(DocumentPDFPage(image: try bitmap()))
            XCTAssertEqual(outputs.count, 1)
            guard case let .data(raster, dimensions) = outputs[0]?[key] else { return XCTFail("PDF raster missing") }
            XCTAssertEqual(dimensions, PixelDimensions(width: 100, height: 200))
            XCTAssertNotEqual(raster, data)
            XCTAssertEqual(NSBitmapImageRep(data: raster)?.pixelsWide, 100)
            XCTAssertEqual(NSBitmapImageRep(data: raster)?.pixelsHigh, 200)
            XCTAssertFalse(NSImage(data: raster)?.representations.contains(where: { $0 is NSPDFImageRep }) ?? true)
            disposable.dispose()
        }
    }

    func testBitmapBytesNeverEnterService() throws {
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: bitmap()).representation(using: .png, properties: [:]))
        let key = url(data)
        var output: [String: MarkdownResolvedImageSource]?
        let disposable = markdownPrepareDataImages(text([key]), limits: MarkdownSafetyLimits()).start(next: { output = $0 })
        defer { disposable.dispose() }
        guard case let .data(received, dimensions) = output?[key] else { return XCTFail("Bitmap missing") }
        XCTAssertEqual(received, data)
        XCTAssertEqual(dimensions, PixelDimensions(width: 100, height: 200))
        XCTAssertTrue(DocumentClient.shared.requests.isEmpty)
    }

    func testDuplicateURLsUseOneRequest() throws {
        let key = url(try pdf())
        var count = 0
        let disposable = markdownPrepareDataImages(text([key, key, key]), limits: MarkdownSafetyLimits()).start(next: { _ in count += 1 })
        defer { disposable.dispose() }
        XCTAssertEqual(DocumentClient.shared.requests.count, 1)
        DocumentClient.shared.requests[0].complete(DocumentPDFPage(image: try bitmap()))
        XCTAssertEqual(DocumentClient.shared.requests.count, 1)
        XCTAssertEqual(count, 1)
    }

    func testParserFailureLeavesPlaceholderAndContinuesWithOtherImages() throws {
        let first = url(try pdf())
        let second = url(Data("second document".utf8))
        var output: [String: MarkdownResolvedImageSource]?
        let disposable = markdownPrepareDataImages(text([first, second]), limits: MarkdownSafetyLimits()).start(next: { output = $0 })
        defer { disposable.dispose() }
        DocumentClient.shared.requests[0].complete(nil)
        XCTAssertEqual(DocumentClient.shared.requests.count, 2)
        XCTAssertNil(output)
        DocumentClient.shared.requests[1].complete(DocumentPDFPage(image: try bitmap()))
        guard case .unsupported = output?[first], case .data = output?[second] else { return XCTFail("Failure blocked unrelated image") }
    }

    func testCancellationSuppressesLateRasterAndUnsentRequests() throws {
        let first = url(try pdf())
        let second = url(Data("second document".utf8))
        var count = 0
        let disposable = markdownPrepareDataImages(text([first, second]), limits: MarkdownSafetyLimits()).start(next: { _ in count += 1 })
        let request = try XCTUnwrap(DocumentClient.shared.requests.first)
        disposable.dispose()
        XCTAssertTrue(request.cancelled)
        request.complete(DocumentPDFPage(image: try bitmap()))
        XCTAssertEqual(count, 0)
        XCTAssertEqual(DocumentClient.shared.requests.count, 1)
    }

    func testExcessiveUniqueDataImagesFailBeforeAnyServiceRequest() {
        let urls = (0 ... 100).map { url(Data("document-\($0)".utf8)) }
        var count = 0
        let disposable = markdownPrepareDataImages(text(urls), limits: MarkdownSafetyLimits()).start(next: { output in
            XCTAssertNil(output)
            count += 1
        })
        defer { disposable.dispose() }
        XCTAssertEqual(count, 1)
        XCTAssertTrue(DocumentClient.shared.requests.isEmpty)
    }

    func testOversizedRenderedPDFLeavesPlaceholder() throws {
        let key = url(try pdf())
        var output: [String: MarkdownResolvedImageSource]?
        let disposable = markdownPrepareDataImages(text([key]), limits: MarkdownSafetyLimits()).start(next: { output = $0 })
        defer { disposable.dispose() }
        DocumentClient.shared.requests[0].complete(DocumentPDFPage(image: try bitmap(width: 4001, height: 3000)))
        guard case .unsupported = output?[key] else { return XCTFail("Oversized raster retained") }
    }
}
