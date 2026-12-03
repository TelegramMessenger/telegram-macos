
private let markdownSafetyLimits = MarkdownSafetyLimits()
private struct TelegramMediaWebpage {
    let images: [String: MarkdownResolvedImageSource]
}
struct TestResource { let id: String }
struct TestMedia { let resource = TestResource(id: "document") }
struct FileMediaReference { let media = TestMedia() }
enum EngineMediaResource { struct Id { init(_ value: String) {} } }
final class TestResources {
    let path: String
    init(path: String) { self.path = path }
    func completedResourceStoragePath(id: EngineMediaResource.Id) -> String? { path }
}
struct TestEngine { let resources: TestResources }
protocol AccountContextProtocol { var engine: TestEngine { get } }
final class TestContext: AccountContextProtocol {
    let engine: TestEngine
    init(path: String) { engine = TestEngine(resources: TestResources(path: path)) }
}
enum MediaBoxContent {
    static var onRead: (() -> Void)?
    static func read(path: String) -> Data? {
        onRead?()
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }
}
private struct MarkdownPreparedSource { let text: String }
private func markdownPassesPreflight(data: Data, limits: MarkdownSafetyLimits) -> Bool { data.count <= limits.maxFileSize }
private func markdownDecodedSourceText(_ data: Data) -> String? { String(data: data, encoding: .utf8) }
private func markdownPreparedSource(text: String, limits: MarkdownSafetyLimits) -> MarkdownPreparedSource { MarkdownPreparedSource(text: text) }
private func markdownWebpage(context: any AccountContextProtocol, file: FileMediaReference, fileURL: URL, attributedString: NSAttributedString, preparedSource: MarkdownPreparedSource, resolvedImages: [String: MarkdownResolvedImageSource]) -> TelegramMediaWebpage? {
    TelegramMediaWebpage(images: resolvedImages)
}

__WEBPAGE__

@available(macOS 12.0, *)
final class MarkdownWebpageTests: XCTestCase {
    override func setUp() {
        DocumentClient.shared.requests = []
        DocumentClient.fast.markdownRequests = []
        DocumentClient.fast.deferMarkdown = false
        MediaBoxContent.onRead = nil
    }

    override func tearDown() { MediaBoxContent.onRead = nil }

    func testReceivedPDFDataURLIsPreparedOffMainBeforePagePublication() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 40, height: 20)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        let url = "data:image/png;base64,\((data as Data).base64EncodedString())"
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".md")
        try "![](\(url))".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let read = expectation(description: "background file read")
        MediaBoxContent.onRead = {
            XCTAssertFalse(Thread.isMainThread)
            read.fulfill()
        }
        let published = expectation(description: "prepared page")
        let disposable = markdownWebpage(context: TestContext(path: file.path), file: FileMediaReference()).start(next: { result in
            XCTAssertFalse(Thread.isMainThread)
            guard case let .data(bytes, dimensions) = result?.webPage.images[url] else { return XCTFail("Prepared PDF missing") }
            XCTAssertNotEqual(bytes, data as Data)
            XCTAssertEqual(dimensions, PixelDimensions(width: 40, height: 20))
            published.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [read], timeout: 2)
        let deadline = Date().addingTimeInterval(2)
        while DocumentClient.shared.requests.isEmpty, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        let request = try XCTUnwrap(DocumentClient.shared.requests.first)
        XCTAssertFalse(request.createdOnMain)
        XCTAssertEqual(DocumentClient.fast.markdownRequests.count, 1)
        XCTAssertFalse(try XCTUnwrap(DocumentClient.fast.markdownRequests.first).createdOnMain)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
        DispatchQueue.global().async { request.complete(DocumentPDFPage(image: bitmap)) }
        wait(for: [published], timeout: 2)
    }

    func testMarkdownHelperFailurePublishesPlaceholderWithoutImageWork() throws {
        DocumentClient.fast.deferMarkdown = true
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".md")
        try "# received".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let done = expectation(description: "placeholder")
        let disposable = markdownWebpage(context: TestContext(path: file.path), file: FileMediaReference()).start(next: { XCTAssertNil($0) }, completed: { done.fulfill() })
        defer { disposable.dispose() }
        let deadline = Date().addingTimeInterval(2)
        while DocumentClient.fast.markdownRequests.isEmpty, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        let request = try XCTUnwrap(DocumentClient.fast.markdownRequests.first)
        DispatchQueue.global().async { request.complete(nil) }
        wait(for: [done], timeout: 2)
        XCTAssertTrue(DocumentClient.shared.requests.isEmpty)
    }

    func testDisposalCancelsMarkdownAndSuppressesLateNativeResult() throws {
        DocumentClient.fast.deferMarkdown = true
        let file = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".md")
        try "# received".write(to: file, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: file) }
        let late = expectation(description: "late page")
        late.isInverted = true
        let disposable = markdownWebpage(context: TestContext(path: file.path), file: FileMediaReference()).start(next: { _ in late.fulfill() })
        let deadline = Date().addingTimeInterval(2)
        while DocumentClient.fast.markdownRequests.isEmpty, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.001)) }
        let request = try XCTUnwrap(DocumentClient.fast.markdownRequests.first)
        disposable.dispose()
        XCTAssertTrue(request.cancelled)
        request.complete(MarkdownValue(data: request.data))
        wait(for: [late], timeout: 0.1)
    }

    func testUnreadableFileCompletesWithFallbackOffMain() {
        let finished = expectation(description: "fallback")
        let disposable = markdownWebpage(context: TestContext(path: "/missing/\(UUID().uuidString).md"), file: FileMediaReference()).start(next: { result in
            XCTAssertNil(result)
            XCTAssertFalse(Thread.isMainThread)
        }, completed: { finished.fulfill() })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 2)
        XCTAssertTrue(DocumentClient.shared.requests.isEmpty)
    }
}
