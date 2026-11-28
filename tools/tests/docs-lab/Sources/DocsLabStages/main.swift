import AppKit
import CoreText
import DocumentServer
import DocumentXPC
import IOSurface

struct StageFailure: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

func makeFixture() throws -> Data {
    let result = NSMutableData()
    guard let consumer = CGDataConsumer(data: result as CFMutableData) else { throw StageFailure("PDF consumer") }
    var bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
    guard let context = CGContext(consumer: consumer, mediaBox: &bounds, nil) else { throw StageFailure("PDF context") }
    context.beginPDFPage(nil)
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(bounds)
    for index in 0 ..< 16 {
        let text = NSAttributedString(string: "Document isolation \(index): Telegram 2026", attributes: [.font: NSFont.systemFont(ofSize: 16)])
        context.textPosition = CGPoint(x: 20, y: 375 - index * 22)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
    }
    context.endPDFPage()
    context.closePDF()
    return result as Data
}

func pixels(_ image: CGImage) -> Data? {
    var bytes = Data(count: image.width * image.height * 4)
    let success = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
    return success ? bytes : nil
}

func matching(_ expected: CGImage?, _ actual: CGImage?) -> Bool {
    guard let expected, let actual, expected.width == actual.width, expected.height == actual.height, let lhs = pixels(expected), let rhs = pixels(actual) else { return false }
    return lhs == rhs
}

func rasterFormat(width: Int, height: Int, bytesPerRow: Int, bitmapInfo: UInt32, bitsPerComponent: Int, bitsPerPixel: Int, space: CGColorSpace?) -> [String: Any] {
    [
        "width": width,
        "height": height,
        "bytes_per_row": bytesPerRow,
        "bitmap_info": bitmapInfo,
        "bits_per_component": bitsPerComponent,
        "bits_per_pixel": bitsPerPixel,
        "color_space": (space?.name as String?) ?? "unnamed",
        "color_space_device_rgb": space == CGColorSpaceCreateDeviceRGB(),
        "color_space_description": space.map { String(describing: $0) } ?? "missing",
        "color_space_model": space?.model.rawValue ?? -1,
    ]
}

func rasterFormats(_ native: CGImage) -> [String: Any] {
    let source = rasterFormat(width: native.width, height: native.height, bytesPerRow: native.bytesPerRow, bitmapInfo: native.bitmapInfo.rawValue, bitsPerComponent: native.bitsPerComponent, bitsPerPixel: native.bitsPerPixel, space: native.colorSpace)
    guard let target = CGContext(data: nil, width: native.width, height: native.height, bitsPerComponent: 8, bytesPerRow: native.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
        return ["native_source": source, "binary_target_available": false, "raw_copy_eligible": false]
    }
    let targetFormat = rasterFormat(width: target.width, height: target.height, bytesPerRow: target.bytesPerRow, bitmapInfo: target.bitmapInfo.rawValue, bitsPerComponent: target.bitsPerComponent, bitsPerPixel: target.bitsPerPixel, space: target.colorSpace)
    let provider = native.dataProvider?.data
    let providerBytes = provider.map(CFDataGetLength) ?? 0
    let eligible = native.colorSpace == target.colorSpace && native.bitmapInfo.rawValue == target.bitmapInfo.rawValue && native.bitsPerComponent == 8 && native.bitsPerPixel == 32 && native.bytesPerRow >= native.width * 4 && providerBytes >= native.bytesPerRow * native.height && provider.map({ CFDataGetBytePtr($0) != nil }) == true
    return ["native_source": source, "binary_target": targetFormat, "binary_target_available": true, "provider_bytes": providerBytes, "raw_copy_eligible": eligible]
}

func measure(_ action: () -> CGImage?) -> (UInt64, CGImage?) {
    let start = DispatchTime.now().uptimeNanoseconds
    let image = action()
    return (max(1, DispatchTime.now().uptimeNanoseconds - start), image)
}

func run(output: URL) throws {
    let data = try makeFixture()
    var reusableSurface: IOSurface?
    let receivedBuffer = DocumentReceivedPDFWire.makeBuffer()
    let operations: [(String, () -> CGImage?)] = [
        ("native_import", { NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }),
        ("binary_render_decode", {
            guard let reply = DocumentParser.renderNaturalReply(data: data, page: 0, includeText: false) else { return nil }
            return DocumentNaturalWire.decode(reply)?.image
        }),
        ("received_native_render_decode", {
            guard let reply = DocumentParser.renderReceivedPDFPreviewReply(data: data) else { return nil }
            return DocumentNaturalWire.decode(reply)?.image
        }),
        ("received_parts_render_decode", {
            guard let (metadata, pixels) = DocumentParser.renderReceivedPDFPreviewParts(data: data) else { return nil }
            return DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels)?.image
        }),
        ("mapped_received_render_decode", {
            guard let parts = DocumentParser.renderReceivedPDFMappedPreviewParts(data: data) else { return nil }
            return DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels)?.image
        }),
        ("buffered_received_render_decode", {
            guard let receivedBuffer, let parts = DocumentParser.renderReceivedPDFBufferedPreviewParts(data: data, buffer: receivedBuffer), parts.pixels == nil else { return nil }
            return DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: receivedBuffer)?.image
        }),
        ("current_received_surface_render_decode", {
            guard let (metadata, surface) = DocumentParser.renderReceivedPDFSurface(data: data) else { return nil }
            return DocumentReceivedPDFWire.decode(metadata: metadata, surface: surface)?.image
        }),
        ("reused_received_surface_render_decode", {
            guard let (metadata, surface) = DocumentParser.renderReceivedPDFSurface(data: data, reusing: reusableSurface) else { return nil }
            reusableSurface = surface
            return DocumentReceivedPDFWire.decode(metadata: metadata, surface: surface)?.image
        }),
        ("surface_render_decode", {
            guard let (_, surface) = DocumentParser.renderPDFNatural(data: data, page: 0, includeText: false) else { return nil }
            return DocumentLimits.image(surface, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        })
    ]
    var samples = [String: [UInt64]]()
    var firstMeasured = [String: UInt64]()
    var parity = [String: Bool]()
    var unavailable = [String: Int]()
    let expected = operations[0].1()
    guard expected != nil else { throw StageFailure("native fixture raster") }
    for (name, operation) in operations {
        let result = autoreleasepool { measure(operation) }
        firstMeasured[name] = result.0
        parity[name] = result.1.map { matching(expected, $0) } ?? false
        if result.1 == nil { unavailable[name, default: 0] += 1 }
    }
    for index in 0 ..< 33 {
        let order = index % 2 == 0 ? Array(operations.indices) : Array(operations.indices.reversed())
        for operationIndex in order {
            let (name, operation) = operations[operationIndex]
            let result = autoreleasepool { measure(operation) }
            if let image = result.1 {
                parity[name] = matching(expected, image) && (parity[name] ?? true)
                if index >= 3 { samples[name, default: []].append(result.0) }
            } else {
                unavailable[name, default: 0] += 1
                parity[name] = false
            }
        }
    }
    let report: [String: Any] = [
        "diagnostic_only": true,
        "excludes_xpc_and_startup": true,
        "measurement": "Separate post-acceptance process; 30 alternating warm samples per operation after three warmups. The native reference raster is created before first_measured_ns; these measurements are not cold starts. Native import is NSImage(data:) followed by cgImage rasterization, a CPU lower bound rather than the acceptance pasteboard baseline. buffered_received_render_decode measures the production preallocated buffer copy and native reconstruction, excluding one-time allocation/mapping and the cross-process lease acknowledgement; it is unavailable when IOSurface allocation is denied. mapped_received_render_decode measures the production whole-page VM snapshot with bounded pixel-offset metadata and reconstruction; received_parts_render_decode measures the older split metadata/NSData compatibility parser and reconstruction; current_received_surface_render_decode measures the compatible production received-PDF IOSurface parser and reconstruction with fresh output allocation; reused_received_surface_render_decode measures the same parser and reconstruction with an idle surface reused after its prior image is released; received_native_render_decode measures the older combined Data reply. Binary and IOSurface timings include parser, output allocation when required and app reconstruction. Exact native raster parity runs outside timing. Raster format metadata is collected after all timed samples. No acceptance metric or budget reads these results. Unavailable IOSurface allocation is reported explicitly.",
        "first_measured_ns": firstMeasured,
        "samples_ns": samples,
        "parity": parity,
        "unavailable_calls": unavailable,
        "fixture_bytes": data.count,
        "fixture_pixels": [expected!.width, expected!.height],
        "raster_formats": rasterFormats(expected!),
        "os": ProcessInfo.processInfo.operatingSystemVersionString
    ]
    let encoded = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    try encoded.write(to: output.appendingPathComponent("stages.json"), options: .atomic)
    print(String(decoding: encoded, as: UTF8.self))
}

guard CommandLine.arguments.count == 2 else { fputs("Usage: DocsLabStages OUTPUT_DIRECTORY\n", stderr); exit(2) }
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
_ = NSApplication.shared
DispatchQueue.global(qos: .userInitiated).async {
    do {
        try run(output: output)
        exit(0)
    } catch {
        fputs("Docs stage diagnostic failed: \(error)\n", stderr)
        exit(1)
    }
}
RunLoop.main.run()
