import AppKit
import DocumentMessages
import DocumentPreviewCore
import FuzzDriver
import PDFKit
@testable import DocumentXPC
@testable import DocumentServer

func integer(_ data: UnsafeBufferPointer<UInt8>, _ offset: Int) -> Int {
    guard offset + 2 <= data.count else { return 0 }
    return Int(data[offset]) | Int(data[offset + 1]) << 8
}

func split(_ payload: Data) -> (Data, Data) {
    guard payload.count >= 2 else { return (payload, Data()) }
    let length = Int(payload[payload.startIndex]) | Int(payload[payload.startIndex + 1]) << 8
    let rest = payload.dropFirst(2)
    let cut = min(length, rest.count)
    return (Data(rest.prefix(cut)), Data(rest.dropFirst(cut)))
}

let surfaces: [IOSurface] = {
    var result: [IOSurface] = []
    for (width, height) in [(4, 4), (16, 8), (64, 64), (100, 50)] {
        if let surface = DocumentLimits.makeSurface(width: width, height: height) { result.append(surface) }
    }
    if let buffer = DocumentReceivedPDFWire.makeBuffer() { result.append(buffer) }
    return result
}()

let previews = DocumentPreviewProviders.native(runtime: nil)

func target(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> Int32 {
    guard let pointer, count >= 1 else { return 0 }
    let buffer = UnsafeBufferPointer(start: pointer, count: count)
    let selector = Int(buffer[0]) % 25
    let payload = Data(buffer.dropFirst())
    autoreleasepool {
        switch selector {
        case 0: _ = DocumentWire.decode(DocumentPDFMetadata.self, data: payload)
        case 1: _ = DocumentWire.decode(DocumentAttributedText.self, data: payload)
        case 2: _ = DocumentWire.decode(DocumentMarkdownText.self, data: payload)
        case 3: _ = DocumentWire.decode(DocumentFaviconInput.self, data: payload)
        case 4: _ = DocumentWire.decode(DocumentImagePreview.self, data: payload)
        case 5: _ = DocumentWire.decode(DocumentWallpaperInput.self, data: payload)
        case 6: _ = DocumentWire.decode(DocumentWallpaperResult.self, data: payload)
        case 7: _ = DocumentNaturalWire.decode(payload); _ = DocumentNaturalFrame.diagnostic(payload)
        case 8:
            let (metadata, pixels) = split(payload)
            _ = DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels as NSData)
            _ = DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: metadata, pixels: pixels as NSData)
        case 9:
            let (metadata, _) = split(payload)
            for surface in surfaces {
                _ = DocumentReceivedPDFWire.decode(metadata: metadata, surface: surface)
                _ = DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: metadata, surface: surface)
            }
        case 10:
            let (metadata, pixels) = split(payload)
            if let mappedPixels = DocumentMappedData(snapshot: pixels as CFData) {
                var offset = UInt32(truncatingIfNeeded: mappedPixels.offset + Int(metadata.first ?? 0) % 3).littleEndian
                var header = Data([68, 79, 67, 82, 65, 83, 84, 2])
                withUnsafeBytes(of: &offset) { header.append(contentsOf: $0) }
                let body = metadata.dropFirst(min(1, metadata.count))
                _ = DocumentReceivedPDFWire.decode(metadata: header + body, pixels: mappedPixels.data)
                _ = DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: header + body, pixels: mappedPixels.data)
            }
        case 11:
            _ = DocumentReceivedPDFWire.decode(payload)
            _ = DocumentReceivedPDFWire.hasDisplayProfileMismatch(payload)
        case 12: _ = DocumentParser.renderReceivedPDFPreviewReply(data: payload)
        case 13:
            if let request = DocumentPageRequest(data: payload, page: Int(payload.first ?? 0) % 4, includeText: true) { _ = previews.render(request) }
        case 14:
            let (head, body) = split(payload)
            let width = Double(max(1, Int(head.first ?? 32))), height = Double(max(1, Int(head.last ?? 32)))
            let input = DocumentFaviconInput(data: body, size: CGSize(width: width, height: height), scale: 1 + CGFloat(head.count % 2), allowSVG: head.count % 3 != 0)
            for kind in [DocumentVectorRequest.Kind.favicon, .sizedImage, .boundedImage] {
                if let request = DocumentVectorRequest(kind: kind, input: input) { _ = previews.render(request) }
            }
        case 15: _ = DocumentParser.importText(data: payload, format: .rtf)
        case 16: _ = DocumentParser.importText(data: payload, format: .rtfd)
        case 17: _ = DocumentParser.importMarkdown(data: payload)
        case 18:
            let (head, body) = split(payload)
            let side = Double(max(1, Int(head.first ?? 32)))
            let input = DocumentWallpaperInput(data: body, size: CGSize(width: side, height: side), pattern: nil, render: head.count % 2 == 0)
            if input.isValid { _ = DocumentParser.wallpaperSVG(input) }
        case 19: _ = DocumentNativeParser.parseContact(payload)
        case 20:
            _ = DocumentNativeParser.parsePassportText(String(decoding: payload, as: UTF8.self))
            _ = DocumentNativeParser.formatPhone(String(decoding: payload.prefix(256), as: UTF8.self))
        case 21:
            let kinds: [Int32] = [1, 3, 4, 5, 6, 7]
            let (head, body) = split(payload)
            _ = DocumentNativeParser.parse(data: body, kind: kinds[Int(head.first ?? 0) % kinds.count], surface: nil)
        case 22:
            let (head, body) = split(payload)
            let page = Int(head.first ?? 0) % 3
            let width = Int(head.last ?? 8) % 256 + 1
            if let surface = DocumentLimits.makeSurface(width: width, height: width) {
                _ = DocumentParser.renderPDF(data: body, page: page, width: width, height: width, surface: surface)
            }
            if let request = DocumentPageRequest(data: body, page: page, includeText: true) { _ = previews.render(request) }
        case 24:
            _ = DocumentPreviewRequest.decode(payload)
            _ = DocumentSubjectFrame.decode(payload)
        default:
            _ = DocumentParser.renderReceivedPDFPreviewParts(data: payload)
            _ = DocumentParser.renderReceivedPDFMappedPreviewParts(data: payload)
            _ = DocumentParser.renderReceivedPDFSurface(data: payload)
        }
    }
    return 0
}

func write(_ selector: UInt8, _ payload: Data?, into directory: String, name: String) {
    guard let payload else { return }
    FileManager.default.createFile(atPath: directory + "/" + name, contents: Data([selector]) + payload)
}

func makeSeeds(_ directory: String) {
    try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let pdfData = NSMutableData()
    if let consumer = CGDataConsumer(data: pdfData) {
        var box = CGRect(x: 0, y: 0, width: 72, height: 72)
        if let context = CGContext(consumer: consumer, mediaBox: &box, nil) {
            for page in 0 ..< 2 {
                context.beginPDFPage(nil)
                context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: 10, y: 10, width: 30 + page * 10, height: 30))
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10)]
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Seed \(page)", attributes: attributes))
                context.textPosition = CGPoint(x: 5, y: 55)
                CTLineDraw(line, context)
                context.endPDFPage()
            }
            context.closePDF()
        }
    }
    let pdf = pdfData as Data
    write(12, pdf, into: directory, name: "pdf-preview")
    write(13, pdf, into: directory, name: "pdf-natural")
    write(22, Data([0, 0, 0, 32]) + pdf, into: directory, name: "pdf-render")
    write(23, pdf, into: directory, name: "pdf-parts")
    write(24, DocumentPageRequest(data: pdf, page: 1, includeText: true).flatMap { DocumentPreviewRequest.page($0).encode() }, into: directory, name: "page-request")
    let metadata = DocumentPDFMetadata(text: "seed text", pageCount: 2, pageSize: CGSize(width: 72, height: 72), renderedSize: CGSize(width: 4, height: 4), imageSize: CGSize(width: 72, height: 72))
    write(0, DocumentWire.encode(metadata), into: directory, name: "pdf-meta")
    let natural = DocumentNaturalWire.encode(metadata: metadata) { context in
        context.setFillColor(gray: 0.5, alpha: 0.5)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return true
    }
    write(7, natural, into: directory, name: "natural")
    if let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let image = context.makeImage() {
        if let encoded = DocumentReceivedPDFWire.encode(metadata: metadata, image: image) {
            write(7, encoded, into: directory, name: "received")
            write(11, encoded, into: directory, name: "received-raw")
        }
        if let parts = DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: image) {
            let meta = parts.metadata
            let prefix = Data([UInt8(meta.count & 255), UInt8(meta.count >> 8)])
            write(8, prefix + meta + (parts.pixels as Data), into: directory, name: "received-parts")
            write(9, prefix + meta, into: directory, name: "received-surface")
            write(10, prefix + meta + (parts.pixels as Data), into: directory, name: "received-mapped")
        }
    }
    write(1, DocumentWire.encode(DocumentAttributedText(text: "hello world", runs: [DocumentTextRun(location: 0, length: 5, bold: true, italic: false)])), into: directory, name: "text")
    let markdownRun = DocumentMarkdownText.Run(location: 0, length: 5, components: [.init(identity: 1, kind: 1, value: 2), .init(identity: 2, kind: 8, columns: [0, 1])], inline: 1, link: "https://example.com", image: nil, alternate: nil)
    write(2, DocumentWire.encode(DocumentMarkdownText(text: "hello world", runs: [markdownRun])), into: directory, name: "markdown")
    let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==") ?? Data()
    write(3, DocumentWire.encode(DocumentFaviconInput(data: png, size: CGSize(width: 16, height: 16), scale: 1, allowSVG: true)), into: directory, name: "favicon-input")
    let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"16\" height=\"16\"><rect width=\"16\" height=\"16\" fill=\"red\"/><path d=\"M0 0L16 16\" stroke=\"blue\"/></svg>".utf8)
    write(14, Data([16, 16]) + Data([0, 0]) + svg, into: directory, name: "favicon-svg")
    write(14, Data([16, 16]) + Data([0, 0]) + png, into: directory, name: "favicon-png")
    write(18, Data([0, 0, 64, 64]) + svg, into: directory, name: "wallpaper-svg")
    let preview = DocumentImagePreview(data: Data(repeating: 9, count: 16), width: 2, height: 2, size: CGSize(width: 2, height: 2))
    write(4, DocumentWire.encode(preview), into: directory, name: "preview")
    write(6, DocumentWire.encode(DocumentWallpaperResult(image: preview, metadata: nil)), into: directory, name: "wallpaper-result")
    write(5, DocumentWire.encode(DocumentWallpaperInput(data: svg, size: CGSize(width: 16, height: 16), pattern: preview, render: true)), into: directory, name: "wallpaper-input")
    write(15, Data("{\\rtf1\\ansi{\\fonttbl\\f0\\fswiss Helvetica;}\\f0\\b Hello\\b0 world \\i italic\\i0\\par}".utf8), into: directory, name: "rtf")
    write(16, Data("{\\rtf1\\ansi Hello \\par}".utf8), into: directory, name: "rtfd")
    write(17, Data("# Title\n\nSome *emphasis* and `code` [link](https://x.y)\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n- item\n- item2\n".utf8), into: directory, name: "md")
    write(19, Data("BEGIN:VCARD\nVERSION:3.0\nFN:Test Person\nN:Person;Test;;;\nTEL;TYPE=CELL:+15551234567\nEMAIL:a@b.com\nEND:VCARD\n".utf8), into: directory, name: "vcard")
    write(20, Data("P<UTOERIKSSON<<ANNA<MARIA<<<<<<<<<<<<<<<<<<<\nL898902C36UTO7408122F1204159ZE184226B<<<<<10".utf8), into: directory, name: "mrz")
    write(21, Data([0, 0]) + Data("+1 (555) 123-4567".utf8), into: directory, name: "phone-native")
}

let arguments = CommandLine.arguments
if let index = arguments.firstIndex(of: "--make-seeds"), index + 1 < arguments.count {
    makeSeeds(arguments[index + 1])
    exit(0)
}

var cArguments: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) } + [nil]
exit(FuzzMain(Int32(arguments.count), &cArguments, { pointer, count in target(pointer, count) }))
