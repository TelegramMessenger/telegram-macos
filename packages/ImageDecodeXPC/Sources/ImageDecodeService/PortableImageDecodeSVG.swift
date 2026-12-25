import Foundation
import ImageDecodeCore
import ImageDecodeTransport
import PlatformServices
import Svg

enum PortableImageDecodeSVG {
    static func reply(to request: ImageDecodeRequest, workingSet: ImageDecodeWorkingSet) throws -> ImageDecodeReply? {
        guard request.source.count <= 16 * 1024 * 1024 else { return nil }
        let options = request.options
        let size = options.outputSize
        let width = Int(ceil(size.width * options.scale))
        let height = Int(ceil(size.height * options.scale))
        guard ImageDecodeLimits.validOutput(width: width, height: height) else { return nil }
        let parserBytes = ImageDecodeWorkingSet.svgParserBytes(inputBytes: request.source.count)
        let bytesPerPixel = options.preserveSourceColorSpace ? 8 : 4
        let ratio = min(1, Double(options.maxPixelSize) / Double(max(width, height)))
        let outputWidth = max(1, Int(ceil(Double(width) * ratio)))
        let outputHeight = max(1, Int(ceil(Double(height) * ratio)))
        let firstOutputResult = ImageDecodeLimits.bytesPerRow(width: outputWidth, bytesPerPixel: bytesPerPixel).multipliedReportingOverflow(by: outputHeight)
        let secondOutputResult = ImageDecodeLimits.bytesPerRow(width: outputHeight, bytesPerPixel: bytesPerPixel).multipliedReportingOverflow(by: outputWidth)
        guard ImageDecodeLimits.validOutput(width: outputWidth, height: outputHeight), !firstOutputResult.overflow, !secondOutputResult.overflow else { return nil }
        let firstOutput = firstOutputResult.partialValue, secondOutput = secondOutputResult.partialValue
        let outputBytes = max(firstOutput, secondOutput) * 2
        let (rasterBytes, rasterOverflow) = width.multipliedReportingOverflow(by: height * 8)
        let (reserved, reservedOverflow) = parserBytes.multipliedReportingOverflow(by: 2)
        let (withRaster, rasterSumOverflow) = reserved.addingReportingOverflow(rasterBytes)
        let (withOutput, outputSumOverflow) = withRaster.addingReportingOverflow(outputBytes)
        let (total, slotSumOverflow) = withOutput.addingReportingOverflow(options.slotBytes)
        guard !rasterOverflow, !reservedOverflow, !rasterSumOverflow, !outputSumOverflow, !slotSumOverflow else { return nil }
        try workingSet.reserve(total)
        SvgSetWorkingMemoryLimit(UInt(parserBytes))
        defer { SvgSetWorkingMemoryLimit(0) }

        switch options.format {
        case .svg:
            guard validSVGText(request.source) else { return nil }
            guard let image = createSvgImage(request.source, size, color(options.backgroundRGBA), color(options.foregroundRGBA), CGFloat(options.scale), options.opaque), !SvgWorkingMemoryLimitExceeded() else { return nil }
            return makeReply(image, originalWidth: width, originalHeight: height, options: options)
        case .svgPrepared:
            guard validatePreparedSvg(request.source, dimensions: ImageDecodeLimits.validSource) else { return nil }
            guard let image = createPreparedSvgImage(request.source, size, color(options.backgroundRGBA), CGFloat(options.scale)), !SvgWorkingMemoryLimitExceeded() else { return nil }
            return makeReply(image, originalWidth: width, originalHeight: height, options: options)
        case .svgSlots:
            guard validSVGText(request.source), let values = svgSlotsDataFromSVG(request.source, size), !SvgWorkingMemoryLimitExceeded(), let properties = ImageDecodeLimits.filteredProperties(values) else { return nil }
            var reply = ImageDecodeReply(width: width, height: height)
            reply.type = "public.svg-image"
            reply.properties = properties
            return reply
        default:
            return nil
        }
    }

    private static func makeReply(_ image: SvgImage, originalWidth: Int, originalHeight: Int, options: ImageDecodeOptions) -> ImageDecodeReply? {
        guard let maximum = ImageDecodeLimits.thumbnailMaximum(width: image.width, height: image.height, requested: options.maxPixelSize),
              ImageDecodeLimits.validOutput(width: image.width, height: image.height) else { return nil }
        let ratio = min(1, Double(maximum) / Double(max(image.width, image.height)))
        let targetWidth = max(1, Int(Double(image.width) * ratio))
        let targetHeight = max(1, Int(Double(image.height) * ratio))
        guard ImageDecodeLimits.validOutput(width: targetWidth, height: targetHeight) else { return nil }
        var pixels: [UInt8]
        if image.bytesPerRow == image.width * 4 {
            pixels = Array(image.pixels.prefix(image.height * image.bytesPerRow))
        } else {
            guard image.bytesPerRow >= image.width * 4, image.pixels.count >= image.height * image.bytesPerRow else { return nil }
            pixels = []
            pixels.reserveCapacity(image.width * image.height * 4)
            for row in 0 ..< image.height {
                let start = row * image.bytesPerRow
                pixels += image.pixels[start ..< start + image.width * 4]
            }
        }
        if targetWidth != image.width || targetHeight != image.height {
            let layout = PlatformPixelLayout(width: image.width, height: image.height, bytesPerRow: image.bytesPerRow, format: .bgra8, colorSpace: .sRGB)
            guard let source = PlatformImage(data: Data(image.pixels), layout: layout), let resized = source.resized(width: targetWidth, height: targetHeight), let rgba = resized.pixels?.premultipliedRGBA else { return nil }
            pixels = Array(rgba)
            for index in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(index, index + 2) }
        }
        var reply = ImageDecodeReply(width: originalWidth, height: originalHeight)
        reply.type = "public.svg-image"
        reply.pixelWidth = targetWidth
        reply.pixelHeight = targetHeight
        reply.rowBytes = targetWidth * 4
        if !options.probeOnly { reply.pixels = Data(pixels) }
        reply.opaque = stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }
        reply.namedColorSpace = options.preserveSourceColorSpace ? ImageDecodeNamedColorSpace.sRGB.rawValue : nil
        return reply
    }

    private static func color(_ values: [Double]?) -> SvgColor? {
        guard let values, values.count == 4, values.allSatisfy({ $0.isFinite && (0 ... 1).contains($0) }) else { return nil }
        return SvgColor(red: CGFloat(values[0]), green: CGFloat(values[1]), blue: CGFloat(values[2]), alpha: CGFloat(values[3]))
    }

    private static func validSVGText(_ data: Data) -> Bool {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8), !text.contains("<!ENTITY"), !text.contains("<!DOCTYPE") else { return false }
        let document = text.drop { $0 == "\u{feff}" || $0.isWhitespace }
        guard document.hasPrefix("<?xml") else { return true }
        guard let end = document.range(of: "?>") else { return false }
        let declaration = document[..<end.lowerBound]
        guard let encodingKey = declaration.range(of: "encoding") else { return true }
        let assignment = declaration[encodingKey.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard assignment.first == "=" else { return false }
        let quoted = assignment.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        guard let quote = quoted.first, quote == "\"" || quote == "'", let endQuote = quoted.dropFirst().firstIndex(of: quote) else { return false }
        let encoding = quoted[quoted.index(after: quoted.startIndex) ..< endQuote].lowercased()
        return ["utf-8", "utf8", "us-ascii", "ascii"].contains(encoding)
    }
}
