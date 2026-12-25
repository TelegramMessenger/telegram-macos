import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import ImageDecodeValidation
#if os(Windows)
import BoundedInflate
import DocumentWindowsPDFNative
#endif

enum PortablePDFPicture {
    static func prepare() {
        #if os(Windows)
        document_windows_pdf_prepare()
        #endif
    }

    static func decode(_ request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet, isCancelled: () -> Bool) throws -> ImageDecodeReply? {
        #if os(Windows)
        let options = request.options
        guard !ImageDecodeImageIOPolicy.formatsRestricted,
              options.format == .automatic, !options.gifSession, !options.webPSession,
              !isCancelled(), !request.source.isEmpty,
              request.source.count <= ImageDecodeLimits.maximumInputBytes,
              let count = UInt32(exactly: request.source.count) else { return nil }
        let parserBytes = ImageDecodeWorkingSet.parserBytes(inputBytes: request.source.count, type: "com.adobe.pdf")
        try workingSet.reserve(parserBytes + request.source.count * 3)
        let bytes = [UInt8](request.source)
        try reserveStructures(in: request.source, bytes: bytes, workingSet: workingSet)
        guard !isCancelled(), let handle = document_windows_pdf_open(bytes, count) else { return nil }
        defer { document_windows_pdf_close(handle) }
        let pageCount = Int(document_windows_pdf_page_count(handle))
        guard ImageDecodeLimits.validFrame(options.frameIndex, count: pageCount) else { return nil }
        var pageWidth: Double = 0, pageHeight: Double = 0
        guard document_windows_pdf_page_size(handle, Int32(options.frameIndex), &pageWidth, &pageHeight) != 0,
              pageWidth.isFinite, pageHeight.isFinite,
              pageWidth > 0, pageHeight > 0,
              pageWidth <= 65536, pageHeight <= 65536 else { return nil }
        let width = max(1, Int(pageWidth.rounded()))
        let height = max(1, Int(pageHeight.rounded()))
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: width, height: height, requested: options.maxPixelSize) else { return nil }
        var reply = ImageDecodeReply(width: width, height: height)
        reply.type = "com.adobe.pdf"
        reply.count = pageCount
        reply.orientation = 1
        reply.properties = ["PixelWidth": NSNumber(value: width), "PixelHeight": NSNumber(value: height)]
        if options.probeOnly { return reply }
        guard !isCancelled() else { return nil }
        let ratio = min(1, Double(maximum) / Double(max(width, height)))
        let rasterWidth = max(1, Int(Double(width) * ratio))
        let rasterHeight = max(1, Int(Double(height) * ratio))
        guard rasterWidth <= maximum, rasterHeight <= maximum,
              ImageDecodeLimits.validOutput(width: rasterWidth, height: rasterHeight) else { return nil }
        let rowBytes = rasterWidth * 4
        let byteCount = rowBytes * rasterHeight
        guard let outputBytes = UInt32(exactly: byteCount) else { return nil }
        try workingSet.reserve(byteCount * 4)
        guard !isCancelled() else { return nil }
        var output = [UInt8](repeating: 0, count: byteCount)
        guard document_windows_pdf_render_bgra(handle, Int32(options.frameIndex), Int32(rasterWidth), Int32(rasterHeight), &output, outputBytes) != 0,
              !isCancelled() else { return nil }
        reply.pixelWidth = rasterWidth
        reply.pixelHeight = rasterHeight
        reply.rowBytes = rowBytes
        reply.pixels = Data(output)
        reply.opaque = true
        reply.namedColorSpace = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.sRGB.rawValue : nil
        return reply
        #else
        return nil
        #endif
    }

    #if os(Windows)
    private static func reserveStructures(in data: Data, bytes: [UInt8], workingSet: ImageDecodeWorkingSet) throws {
        guard let scan = ImageDecodePDFStreamScan(data) else { throw ImageDecodeWorkingSet.Failure.limit }
        var structureEnd = 0
        for structure in scan.structures {
            guard structure.start >= structureEnd else { throw ImageDecodeWorkingSet.Failure.limit }
            switch structure.filter {
            case .none: continue
            case .other: throw ImageDecodeWorkingSet.Failure.limit
            case .flate:
                let encoded = ImageDecodePDFStreamScan.encodedBytes(structure, in: data)
                let end = min(bytes.count, structure.start + encoded)
                let limit = min(BoundedInflate.maximumOutputSize, workingSet.remainingBytes / 256)
                guard limit >= 0,
                      structure.start < end,
                      let expanded = BoundedInflate.decompress(bytes, in: structure.start ..< end, format: .zlib, maximumOutputSize: limit, allowsTrailingBytes: true) else {
                    throw ImageDecodeWorkingSet.Failure.limit
                }
                if structure.length != nil { structureEnd = end }
                try workingSet.reserve(expanded.count * 256 + 4096)
            }
        }
    }
    #endif
}
