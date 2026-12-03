import AppKit
import CoreText
import PDFKit
import ImageIO
import OCR
@testable import DocumentXPC
@testable import DocumentServer

struct BenchmarkError: Error, CustomStringConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var description: String { message }
}

func required<T>(_ value: T?, _ label: String) throws -> T {
    guard let value else { throw BenchmarkError(label) }
    return value
}

func measure<T>(_ action: () throws -> T) rethrows -> (UInt64, T) {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try action()
    return (max(1, DispatchTime.now().uptimeNanoseconds - start), result)
}

func percentile(_ values: [UInt64], _ fraction: Double) -> Double {
    let sorted = values.sorted()
    if fraction == 0.5 {
        return (Double(sorted[(sorted.count - 1) / 2]) + Double(sorted[sorted.count / 2])) / 2
    }
    return Double(sorted[max(0, Int(ceil(Double(sorted.count) * fraction)) - 1)])
}

func benchmark<T, U>(name: String, baseline: () throws -> T, isolated: () throws -> U, equivalent: (T, U) throws -> Bool) throws -> [String: Any] {
    let coldBaseline = try autoreleasepool { try measure(baseline) }
    let coldIsolated = try autoreleasepool { try measure(isolated) }
    guard try equivalent(coldBaseline.1, coldIsolated.1) else { throw BenchmarkError(name + " cold parity") }
    for _ in 0 ..< 3 {
        try autoreleasepool {
            guard try equivalent(baseline(), isolated()) else { throw BenchmarkError(name + " warmup parity") }
        }
    }
    var baselineTimes: [UInt64] = []
    var isolatedTimes: [UInt64] = []
    for index in 0 ..< 30 {
        try autoreleasepool {
            let left: (UInt64, T)
            let right: (UInt64, U)
            if index % 2 == 0 {
                left = try measure(baseline)
                right = try measure(isolated)
            } else {
                right = try measure(isolated)
                left = try measure(baseline)
            }
            guard try equivalent(left.1, right.1) else { throw BenchmarkError(name + " sample \(index) parity") }
            baselineTimes.append(left.0)
            isolatedTimes.append(right.0)
        }
    }
    let statistics: [(String, Double, Double)] = [
        ("cold", Double(coldBaseline.0), Double(coldIsolated.0)),
        ("median", percentile(baselineTimes, 0.5), percentile(isolatedTimes, 0.5)),
        ("p95", percentile(baselineTimes, 0.95), percentile(isolatedTimes, 0.95))
    ]
    return [
        "case": name,
        "samples": 30,
        "parity": true,
        "baseline_ns": baselineTimes,
        "isolated_ns": isolatedTimes,
        "statistics": statistics.map { statistic, baseline, isolated in
            ["statistic": statistic, "baseline_ns": baseline, "isolated_ns": isolated, "ratio": isolated / baseline, "within_1_10": isolated / baseline <= 1.1] as [String: Any]
        }
    ]
}

func makePDF(size: CGSize) throws -> Data {
    let data = NSMutableData()
    var page = CGRect(origin: .zero, size: size)
    let consumer = try required(CGDataConsumer(data: data), "PDF consumer")
    let context = try required(CGContext(consumer: consumer, mediaBox: &page, nil), "PDF context")
    context.beginPDFPage(nil)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(page)
    for index in 0 ..< 16 {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Document isolation \(index): Telegram 2026", attributes: [.font: NSFont.systemFont(ofSize: 16)]))
        context.textPosition = CGPoint(x: 20, y: 375 - index * 22)
        CTLineDraw(line, context)
    }
    context.endPDFPage()
    context.closePDF()
    return data as Data
}

struct Pixels: Equatable {
    let width: Int
    let height: Int
    let data: Data
}

func pixels(_ image: CGImage) throws -> Pixels {
    let context = try required(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), "pixel context")
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    return Pixels(width: image.width, height: image.height, data: Data(bytes: try required(context.data, "pixel data"), count: context.bytesPerRow * context.height))
}

func originalThumbnail(_ data: Data) throws -> CGImage {
    let image = try required(originalPDF(data), "original thumbnail")
    var rect = CGRect(origin: .zero, size: image.size)
    return try required(image.cgImage(forProposedRect: &rect, context: nil, hints: nil), "original thumbnail pixels")
}

func isolatedThumbnail(_ data: Data) throws -> CGImage {
    let context = try required(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), "thumbnail context")
    let metadata = try required(DocumentParser.renderPDF(data: data, page: 0, width: 300, height: 200, context: context, includeText: false), "isolated thumbnail")
    let wire = try required(DocumentWire.encode(metadata), "thumbnail wire")
    let decoded = try required(DocumentWire.decode(DocumentPDFMetadata.self, data: wire), "thumbnail metadata")
    guard decoded.isValid else { throw BenchmarkError("thumbnail validation") }
    return try required(context.makeImage()?.cropping(to: CGRect(origin: .zero, size: decoded.renderedSize)), "isolated thumbnail pixels")
}

func isolatedNatural(_ data: Data) throws -> CGImage {
    let parsed = try required(DocumentParser.renderPDFNaturalImage(data: data, page: 0, includeText: false), "isolated natural")
    let wire = try required(DocumentWire.encode(parsed.0), "natural wire")
    let decoded = try required(DocumentWire.decode(DocumentPDFMetadata.self, data: wire), "natural metadata")
    guard decoded.isValid else { throw BenchmarkError("natural validation") }
    return parsed.1
}

func signature(_ value: NSAttributedString) -> String {
    var parts = [value.string]
    for index in 0 ..< value.length {
        let attributes = value.attributes(at: index, effectiveRange: nil)
        let font = attributes[.font] as? NSFont
        let traits = font?.fontDescriptor.symbolicTraits ?? []
        let link = (attributes[.link] as? URL)?.absoluteString ?? (attributes[.link] as? String) ?? ""
        parts.append("\(traits.contains(.bold)):\(traits.contains(.italic)):\(traits.contains(.monoSpace)):\(link)")
    }
    return parts.joined(separator: "\n")
}

func isolatedRTF(_ data: Data) throws -> NSAttributedString {
    let parsed = try required(DocumentParser.importText(data: data, format: .rtf), "RTF parse")
    let wire = try required(DocumentWire.encode(parsed), "RTF wire")
    let decoded = try required(DocumentWire.decode(DocumentAttributedText.self, data: wire), "RTF decode")
    return try required(decoded.makeAttributedString(), "RTF reconstruction")
}

func run() throws {
    _ = NSApplication.shared
    let landscape = try makePDF(size: CGSize(width: 600, height: 400))
    let portrait = try makePDF(size: CGSize(width: 400, height: 600))
    var cases: [[String: Any]] = []
    for (name, data) in [("pdf-thumbnail", landscape), ("pdf-portrait-thumbnail", portrait)] {
        cases.append(try benchmark(name: name, baseline: { try originalThumbnail(data) }, isolated: { try isolatedThumbnail(data) }, equivalent: { try pixels($0) == pixels($1) }))
    }
    let naturalFile = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("natural-fixture.pdf")
    try portrait.write(to: naturalFile)
    cases.append(try benchmark(name: "pdf-natural-file", baseline: { try required(originalNaturalFile(naturalFile.path), "original natural file") }, isolated: {
        let size = try naturalFile.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size > 0, size <= DocumentLimits.maximumInputBytes else { throw BenchmarkError("natural file bounds") }
        let data = try Data(contentsOf: naturalFile, options: .mappedIfSafe)
        guard NSBitmapImageRep(data: data) == nil else { throw BenchmarkError("unexpected bitmap fixture") }
        return try isolatedNatural(data)
    }, equivalent: { try pixels($0) == pixels($1) }))
    cases.append(try benchmark(name: "favicon-pdf-local", baseline: { try required(originalPDFFavicon(portrait), "original favicon") }, isolated: {
        guard NSBitmapImageRep(data: portrait) == nil else { throw BenchmarkError("unexpected favicon bitmap") }
        let input = DocumentFaviconInput(data: portrait, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: false)
        let encoded = try required(DocumentWire.encode(input), "favicon input wire")
        let reply = try required(DocumentNativeParser.parse(data: encoded, kind: DocumentNativeKind.favicon.rawValue, surface: nil), "favicon parse")
        let preview = try required(DocumentWire.decode(DocumentImagePreview.self, data: reply), "favicon pixels wire")
        return try required(preview.makeImage(), "favicon raster")
    }, equivalent: { try pixels($0) == pixels($1) }))
    let rtf = Data(#"{\rtf1\ansi\deff0 {\fonttbl {\f0 Helvetica;}}\f0\fs24 Telegram \b bold\b0 \i italic\i0\par https://telegram.org}"#.utf8)
    cases.append(try benchmark(name: "rtf-small", baseline: { try required(originalRichText(rtf), "original RTF") }, isolated: { try isolatedRTF(rtf) }, equivalent: { signature($0) == signature($1) }))
    if #available(macOS 12.0, *) {
        let markdown = Data("# Received document 🦆\n\n**bold** and *italic* [relative](sibling.md)\n\n> quoted\n\n3. first\n4. second\n\n| Left | Right |\n|:--|--:|\n| a | b |\n\n```swift\nlet value = 1\n```\n".utf8)
        let base = naturalFile.deletingLastPathComponent()
        cases.append(try benchmark(name: "markdown-import-local", baseline: { originalMarkdown(markdown, baseURL: base) }, isolated: {
            let parsed = try required(DocumentParser.importMarkdown(data: markdown), "Markdown parse")
            let wire = try required(DocumentWire.encode(parsed), "Markdown encode")
            let decoded = try required(DocumentWire.decode(DocumentMarkdownText.self, data: wire), "Markdown decode")
            return decoded.makeAttributedString(baseURL: base)
        }, equivalent: { markdownSignature($0) != nil && markdownSignature($0) == markdownSignature($1) }))
    }
    let attachment = NSTextAttachment()
    attachment.fileWrapper = FileWrapper(regularFileWithContents: portrait)
    attachment.fileWrapper?.preferredFilename = "image.png"
    let rich = NSMutableAttributedString(string: "Image caption ")
    rich.append(NSAttributedString(attachment: attachment))
    let rtfd = try rich.data(from: NSRange(location: 0, length: rich.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtfd])
    cases.append(try benchmark(name: "rtfd-disguised-pdf-preview-local", baseline: { attachmentImage(originalRichText(rtfd), bitmapOnly: false) }, isolated: {
        let parsed = try required(DocumentParser.importText(data: rtfd, format: .rtfd), "RTFD parse")
        let wire = try required(DocumentWire.encode(parsed), "RTFD encode")
        let decoded = try required(DocumentWire.decode(DocumentAttributedText.self, data: wire), "RTFD decode")
        return attachmentImage(decoded.makeAttributedString(), bitmapOnly: true)
    }, equivalent: { try pixels(required($0, "original attachment")) == pixels(required($1, "isolated attachment")) }))
    let fixtures = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("fixtures")
    let passportSource = try required(CGImageSourceCreateWithURL(fixtures.appendingPathComponent("passport-specimen.png") as CFURL, nil), "passport fixture")
    let passportImage = try required(CGImageSourceCreateImageAtIndex(passportSource, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary), "passport pixels")
    let passportModel = try Data(contentsOf: fixtures.appendingPathComponent("ocr_nn.bin"))
    func passportSignature(_ value: DocumentPassport) -> String {
        "\(value.documentType):\(value.issuingCountry):\(value.firstName):\(value.lastName):\(value.documentNumber):\(value.nationality):\(value.birthDate.timeIntervalSince1970):\(value.gender):\(value.expiryDate.timeIntervalSince1970)"
    }
    cases.append(try benchmark(name: "passport-local", baseline: {
        try required(originalPassport(passportImage, model: passportModel), "original passport")
    }, isolated: {
        let text = try required(recognizeMRZ(passportImage, nil, passportModel), "passport OCR")
        let parsed = DocumentNativeParser.parsePassportText(text)
        let wire = try required(DocumentWire.encode(DocumentPassportResult(passport: parsed)), "passport wire")
        let decoded = try required(DocumentWire.decode(DocumentPassportResult.self, data: wire), "passport reply")
        guard decoded.isValid else { throw BenchmarkError("passport validation") }
        return try required(decoded.passport, "passport reconstruction")
    }, equivalent: { original, isolated in
        let baseline = DocumentPassport(documentType: original.documentType ?? "", issuingCountry: original.issuingCountry ?? "", firstName: original.firstName ?? "", lastName: original.lastName ?? "", documentNumber: original.documentNumber ?? "", nationality: original.nationality ?? "", birthDate: try required(original.birthDate, "original birth date"), gender: original.gender ?? "", expiryDate: try required(original.expiryDate, "original expiry date"))
        return baseline.isValid && isolated.isValid && baseline.documentNumber == "999999999" && passportSignature(baseline) == passportSignature(isolated)
    }))
    let result: [String: Any] = [
        "baseline_revision": "8c4109ea0",
        "optimization": "-O; Swift release package built with -enable-testing for internal parser entry points",
        "scope": "Unsigned local lower-bound diagnostic. Both implementations run in this process. Excludes XPC startup/IPC, admission queues, poison identities and persistence, sandbox enforcement, IOSurface allocation/transport and natural-image IOSurface pixel copy. Includes favicon bitmap probe, request/reply wire, helper parse and raster reconstruction; thumbnail CGContext allocation/copy/crop, PDF metadata encoding/decoding/validation, full RTF bounded plain structure encoding/decoding/reconstruction, Markdown scalar transport/reconstruction, image-labelled PDF attachment normalization and bitmap preparation, and native passport OCR/MRZ plus wire validation and civil-date reconstruction. Passport image decode, model reads and field comparison are outside both timings. Cold samples share process-wide framework initialization and baseline runs first, so they are diagnostic only. This is not the signed performance gate.",
        "measurement": "Same-run 30 alternating pairs after 3 warmups, cold samples separately; pixel and consumed-text-trait parity validated outside timed intervals. Already-read bytes for thumbnail/RTF and natural PDF file creation are outside timing. Natural PDF file reads are inside both timings; the current path also includes its bitmap probe and file-size bound. The original natural path is pinned passport NSImage(contentsOfFile:path), since named pasteboard writes are unavailable in this unsigned tool sandbox.",
        "os": ProcessInfo.processInfo.operatingSystemVersionString,
        "cases": cases
    ]
    let json = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
    try json.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    print(String(decoding: json, as: UTF8.self))
}

do {
    try run()
} catch {
    fputs("DocsPreviewBenchmark failed: \(error)\n", stderr)
    exit(1)
}
