import Foundation
import ImageDecodeCore
import ImageDecodeTransport
#if os(Windows)
import BoundedInflate
import DocumentWindowsPDFNative
#elseif os(Linux)
import BoundedInflate
import DocumentIcons
import DocumentPDF
#endif

extension PortableImageDecodeService {
    #if os(Windows)
    static func pdf(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        guard !isCancelled(), let options = allowedPortableOptions(request, anyFrame: true) else { return nil }
        let type = "com.adobe.pdf", bytes = [UInt8](request.source), data = Data(bytes)
        try workingSet.reserve(ImageDecodeWorkingSet.parserBytes(inputBytes: bytes.count, type: type) + bytes.count * 3)
        guard let scan = ImageDecodePDFStreamScan(data) else { return nil }
        try workingSet.reserve(structuresOf: scan, in: data) { structure, limit in
            let encoded = ImageDecodePDFStreamScan.encodedBytes(structure, in: data)
            let output = BoundedInflate.decompress(bytes, in: structure.start ..< structure.start + encoded, format: .zlib, maximumOutputSize: limit, allowsTrailingBytes: true)
            return (output?.count ?? 0, encoded, output != nil)
        }
        guard !isCancelled(), let count = UInt32(exactly: bytes.count), let document = document_windows_pdf_open(bytes, count) else { return nil }
        defer { document_windows_pdf_close(document) }
        let pages = Int(document_windows_pdf_page_count(document)), page = Int32(options.frameIndex)
        var pageWidth = 0.0, pageHeight = 0.0
        guard ImageDecodeLimits.validFrame(options.frameIndex, count: pages),
              document_windows_pdf_page_size(document, page, &pageWidth, &pageHeight) != 0,
              pageWidth > 0, pageHeight > 0, pageWidth <= 65536, pageHeight <= 65536 else { return nil }
        let width = max(1, Int(pageWidth.rounded())), height = max(1, Int(pageHeight.rounded()))
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maxPixelSize) else { return nil }
        let reply = ImageDecodeReply.described(type: type, width: width, height: height, count: pages)
        if options.probeOnly { return reply }
        let (rasterWidth, rasterHeight) = ImageDecodeLimits.scaledSize(width: width, height: height, maximum: maximum)
        guard ImageDecodeLimits.validOutput(width: rasterWidth, height: rasterHeight), !isCancelled() else { return nil }
        let byteCount = rasterWidth * rasterHeight * 4
        try workingSet.reserve(byteCount * 4)
        var output = [UInt8](repeating: 0, count: byteCount)
        guard document_windows_pdf_render_bgra(document, page, Int32(rasterWidth), Int32(rasterHeight), &output, UInt32(byteCount)) != 0, !isCancelled() else { return nil }
        return reply.withPixels(Data(output), width: rasterWidth, height: rasterHeight, opaque: true, preserveSourceColorSpace: options.preserveSourceColorSpace)
    }
    #elseif os(Linux)
    static func pdf(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        guard !isCancelled(), let options = allowedPortableOptions(request, anyFrame: true) else { return nil }
        let type = "com.adobe.pdf", bytes = [UInt8](request.source), data = Data(bytes)
        try workingSet.reserve(ImageDecodeWorkingSet.parserBytes(inputBytes: bytes.count, type: type) + bytes.count * 3)
        guard let scan = ImageDecodePDFStreamScan(data) else { return nil }
        try workingSet.reserve(structuresOf: scan, in: data) { structure, limit in
            let encoded = ImageDecodePDFStreamScan.encodedBytes(structure, in: data)
            let output = BoundedInflate.decompress(bytes, in: structure.start ..< structure.start + encoded, format: .zlib, maximumOutputSize: limit, allowsTrailingBytes: true)
            return (output?.count ?? 0, encoded, output != nil)
        }
        // a stranger's file may ask for minutes of drawing: after five seconds the file icon stays
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        return try withoutActuallyEscaping(isCancelled) { isCancelled -> ImageDecodeReply? in
            let isStopped = { isCancelled() || ProcessInfo.processInfo.systemUptime > deadline }
            guard !isStopped(), let document = PDFDocument(data, isCancelled: isStopped, fonts: PortableFonts.fonts),
                  ImageDecodeLimits.validFrame(options.frameIndex, count: document.pageCount),
                  let size = document.size(ofPage: options.frameIndex),
                  size.width > 0, size.height > 0, size.width <= 65536, size.height <= 65536 else { return nil }
            let width = max(1, Int(size.width.rounded())), height = max(1, Int(size.height.rounded()))
            guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maxPixelSize) else { return nil }
            let reply = ImageDecodeReply.described(type: type, width: width, height: height, count: document.pageCount)
            if options.probeOnly { return reply }
            let (rasterWidth, rasterHeight) = ImageDecodeLimits.scaledSize(width: width, height: height, maximum: maximum)
            guard ImageDecodeLimits.validOutput(width: rasterWidth, height: rasterHeight), !isStopped() else { return nil }
            try workingSet.reserve(rasterWidth * rasterHeight * 16)
            guard let output = document.pixels(ofPage: options.frameIndex, width: rasterWidth, height: rasterHeight), !isStopped() else { return nil }
            return reply.withPixels(ImageDecodeReply.swapRedAndBlue(Data(output)), width: rasterWidth, height: rasterHeight, opaque: true, preserveSourceColorSpace: options.preserveSourceColorSpace)
        }
    }
    #endif
}
