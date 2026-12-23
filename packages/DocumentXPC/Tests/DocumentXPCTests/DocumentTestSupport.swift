import XCTest
import AppKit
import IOSurface
import SQLite3
@testable import DocumentXPC
@testable import DocumentServer

open class FakeDocumentService: NSObject, DocumentServiceXPC {
    public weak var connection: NSXPCConnection?
    public var board: IOSurface?
    public var culprit = false
    public var sandboxed = true

    public func markCulpritAndInvalidate(mark: UInt32 = DocumentLimits.boardSlotCulprit) {
        culprit = true
        if let board { DocumentLimits.boardWord(board)?.value = mark }
        connection?.invalidate()
    }

    open func ping(reply: @escaping (Bool) -> Void) { reply(sandboxed) }
    open func attachBoard(_ board: IOSurface) { self.board = board }
    open func cancel(_ request: Int64) {}
    open func renderPDF(_ data: Data, request: Int64, page: Int32, width: Int32, height: Int32, surface: IOSurface, includeText: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    open func renderPDFNatural(_ data: Data, request: Int64, page: Int32, includeText: Bool, reply: @escaping (Data?, IOSurface?) -> Void) { reply(nil, nil) }
    open func importText(_ data: Data, request: Int64, format: Int32, reply: @escaping (Data?) -> Void) { reply(nil) }
    open func recognize(_ surface: IOSurface, request: Int64, mode: Int32, reportProgress: Bool, reply: @escaping (Data?) -> Void) { reply(nil) }
    open func parseNative(_ data: Data, request: Int64, kind: Int32, surface: IOSurface?, reply: @escaping (Data?) -> Void) { reply(nil) }
}

final class FakeXPCConnection: NSXPCConnection {
    let target: AnyObject
    private let onResume: (() -> Void)?, onInvalidate: (() -> Void)?, onProxy: (() -> Void)?

    init(_ target: AnyObject, onResume: (() -> Void)? = nil, onInvalidate: (() -> Void)? = nil, onProxy: (() -> Void)? = nil) {
        self.target = target; self.onResume = onResume; self.onInvalidate = onInvalidate; self.onProxy = onProxy
        super.init()
        if let service = target as? FakeDocumentService { service.connection = self; service.culprit = false }
    }

    override func resume() { onResume?() }
    override func invalidate() { onInvalidate?(); invalidationHandler?() }
    override func remoteObjectProxyWithErrorHandler(_ handler: @escaping (Error) -> Void) -> Any { onProxy?(); return target }
}

final class DocumentOpaqueAttachment: NSTextAttachment {
    private var wrapper: FileWrapper?
    let preview: DocumentImagePreview?

    init(_ value: DocumentTextAttachment) {
        preview = value.preview
        wrapper = FileWrapper(regularFileWithContents: value.data)
        wrapper?.filename = value.filename
        wrapper?.preferredFilename = value.filename
        super.init(data: nil, ofType: nil)
    }

    required init?(coder: NSCoder) { return nil }

    override var fileWrapper: FileWrapper? {
        get { wrapper }
        set { wrapper = newValue }
    }

    override var attachmentCell: NSTextAttachmentCellProtocol? {
        get { nil }
        set { }
    }
}

extension DocumentTextRun {
    var font: NSFont? {
        guard fontName != nil || fontSize != nil || bold || italic else { return nil }
        let size = CGFloat(fontSize ?? 12)
        var font = fontName.flatMap { NSFont(name: $0, size: size) } ?? NSFont.systemFont(ofSize: size)
        if bold { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }
}

extension DocumentAttributedText {
    func makeAttributedString() -> NSAttributedString? {
        func color(_ value: [Double]) -> NSColor { NSColor(deviceRed: value[0], green: value[1], blue: value[2], alpha: value[3]) }
        guard let runs = spans?.map({ part in
            let span = part.run
            var fields: [NSAttributedString.Key: Any] = [:]
            fields[.font] = span?.font
            fields[.underlineStyle] = span?.underline
            fields[.strikethroughStyle] = span?.strikethrough
            fields[.foregroundColor] = span?.foreground.map(color)
            fields[.backgroundColor] = span?.background.map(color)
            fields[.link] = span?.link
            fields[.attachment] = span?.attachment.map(DocumentOpaqueAttachment.init)
            if let alignment = span?.alignment.flatMap(NSTextAlignment.init(rawValue:)) {
                let paragraph = NSMutableParagraphStyle(); paragraph.alignment = alignment
                fields[.paragraphStyle] = paragraph
            }
            return NSAttributedString(string: part.text, attributes: fields)
        }) else { return nil }
        let result = NSMutableAttributedString()
        runs.forEach(result.append)
        return result
    }
}

@available(macOS 12.0, *)
extension DocumentMarkdownText {
    func makeAttributedString(baseURL: URL?) -> NSAttributedString? {
        guard isValid else { return nil }
        let result = NSMutableAttributedString(string: text)
        for run in runs {
            var attributes: [NSAttributedString.Key: Any] = [:]
            var intent: PresentationIntent?
            for component in run.components.reversed() {
                guard let kind = component.nativeKind else { return nil }
                intent = PresentationIntent(kind, identity: component.identity, parent: intent)
            }
            if let intent { attributes[NSAttributedString.Key("NSPresentationIntent")] = intent }
            if run.inline != 0 { attributes[NSAttributedString.Key("NSInlinePresentationIntent")] = InlinePresentationIntent(rawValue: run.inline) }
            if let link = run.link, let url = URL(string: link, relativeTo: baseURL) { attributes[.link] = url }
            if let image = run.image, let url = URL(string: image, relativeTo: baseURL) { attributes[NSAttributedString.Key("NSImageURL")] = url }
            if let alternate = run.alternate { attributes[NSAttributedString.Key("NSAlternateDescription")] = alternate }
            result.addAttributes(attributes, range: NSRange(location: run.location, length: run.length))
        }
        return result
    }
}

extension XCTestCase {
    var repoRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func makeTestClient(service: FakeDocumentService, poisonFile: URL? = nil, lossBudget: DocumentLossBudget? = nil, trace: ((DocumentClient.Stage, Int64?) -> Void)? = nil, recognition: FakeDocumentService? = nil, requiresBoard: Bool = false, onLaunch: (() -> Void)? = nil, onRecognitionLaunch: (() -> Void)? = nil, onResume: (() -> Void)? = nil, onInvalidate: (() -> Void)? = nil, onProxy: (() -> Void)? = nil) throws -> DocumentClient {
        #if DEBUG
        if requiresBoard { try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable") }
        #else
        try XCTSkipIf(DocumentLimits.makeBoard() == nil, "IOSurface allocation unavailable")
        #endif
        let recognitionFactory: (() -> NSXPCConnection)? = recognition.map { target in { onRecognitionLaunch?(); return FakeXPCConnection(target) } }
        let mainFactory: () -> NSXPCConnection = { onLaunch?(); return FakeXPCConnection(service, onResume: onResume, onInvalidate: onInvalidate, onProxy: onProxy) }
        let client = lossBudget.map { DocumentClient(poisonFile: poisonFile, lossBudget: $0, recognitionConnection: recognitionFactory, makeConnection: mainFactory) }
            ?? DocumentClient(poisonFile: poisonFile, trace: trace, recognitionConnection: recognitionFactory, makeConnection: mainFactory)
        #if DEBUG
        if !requiresBoard { client.requiresBoard = false; client.testCulpritMarker = { service.culprit } }
        #endif
        return client
    }

    #if DEBUG
    func makeDebugSession() throws -> DocumentSession {
        let session = DocumentSession(sandboxed: true)
        let marker = try XCTUnwrap(DocumentMarker(try XCTUnwrap(DocumentLimits.makeBoard())))
        marker.value = 0; session.testMarker = marker
        return session
    }
    #endif

    func makeTempPoisonFile(prefix: String = "document-test") throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("poison.bin")
    }

    func withExclusiveSQLiteLock(file: URL, mode: String = "IMMEDIATE", _ body: (_ release: () -> Void) throws -> Void) throws {
        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.appendingPathExtension("sqlite3").path, &database), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(database, "BEGIN \(mode)", nil, nil, nil), SQLITE_OK)
        var released = false
        let release = { guard !released else { return }; released = true; XCTAssertEqual(sqlite3_exec(database, "ROLLBACK", nil, nil, nil), SQLITE_OK) }
        defer { if !released { _ = sqlite3_exec(database, "ROLLBACK", nil, nil, nil) }; sqlite3_close(database) }
        try body(release)
    }

    func makeTestPDF(width: CGFloat = 24, height: CGFloat = 16, pages: Int = 1, draw: (CGContext, Int) -> Void = { _, _ in }) throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: width, height: height)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &bounds, nil))
        for page in 0 ..< pages { context.beginPDFPage(nil); draw(context, page); context.endPDFPage() }
        context.closePDF()
        return data as Data
    }

    func makeTestPDF(width: CGFloat = 24, height: CGFloat = 16, draw: (CGContext) -> Void) throws -> Data {
        try makeTestPDF(width: width, height: height, pages: 1) { context, _ in draw(context) }
    }

    func makeTestImage(width: Int = 8, height: Int = 8, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bgra: Bool = false, half: Bool = false, bytesPerRow: Int? = nil, draw: ((CGContext) -> Void)? = nil) throws -> CGImage {
        let info: UInt32 = half
            ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            : (bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: half ? 16 : 8, bytesPerRow: bytesPerRow ?? (width * (half ? 8 : 4)), space: space, bitmapInfo: info))
        if let draw { draw(context) } else { context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: width, height: height)) }
        return try XCTUnwrap(context.makeImage())
    }

    func activePixels(_ image: CGImage) throws -> Data {
        let source = try XCTUnwrap(image.dataProvider?.data) as Data
        let row = image.width * image.bitsPerPixel / 8
        var result = Data()
        for y in 0 ..< image.height { result.append(source[y * image.bytesPerRow ..< y * image.bytesPerRow + row]) }
        return result
    }

    func normalizeRGBA(_ image: CGImage, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) throws -> Data {
        try XCTUnwrap(DocumentPixelBytes.render(prefix: Data(), width: image.width, height: image.height, space: space, bitmapInfo: bitmapInfo) { context in
            context.setBlendMode(.copy); context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height)); return true
        })
    }

    @discardableResult
    func awaitCallback<T>(_ description: String = "callback", timeout: TimeInterval = 2, _ start: (@escaping (T) -> Void) -> Void) -> T {
        let done = expectation(description: description)
        var result: T!
        start { result = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return result
    }

    func awaitCallback(_ description: String = "callback", timeout: TimeInterval = 2, _ start: (@escaping () -> Void) -> Void) {
        let done = expectation(description: description)
        start { done.fulfill() }
        wait(for: [done], timeout: timeout)
    }
}

extension DocumentImageImport where Image == NSImage {
    convenience init(render: @escaping (Data, @escaping (NSImage?) -> Void) -> DocumentCancellation) {
        let types = Set(NSBitmapImageRep.imageUnfilteredFileTypes().map { $0.lowercased() })
        self.init(bitmap: Self.bitmap, isBitmapFile: { types.contains($0.pathExtension.lowercased()) }, render: render)
    }

    convenience init(faviconSize: CGSize, scale: CGFloat, allowSVG: Bool, client: DocumentClient) {
        self.init(faviconSize: faviconSize, scale: scale, allowSVG: allowSVG, client: client, bitmap: Self.bitmap) { value in
            value.makeImage().map { NSImage(cgImage: $0, size: value.size) }
        }
    }

    private static func bitmap(_ data: Data) -> NSImage? {
        NSBitmapImageRep(data: data).map { representation in
            let image = NSImage(size: representation.size)
            image.addRepresentation(representation)
            return image
        }
    }
}
