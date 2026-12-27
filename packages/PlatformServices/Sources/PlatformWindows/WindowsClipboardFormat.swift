import Foundation
import PlatformServices
import TelegramRust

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
    public static let maxImageDimension = 32_768
    public static let maxImagePixels = 16 << 20
    public static let maxPastedBitmapBytes = 2 * maxPayloadBytes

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
        guard width > 0, height > 0, width <= Int(UInt32.max), height <= Int(UInt32.max) else { return nil }
        let dims = UInt64(width) | (UInt64(height) << 32)
        var output = [UInt8](repeating: 0, count: 8)
        guard telegram_clipboard_bitmap_bytes(dims, [], 0, &output, output.count) == TELEGRAM_RUST_DONE else { return nil }
        var total: UInt64 = 0
        for index in 0 ..< 8 { total |= UInt64(output[index]) << (index * 8) }
        return Int(total)
    }

    public static func encodeDIB(width: Int, height: Int, premultipliedRGBA: Data) -> Data? {
        guard let byteCount = dibPixelByteCount(width: width, height: height), premultipliedRGBA.count == byteCount else { return nil }
        let dims = UInt64(width) | (UInt64(height) << 32)
        let input = Array(premultipliedRGBA)
        return telegram_clipboard_write_bitmap(dims, input, input.count).bytes.map(Data.init)
    }

    public static func decodeDIBToPNG(_ data: Data, maximumPixels: Int = maxImagePixels) -> Data? {
        guard data.count >= 40, data.count <= maxPastedBitmapBytes, maximumPixels > 0 else { return nil }
        let bytes = Array(data)
        let limit = UInt64(min(maximumPixels, maxImagePixels))
        var dims = [UInt8](repeating: 0, count: 8)
        guard telegram_clipboard_probe_bitmap(limit, bytes, bytes.count, &dims, dims.count) == TELEGRAM_RUST_DONE else { return nil }
        let width = Int(readUInt32LE(dims, at: 0))
        let height = Int(readUInt32LE(dims, at: 4))
        guard width > 0, height > 0, width <= maxImagePixels / height else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        guard telegram_clipboard_decode_bitmap(limit, bytes, bytes.count, &rgba, rgba.count) == TELEGRAM_RUST_DONE else { return nil }
        return PlatformPNG.encode(width: width, height: height, premultipliedRGBA: rgba)
    }

    static func isAllowedClipboardFilePath(_ path: String) -> Bool {
        path.utf8.count > 3 && !path.utf8.contains(127) && (WindowsFilePath.isLocalItem(path) || WindowsFilePath.isShareItem(path))
    }

    static func fileURL(from path: String) -> URL? {
        guard isAllowedClipboardFilePath(path) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)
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

    private static func appendUInt32LE(_ value: UInt32, to bytes: inout [UInt8]) {
        bytes.append(UInt8(value & 0xFF))
        bytes.append(UInt8((value >> 8) & 0xFF))
        bytes.append(UInt8((value >> 16) & 0xFF))
        bytes.append(UInt8((value >> 24) & 0xFF))
    }

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
