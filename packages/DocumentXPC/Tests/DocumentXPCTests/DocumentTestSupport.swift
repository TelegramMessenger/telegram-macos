import PlatformServices
import MacPixels
import XCTest
import AppKit
import BoundedMemory
import IOSurface
import PlatformRasterMac
import SQLite3
@testable import DocumentXPC
@testable import DocumentServer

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
        try XCTUnwrap(image.bytes(in: space, MacRasterLayout(bits: 8, info: bitmapInfo), limit: DocumentLimits.maximumPixelBytes))
    }

    func normalizeRGBA(_ image: PlatformImage, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), bitmapInfo: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) throws -> Data {
        try normalizeRGBA(XCTUnwrap(image.cgImage), space: space, bitmapInfo: bitmapInfo)
    }

    func bitmap(_ surface: IOSurface) throws -> CGContext {
        try XCTUnwrap(SurfaceBytes.context(surface, width: surface.width, height: surface.height, bytesPerRow: surface.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: (surface.pixelFormat == 0x42475241 ? MacRasterLayout.bgra : .rgba).info))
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
    convenience init(faviconSize: CGSize, scale: CGFloat, allowSVG: Bool, client: DocumentClient) {
        self.init(faviconSize: faviconSize, scale: scale, allowSVG: allowSVG, client: client) { value in
            (value.makeImage()?.cgImage).map { NSImage(cgImage: $0, size: value.size) }
        }
    }
}

@available(macOS 12.0, *)
extension DocumentMarkdownText.Component {
    var nativeKind: PresentationIntent.Kind? {
        switch block {
        case .paragraph: return .paragraph
        case let .header(level): return .header(level: level)
        case .orderedList: return .orderedList
        case .unorderedList: return .unorderedList
        case let .listItem(ordinal): return .listItem(ordinal: ordinal)
        case let .codeBlock(hint): return .codeBlock(languageHint: hint)
        case .blockQuote: return .blockQuote
        case .thematicBreak: return .thematicBreak
        case let .table(columns): return .table(columns: columns.map { .init(alignment: [.left: .left, .center: .center, .right: .right][$0]!) })
        case .tableHeaderRow: return .tableHeaderRow
        case let .tableRow(index): return .tableRow(rowIndex: index)
        case let .tableCell(index): return .tableCell(columnIndex: index)
        case nil: return nil
        }
    }
}

extension DocumentClient {
    @discardableResult
    func recognize(image: CGImage, mode: DocumentRecognitionMode, progress: ((Double) -> Void)? = nil, completion: @escaping ([DocumentRecognition]?) -> Void) -> DocumentCancellation {
        recognize(image: PlatformImage(image), mode: mode, progress: progress, completion: completion)
    }

    @discardableResult
    func liftSubject(image: CGImage, point: CGPoint?, completion: @escaping (DocumentLiftedSubject?) -> Void) -> DocumentCancellation {
        liftSubject(image: PlatformImage(image), point: point, completion: completion)
    }
}

extension DocumentImagePreview {
    init?(image: CGImage, size: CGSize) { self.init(image: PlatformImage(image), size: size) }
}

extension DocumentPDFPage {
    var image: CGImage { raster.cgImage! }
}

extension DocumentSurfaceImage {
    @available(macOS 10.15, *)
    static func makePixelBuffer(_ surface: DocumentSurface) -> CVPixelBuffer? {
        DocumentLimits.validSurface(surface) ? SurfaceBytes.recognitionPixelBuffer(surface) : nil
    }
}

extension DocumentPixelBytes {
    static func appendRows(of image: CGImage, rowBytes row: Int, to data: inout Data) -> Bool {
        appendRows(of: PlatformImage(image), rowBytes: row, to: &data)
    }
}

extension DocumentNaturalWire {
    static func encode(metadata: DocumentPDFMetadata, image: CGImage) -> Data? {
        encode(metadata: metadata, image: PlatformImage(image))
    }
}

extension DocumentReceivedPDFWire {
    static func encodeSurface(metadata: DocumentPDFMetadata, image: CGImage, rejected: () -> Void = {}) -> (metadata: Data, surface: DocumentSurface)? {
        encodeSurface(metadata: metadata, image: PlatformImage(image), rejected: rejected)
    }
}

@available(macOS 14.0, *)
extension DocumentSubjectLifting {
    static func lift(image: CGImage, point: CGPoint?, register: (([() -> Void]) -> Void)? = nil) -> Output?? {
        lift(image: PlatformImage(image), point: point, register: register)
    }
}

extension DocumentParser {
    static func receivedPDFSurface(metadata: DocumentPDFMetadata, image: CGImage, rejected: () -> Void = {}) -> (metadata: Data, surface: DocumentSurface)? {
        receivedPDFSurface(metadata: metadata, image: PlatformImage(image), rejected: rejected)
    }

    @available(macOS 10.15, *)
    static func recognize(image: CGImage, mode: DocumentRecognitionMode, runtime: DocumentRecognitionRuntime? = nil) -> [DocumentRecognition]? {
        recognize(image: PlatformImage(image), mode: mode, runtime: runtime)
    }
}
