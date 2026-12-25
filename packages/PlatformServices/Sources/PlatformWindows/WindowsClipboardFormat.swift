import Foundation
import PlatformServices

public enum WindowsClipboardFormat: Hashable {
    case unicodeText
    case text
    case dropFiles
    case dib
    case dibV5
    case registered(String)

    public static let html = WindowsClipboardFormat.registered("HTML Format")
    public static let rtf = WindowsClipboardFormat.registered("Rich Text Format")
    public static let png = WindowsClipboardFormat.registered("PNG")
    public static let jpeg = WindowsClipboardFormat.registered("JFIF")
    public static let jpegMIME = WindowsClipboardFormat.registered("image/jpeg")
    public static let tiff = WindowsClipboardFormat.registered("image/tiff")
    public static let pdf = WindowsClipboardFormat.registered("Portable Document Format")
    public static let url = WindowsClipboardFormat.registered("UniformResourceLocatorW")
    public static let excludeFromMonitor = WindowsClipboardFormat.registered("ExcludeClipboardContentFromMonitorProcessing")
    public static let canIncludeInHistory = WindowsClipboardFormat.registered("CanIncludeInClipboardHistory")
    public static let canUploadToCloud = WindowsClipboardFormat.registered("CanUploadToCloudClipboard")
    public static let concealedMarker = WindowsClipboardFormat.registered(PlatformPasteboardType.concealed.rawValue)

    public static func validRegisteredName(_ name: String) -> Bool {
        !name.isEmpty && name.utf16.count <= 255 && !name.utf8.contains(where: { $0 < 32 || $0 == 127 })
    }

    public init?(pasteboardType: PlatformPasteboardType) {
        switch pasteboardType {
        case .string:
            self = .unicodeText
        case .html:
            self = .html
        case .rtf:
            self = .rtf
        case .png:
            self = .png
        case PlatformPasteboardType("public.jpeg"):
            self = .jpeg
        case .tiff:
            self = .tiff
        case .pdf:
            self = .pdf
        case .url:
            self = .url
        case .fileNames, .fileURL:
            self = .dropFiles
        case .concealed:
            self = .concealedMarker
        default:
            guard Self.validRegisteredName(pasteboardType.rawValue) else { return nil }
            self = .registered(pasteboardType.rawValue)
        }
    }

    public var pasteboardTypes: [PlatformPasteboardType] {
        switch self {
        case .unicodeText, .text:
            return [.string]
        case .dropFiles:
            return [.fileNames, .fileURL]
        case .dib, .dibV5:
            return [.png]
        case let .registered(name):
            switch self {
            case .html:
                return [.html]
            case .rtf:
                return [.rtf]
            case .png:
                return [.png]
            case .jpeg, .jpegMIME:
                return [PlatformPasteboardType("public.jpeg")]
            case .tiff:
                return [.tiff]
            case .pdf:
                return [.pdf]
            case .url:
                return [.url]
            case .concealedMarker, .excludeFromMonitor:
                return [.concealed]
            case .canIncludeInHistory, .canUploadToCloud:
                return []
            default:
                return Self.validRegisteredName(name) ? [PlatformPasteboardType(name)] : []
            }
        }
    }

    var isImageFormat: Bool {
        switch self {
        case .dib, .dibV5, .png, .jpeg, .jpegMIME, .tiff, .pdf:
            return true
        default:
            return false
        }
    }
}

public enum WindowsClipboardCodec {
    public static let maxPayloadBytes = 64 << 20
    public static let maxTextBytes = 16 << 20
    public static let maxFiles = 4_096
    public static let maxImageDimension = 8_192
    public static let maxImagePixels = 16 << 20
    private static let dibHeaderBytes = 40

    private static let htmlPrefix = Array("<html><body>\r\n<!--StartFragment-->".utf8)
    private static let htmlSuffix = Array("<!--EndFragment-->\r\n</body></html>".utf8)
    private static let fragmentStartToken = Array("<!--StartFragment-->".utf8)
    private static let fragmentEndToken = Array("<!--EndFragment-->".utf8)

    public static func encodeUnicodeText(_ text: String) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf16.count * 2 + 2)
        var units = text.utf16.makeIterator()
        var pendingCR = false
        func appendUnit(_ unit: UInt16) {
            bytes.append(UInt8(unit & 0xFF))
            bytes.append(UInt8(unit >> 8))
        }
        while let unit = units.next() {
            if unit == 0 {
                continue
            }
            if pendingCR {
                pendingCR = false
                if unit == 0x000A {
                    appendUnit(0x000D)
                    appendUnit(0x000A)
                    continue
                }
                appendUnit(0x000D)
                appendUnit(0x000A)
            }
            if unit == 0x000D {
                pendingCR = true
            } else if unit == 0x000A {
                appendUnit(0x000D)
                appendUnit(0x000A)
            } else {
                appendUnit(unit)
            }
        }
        if pendingCR {
            appendUnit(0x000D)
            appendUnit(0x000A)
        }
        appendUnit(0)
        return Data(bytes)
    }

    public static func decodeUnicodeText(_ data: Data) -> String? {
        guard data.count <= maxTextBytes else { return nil }
        let bytes = Array(data)
        var units: [UInt16] = []
        units.reserveCapacity(bytes.count / 2)
        var index = bytes.starts(with: [0xFF, 0xFE]) ? 2 : 0
        while index + 1 < bytes.count {
            let unit = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
            index += 2
            if unit == 0 { break }
            if unit == 0x000D {
                if index + 1 < bytes.count {
                    let next = UInt16(bytes[index]) | (UInt16(bytes[index + 1]) << 8)
                    if next == 0x000A {
                        index += 2
                    }
                }
                units.append(0x000A)
            } else {
                units.append(unit)
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    public static func decodeANSIText(_ data: Data) -> String? {
        guard data.count <= maxTextBytes else { return nil }
        let bytes = Array(data)
        let end = bytes.firstIndex(of: 0) ?? bytes.count
        guard var decoded = String(bytes: bytes[..<end], encoding: .utf8) else { return nil }
        if decoded.utf8.count == end, decoded.unicodeScalars.first == "\u{feff}" { decoded.unicodeScalars.removeFirst() }
        return decoded
            .replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
            .replacingOccurrences(of: "\r", with: "\n", options: .literal)
    }

    public static func encodeHTML(_ html: String) -> Data {
        let fragment = Array(html.utf8).filter { $0 != 0 }
        let headerSize = 105
        let startHTML = headerSize
        let startFragment = startHTML + htmlPrefix.count
        let endFragment = startFragment + fragment.count
        let endHTML = endFragment + htmlSuffix.count
        let header = "Version:0.9\r\n"
            + "StartHTML:\(tenDigits(startHTML))\r\n"
            + "EndHTML:\(tenDigits(endHTML))\r\n"
            + "StartFragment:\(tenDigits(startFragment))\r\n"
            + "EndFragment:\(tenDigits(endFragment))\r\n"
        var output = Array(header.utf8)
        output.reserveCapacity(endHTML)
        output.append(contentsOf: htmlPrefix)
        output.append(contentsOf: fragment)
        output.append(contentsOf: htmlSuffix)
        return Data(output)
    }

    public static func decodeHTML(_ data: Data) -> String? {
        guard !data.isEmpty, data.count <= maxTextBytes else { return nil }
        let bytes = Array(data)
        func trimmed(_ range: Range<Int>) -> ArraySlice<UInt8> {
            var slice = bytes[range]
            while slice.last == 0 { slice.removeLast() }
            return slice
        }
        let headerLimit = min(bytes.count, 4_096)
        let probe = String(decoding: bytes[..<headerLimit], as: UTF8.self)
        let hasVersion = probe.lowercased().hasPrefix("version:")
        guard hasVersion else {
            let html = trimmed(bytes.indices)
            return html.isEmpty ? nil : String(bytes: html, encoding: .utf8)
        }
        var startHTML: Int?
        var endHTML: Int?
        var startFragment: Int?
        var endFragment: Int?
        var offset = 0
        while offset < headerLimit {
            var lineEnd = offset
            while lineEnd < headerLimit && bytes[lineEnd] != 0x0A && bytes[lineEnd] != 0x0D {
                lineEnd += 1
            }
            if offset < lineEnd, bytes[offset] == 0x3C {
                break
            }
            if let line = String(bytes: bytes[offset..<lineEnd], encoding: .utf8),
               let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let rawValue = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if let value = Int(rawValue), value >= 0 {
                    switch key {
                    case "starthtml": startHTML = value
                    case "endhtml": endHTML = value
                    case "startfragment": startFragment = value
                    case "endfragment": endFragment = value
                    default: break
                    }
                }
            }
            offset = lineEnd
            while offset < headerLimit && (bytes[offset] == 0x0D || bytes[offset] == 0x0A) {
                offset += 1
            }
        }
        if let start = startFragment, let end = endFragment, start <= end, end <= bytes.count {
            return String(bytes: trimmed(start..<end), encoding: .utf8)
        }
        if let start = startHTML, let end = endHTML, start <= end, end <= bytes.count {
            let htmlSlice = Array(trimmed(start..<end))
            if let fragment = extractFragmentMarkers(from: htmlSlice) {
                return String(bytes: fragment, encoding: .utf8)
            }
            return String(bytes: htmlSlice, encoding: .utf8)
        }
        return nil
    }

    public static func encodeDropFiles(_ urls: [URL]) -> Data? {
        var paths: [String] = []
        var seen = Set<[UInt16]>()
        for url in urls {
            guard paths.count < maxFiles,
                  let path = WindowsFilePath.windowsPath(from: url),
                  isAllowedClipboardFilePath(path) else { continue }
            let key = Array(path.lowercased().utf16)
            if seen.insert(key).inserted {
                paths.append(path)
            }
        }
        guard !paths.isEmpty else { return nil }
        var bytes: [UInt8] = []
        appendUInt32LE(20, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(1, to: &bytes)
        for path in paths {
            for unit in path.utf16 {
                bytes.append(UInt8(unit & 0xFF))
                bytes.append(UInt8(unit >> 8))
            }
            bytes.append(0)
            bytes.append(0)
        }
        bytes.append(0)
        bytes.append(0)
        return Data(bytes)
    }

    public static func decodeDropFiles(_ data: Data) -> [String] {
        guard data.count >= 20, data.count <= maxPayloadBytes else { return [] }
        let bytes = Array(data)
        let offset = Int(readUInt32LE(bytes, at: 0))
        let isWide = readUInt32LE(bytes, at: 16) != 0
        guard offset >= 20, offset <= bytes.count else { return [] }
        var paths: [String] = []
        var seen = Set<[UInt16]>()
        var cursor = offset
        if isWide {
            while cursor + 1 < bytes.count && paths.count < maxFiles {
                var units: [UInt16] = []
                while cursor + 1 < bytes.count {
                    let unit = UInt16(bytes[cursor]) | (UInt16(bytes[cursor + 1]) << 8)
                    if unit == 0 { break }
                    units.append(unit)
                    cursor += 2
                }
                guard !units.isEmpty, cursor + 1 < bytes.count else { break }
                cursor += 2
                let raw = String(decoding: units, as: UTF16.self)
                appendValidatedPath(raw, to: &paths, seen: &seen)
            }
        } else {
            while cursor < bytes.count && paths.count < maxFiles {
                let start = cursor
                while cursor < bytes.count && bytes[cursor] != 0 {
                    cursor += 1
                }
                guard cursor > start, cursor < bytes.count else { break }
                if let raw = String(bytes: bytes[start..<cursor], encoding: .utf8) {
                    appendValidatedPath(raw, to: &paths, seen: &seen)
                }
                cursor += 1
            }
        }
        return paths
    }

    public static func validClipboardURL(_ raw: String) -> URL? {
        guard !raw.isEmpty, raw.utf16.count <= 8_192,
              !raw.utf8.contains(where: { $0 < 32 || $0 == 127 }),
              !raw.contains(where: \.isWhitespace),
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https", "tg":
            return url.host?.isEmpty == false ? url : nil
        case "mailto", "tel":
            return URLComponents(string: raw)?.percentEncodedPath.isEmpty == false ? url : nil
        default:
            return nil
        }
    }

    public static func encodeURL(_ url: URL) -> Data? {
        guard validClipboardURL(url.absoluteString) != nil else { return nil }
        return encodeUnicodeText(url.absoluteString)
    }

    public static func decodeURL(_ data: Data) -> URL? {
        guard let text = decodeUnicodeText(data) else { return nil }
        return validClipboardURL(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func dibPixelByteCount(width: Int, height: Int) -> Int? {
        guard width > 0, height > 0, width <= maxImageDimension, height <= maxImageDimension else { return nil }
        let pixels = width * height
        guard pixels <= maxImagePixels, pixels <= (maxPayloadBytes - dibHeaderBytes) / 4 else { return nil }
        return pixels * 4
    }

    public static func encodeDIB(width: Int, height: Int, premultipliedRGBA: Data) -> Data? {
        guard let byteCount = dibPixelByteCount(width: width, height: height), premultipliedRGBA.count == byteCount else { return nil }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(dibHeaderBytes)
        appendUInt32LE(UInt32(dibHeaderBytes), to: &bytes)
        appendUInt32LE(UInt32(width), to: &bytes)
        appendUInt32LE(UInt32(height), to: &bytes)
        appendUInt16LE(1, to: &bytes)
        appendUInt16LE(32, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(UInt32(byteCount), to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        appendUInt32LE(0, to: &bytes)
        let rowBytes = width * 4
        let pixelsPerBatch = 16_384
        let rowsPerBatch = min(height, max(1, pixelsPerBatch / width))
        var block = [UInt8](repeating: 0, count: rowsPerBatch * rowBytes)
        var dib = Data(capacity: bytes.count + byteCount)
        dib.append(contentsOf: bytes)
        for end in stride(from: height, to: 0, by: -rowsPerBatch) {
            let first = max(0, end - rowsPerBatch)
            let start = premultipliedRGBA.startIndex + first * rowBytes
            let source = Array(premultipliedRGBA[start ..< start + (end - first) * rowBytes])
            var output = 0
            for row in stride(from: source.count - rowBytes, through: 0, by: -rowBytes) {
                for offset in stride(from: row, to: row + rowBytes, by: 4) {
                    let alpha = Int(source[offset + 3])
                    block[output] = unpremultiply(Int(source[offset + 2]), alpha: alpha)
                    block[output + 1] = unpremultiply(Int(source[offset + 1]), alpha: alpha)
                    block[output + 2] = unpremultiply(Int(source[offset]), alpha: alpha)
                    block[output + 3] = UInt8(alpha)
                    output += 4
                }
            }
            dib.append(contentsOf: block.prefix(output))
        }
        return dib
    }

    public static func decodeDIBToPNG(_ data: Data, maximumPixels: Int = maxImagePixels) -> Data? {
        guard data.count >= 40, data.count <= maxPayloadBytes else { return nil }
        let bytes = Array(data)
        let headerSize = Int(readUInt32LE(bytes, at: 0))
        guard [40, 52, 56, 108, 124].contains(headerSize), headerSize <= bytes.count else { return nil }
        let rawWidth = readInt32LE(bytes, at: 4)
        let rawHeight = readInt32LE(bytes, at: 8)
        guard rawWidth > 0, rawHeight != 0, rawHeight != Int32.min else { return nil }
        let width = Int(rawWidth)
        let topDown = rawHeight < 0
        let height = topDown ? -Int(rawHeight) : Int(rawHeight)
        guard width <= maxImageDimension, height <= maxImageDimension else { return nil }
        let pixelCount = width.multipliedReportingOverflow(by: height)
        guard !pixelCount.overflow, pixelCount.partialValue <= maxImagePixels else { return nil }
        let planes = readUInt16LE(bytes, at: 12)
        let bitCount = readUInt16LE(bytes, at: 14)
        let compression = readUInt32LE(bytes, at: 16)
        let colorsUsed = readUInt32LE(bytes, at: 32)
        guard planes == 1, bitCount == 24 || bitCount == 32 else { return nil }
        let alphaBitfields = compression == 6 && headerSize == 40
        guard compression == 0 || ((compression == 3 || alphaBitfields) && bitCount == 32) else { return nil }

        var pixelOffset = headerSize
        var redMask: UInt32 = 0x00FF_0000
        var greenMask: UInt32 = 0x0000_FF00
        var blueMask: UInt32 = 0x0000_00FF
        var alphaMask: UInt32 = 0
        if compression != 0 {
            if headerSize == 40 {
                pixelOffset += alphaBitfields ? 16 : 12
                guard pixelOffset <= bytes.count else { return nil }
            }
            redMask = readUInt32LE(bytes, at: 40)
            greenMask = readUInt32LE(bytes, at: 44)
            blueMask = readUInt32LE(bytes, at: 48)
            if pixelOffset >= 56 {
                alphaMask = readUInt32LE(bytes, at: 52)
                if alphaBitfields && alphaMask == 0 { return nil }
            }
            guard redMask != 0, greenMask != 0, blueMask != 0,
                  (redMask & greenMask) == 0, (redMask & blueMask) == 0, (greenMask & blueMask) == 0,
                  (alphaMask & (redMask | greenMask | blueMask)) == 0 else { return nil }
            if alphaMask != 0, ChannelMask(mask: alphaMask) == nil {
                return nil
            }
        } else if headerSize >= 56 && bitCount == 32 {
            let candidate = readUInt32LE(bytes, at: 52)
            if candidate != 0, (candidate & 0x00FF_FFFF) == 0, ChannelMask(mask: candidate) != nil {
                alphaMask = candidate
            }
        }
        if colorsUsed > 0 {
            guard colorsUsed <= 256 else { return nil }
            pixelOffset += Int(colorsUsed) * 4
        }

        let bitsPerRow = width.multipliedReportingOverflow(by: Int(bitCount))
        guard !bitsPerRow.overflow else { return nil }
        let strideBytes = ((bitsPerRow.partialValue + 31) / 32) * 4
        let totalBytes = strideBytes.multipliedReportingOverflow(by: height)
        guard !totalBytes.overflow, pixelOffset <= bytes.count, totalBytes.partialValue <= bytes.count - pixelOffset else {
            return nil
        }

        let redChannel = ChannelMask(mask: redMask)
        let greenChannel = ChannelMask(mask: greenMask)
        let blueChannel = ChannelMask(mask: blueMask)
        let alphaChannel = alphaMask != 0 ? ChannelMask(mask: alphaMask) : nil
        guard redChannel != nil, greenChannel != nil, blueChannel != nil else { return nil }

        var hasNonZeroAlpha = false
        if bitCount == 32 && compression == 0 && alphaChannel == nil {
            for row in 0..<height {
                let rowStart = pixelOffset + row * strideBytes
                for column in 0..<width {
                    if bytes[rowStart + column * 4 + 3] != 0 {
                        hasNonZeroAlpha = true
                        break
                    }
                }
                if hasNonZeroAlpha { break }
            }
        }

        var rgba = [UInt8](repeating: 0, count: pixelCount.partialValue * 4)
        for dstRow in 0..<height {
            let srcRow = topDown ? dstRow : (height - 1 - dstRow)
            let srcRowStart = pixelOffset + srcRow * strideBytes
            let dstRowStart = dstRow * width * 4
            if bitCount == 24 {
                for column in 0..<width {
                    let src = srcRowStart + column * 3
                    let dst = dstRowStart + column * 4
                    rgba[dst] = bytes[src + 2]
                    rgba[dst + 1] = bytes[src + 1]
                    rgba[dst + 2] = bytes[src]
                    rgba[dst + 3] = 255
                }
            } else if compression == 0 && alphaChannel == nil {
                for column in 0..<width {
                    let src = srcRowStart + column * 4
                    let dst = dstRowStart + column * 4
                    let alpha = hasNonZeroAlpha ? bytes[src + 3] : 255
                    rgba[dst] = premultiply(bytes[src + 2], alpha: alpha)
                    rgba[dst + 1] = premultiply(bytes[src + 1], alpha: alpha)
                    rgba[dst + 2] = premultiply(bytes[src], alpha: alpha)
                    rgba[dst + 3] = alpha
                }
            } else {
                let rc = redChannel!
                let gc = greenChannel!
                let bc = blueChannel!
                for column in 0..<width {
                    let word = readUInt32LE(bytes, at: srcRowStart + column * 4)
                    let dst = dstRowStart + column * 4
                    let alpha = alphaChannel?.extract(from: word) ?? 255
                    rgba[dst] = premultiply(rc.extract(from: word), alpha: alpha)
                    rgba[dst + 1] = premultiply(gc.extract(from: word), alpha: alpha)
                    rgba[dst + 2] = premultiply(bc.extract(from: word), alpha: alpha)
                    rgba[dst + 3] = alpha
                }
            }
        }
        var size = (width: width, height: height)
        while size.width * size.height > maximumPixels, min(size.width, size.height) > 1 {
            rgba = halved(rgba, width: size.width, height: size.height)
            size = (size.width / 2, size.height / 2)
        }
        return PlatformPNG.encode(width: size.width, height: size.height, premultipliedRGBA: rgba)
    }

    private static func halved(_ rgba: [UInt8], width: Int, height: Int) -> [UInt8] {
        let below = width * 4
        var result: [UInt8] = []
        result.reserveCapacity(rgba.count / 4)
        for row in 0 ..< height / 2 {
            for column in 0 ..< width / 2 {
                let corner = row * 2 * below + column * 8
                for index in corner ..< corner + 4 {
                    let sum = Int(rgba[index]) + Int(rgba[index + 4]) + Int(rgba[index + below]) + Int(rgba[index + below + 4])
                    result.append(UInt8((sum + 2) / 4))
                }
            }
        }
        return result
    }

    static func isAllowedClipboardFilePath(_ path: String) -> Bool {
        path.utf8.count > 3 && !path.utf8.contains(127) && (WindowsFilePath.isLocalItem(path) || WindowsFilePath.isShareItem(path))
    }

    static func fileURL(from path: String) -> URL? {
        guard isAllowedClipboardFilePath(path) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)
    }

    private struct ChannelMask {
        let mask: UInt32
        let shift: Int
        let maxValue: UInt32

        init?(mask: UInt32) {
            guard mask != 0 else { return nil }
            let trailing = mask.trailingZeroBitCount
            let shifted = mask >> trailing
            guard shifted != 0, (shifted & (shifted + 1)) == 0 else { return nil }
            self.mask = mask
            self.shift = trailing
            self.maxValue = shifted
        }

        func extract(from word: UInt32) -> UInt8 {
            let value = (word & mask) >> shift
            if maxValue == 255 {
                return UInt8(value)
            }
            return UInt8((UInt64(value) * 255 + UInt64(maxValue) / 2) / UInt64(maxValue))
        }
    }

    private static func appendValidatedPath(_ raw: String, to paths: inout [String], seen: inout Set<[UInt16]>) {
        guard let normalized = WindowsFilePath.normalizeReturnedPath(raw),
              isAllowedClipboardFilePath(normalized) else { return }
        let key = Array(normalized.lowercased().utf16)
        if seen.insert(key).inserted {
            paths.append(normalized)
        }
    }

    private static func extractFragmentMarkers(from bytes: [UInt8]) -> [UInt8]? {
        guard let start = findSubsequence(fragmentStartToken, in: bytes, from: 0) else { return nil }
        let contentStart = start + fragmentStartToken.count
        guard let end = findSubsequence(fragmentEndToken, in: bytes, from: contentStart) else { return nil }
        return Array(bytes[contentStart..<end])
    }

    private static func findSubsequence(_ needle: [UInt8], in haystack: [UInt8], from start: Int) -> Int? {
        guard !needle.isEmpty, start >= 0, haystack.count >= start + needle.count else { return nil }
        let limit = haystack.count - needle.count
        var index = start
        while index <= limit {
            var matched = true
            for offset in 0..<needle.count where haystack[index + offset] != needle[offset] {
                matched = false
                break
            }
            if matched { return index }
            index += 1
        }
        return nil
    }

    private static func tenDigits(_ value: Int) -> String {
        let raw = String(max(0, value))
        if raw.count >= 10 { return raw }
        return String(repeating: "0", count: 10 - raw.count) + raw
    }

    private static func premultiply(_ channel: UInt8, alpha: UInt8) -> UInt8 {
        if alpha == 255 { return channel }
        if alpha == 0 { return 0 }
        return UInt8((Int(channel) * Int(alpha) + 127) / 255)
    }

    private static func unpremultiply(_ channel: Int, alpha: Int) -> UInt8 {
        if alpha == 0 { return 0 }
        if alpha == 255 { return UInt8(channel) }
        return UInt8(min(255, (channel * 255 + alpha / 2) / alpha))
    }

    private static func appendUInt16LE(_ value: UInt16, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8(value >> 8))
    }

    private static func appendUInt32LE(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 24) & 0xFF))
    }

    private static func readUInt16LE(_ bytes: [UInt8], at offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func readInt32LE(_ bytes: [UInt8], at offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32LE(bytes, at: offset))
    }
}
