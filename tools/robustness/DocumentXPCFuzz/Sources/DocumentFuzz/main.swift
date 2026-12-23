import AppKit
import PDFKit
import DocumentMessages
import DocumentRecords
import FuzzDriver
import IsolatedBulk
import PlatformServices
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
    return result
}()

let replyKinds: [(DocumentRequest.Kind, IOSurface?)] = [
    (.warmUp(.pdf), nil), (.receivedPDF, nil), (.naturalPDF(page: 0, includeText: true), nil), (.text(.inlineMarkdown, nil), nil), (.native(.contact), nil),
    (.recognize(.text, reportsProgress: false), surfaces.first), (.liftSubject(nil), surfaces.first),
]

func target(_ pointer: UnsafePointer<UInt8>?, _ count: Int) -> Int32 {
    guard let pointer, count >= 1 else { return 0 }
    let buffer = UnsafeBufferPointer(start: pointer, count: count)
    let selector = Int(buffer[0]) % 23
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
        case 7: _ = DocumentNaturalWire.decode(payload)
        case 8:
            let (message, extra) = split(payload)
            for surface in [nil] + surfaces.map(Optional.some) {
                for operation in DocumentOperation.allCases {
                    let request = DocumentRequest(IsolatedMessage(message, attachments: IsolatedAttachments(ioSurfaces: [surface].compactMap { $0 })), as: operation.id)
                    _ = request?.message
                }
            }
            for (kind, surface) in replyKinds {
                let request = DocumentRequest(kind, data: extra, surface: surface)
                for picture in surfaces {
                    _ = DocumentReply.accepts(IsolatedMessage(message, attachments: IsolatedAttachments(ioSurfaces: [picture])), to: request)
                }
                _ = DocumentReply.accepts(IsolatedMessage(message), to: request)
            }
        case 9:
            let (metadata, _) = split(payload)
            for surface in surfaces { _ = DocumentReceivedPDFWire.decode(metadata: metadata, surface: surface) }
        case 10:
            let (metadata, _) = split(payload)
            for surface in surfaces { _ = DocumentSubjectWire.lifted(metadata, surface: surface) }
        case 11: _ = DocumentRecordWire.decodeRecognitions(payload)
        case 12: _ = DocumentParser.renderReceivedPDFSurface(data: payload)
        case 13: _ = DocumentParser.renderNaturalReply(data: payload, page: Int(payload.first ?? 0) % 4, includeText: true)
        case 14:
            let (head, body) = split(payload)
            let width = Double(max(1, Int(head.first ?? 32))), height = Double(max(1, Int(head.last ?? 32)))
            let input = DocumentFaviconInput(data: body, size: CGSize(width: width, height: height), scale: 1 + CGFloat(head.count % 2), allowSVG: head.count % 3 != 0)
            if input.isValid {
                _ = DocumentParser.renderFavicon(input)
                _ = DocumentParser.renderFavicon(input, imageSize: input.size)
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
            let kinds: [DocumentNativeKind] = [.contact, .phone, .favicon, .wallpaper, .sizedImage, .preparedSVG, .boundedImage]
            let (head, body) = split(payload)
            _ = DocumentNativeParser.parse(data: body, kind: kinds[Int(head.first ?? 0) % kinds.count], surface: nil)
        default:
            let (head, body) = split(payload)
            _ = DocumentParser.renderPDFNaturalImage(data: body, page: Int(head.first ?? 0) % 3)
        }
    }
    return 0
}

func prefixed(_ data: Data) -> Data { Data([UInt8(data.count & 255), UInt8(data.count >> 8 & 255)]) + data }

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
    let metadata = DocumentPDFMetadata(text: "seed text", pageCount: 2, pageSize: CGSize(width: 72, height: 72), renderedSize: CGSize(width: 4, height: 4), imageSize: CGSize(width: 72, height: 72))
    write(0, DocumentWire.encode(metadata), into: directory, name: "pdf-meta")
    let natural = DocumentNaturalWire.encode(metadata: metadata) { context in
        context.setFillColor(gray: 0.5, alpha: 0.5)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return true
    }
    write(7, natural, into: directory, name: "natural")
    if let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue), let image = context.makeImage() {
        if let parts = DocumentReceivedPDFWire.encodeSurface(metadata: metadata, image: image) {
            write(9, prefixed(parts.metadata), into: directory, name: "received-surface")
            write(8, prefixed(DocumentReply.picture(parts.metadata, surface: parts.surface).data), into: directory, name: "received-reply")
        }
    }
    write(10, DocumentWire.encode(DocumentSubject(width: 4, height: 4, rect: CGRect(x: 0, y: 0, width: 1, height: 1))).map(prefixed), into: directory, name: "subject")
    write(11, DocumentWire.encode([DocumentRecognition(kind: .qr, text: "a", topLeft: .zero, topRight: .zero, bottomLeft: .zero, bottomRight: .zero, boundingBox: .zero)]), into: directory, name: "recognition")
    let requests = [DocumentRequest(.warmUp([.pdf, .text])), DocumentRequest(.naturalPDF(page: 1, includeText: true), data: Data([1])), DocumentRequest(.native(.contact), data: Data([1])),
                    DocumentRequest(.text(.inlineMarkdown, .init(imageWithAlt: "{alt}", image: "{host}")), data: Data("md".utf8)), DocumentRequest(.recognize(.text, reportsProgress: true), surface: surfaces.first)]
    for request in requests { write(8, request.message.map { prefixed($0.data) }, into: directory, name: "request-\(request.operation)") }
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
