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
        return telegram_clipboard_read_unicode(0, Array(data), data.count).bytes.map { String(decoding: $0, as: UTF8.self) }
    }

    public static func decodeANSIText(_ data: Data) -> String? {
        guard data.count <= maxTextBytes else { return nil }
        return telegram_clipboard_read_ansi(0, Array(data), data.count).bytes.map { String(decoding: $0, as: UTF8.self) }
    }

    public static func encodeHTML(_ html: String) -> Data {
        guard html.utf8.count <= maxTextBytes else { return Data() }
        return Data(telegram_clipboard_write_html(0, Array(html.utf8), html.utf8.count).bytes ?? [])
    }

    public static func decodeHTML(_ data: Data) -> String? {
        guard data.count <= maxTextBytes else { return nil }
        let bytes = Array(data)
        var range = [UInt8](repeating: 0, count: 8)
        guard telegram_clipboard_html_range(0, bytes, bytes.count, &range, range.count) == TELEGRAM_RUST_DONE else { return nil }
        let start = Int(readUInt32LE(range, at: 0))
        let end = Int(readUInt32LE(range, at: 4))
        guard start <= end, end <= bytes.count else { return nil }
        return String(decoding: bytes[start..<end], as: UTF8.self)
    }

    public static func encodeDropFiles(_ urls: [URL]) -> Data? {
        guard let data = dropFileData(urls), !data.isEmpty else { return nil }
        return data
    }

    static func dropFileData(_ urls: [URL]) -> Data? {
        var paths: [UInt8] = []
        for url in urls {
            guard let path = WindowsFilePath.windowsPath(from: url) else { continue }
            guard path.utf8.count < maxPayloadBytes - paths.count else { return nil }
            paths.append(contentsOf: path.utf8)
            paths.append(0)
        }
        guard !paths.isEmpty else { return Data() }
        return telegram_clipboard_write_files(0, paths, paths.count).bytes.map { Data($0) }
    }

    public static func decodeDropFiles(_ data: Data) -> [String] {
        guard data.count >= 20, data.count <= maxPayloadBytes,
              let bytes = telegram_clipboard_read_files(0, Array(data), data.count).bytes else { return [] }
        return bytes.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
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
        return telegram_clipboard_write_bitmap(dims, input, input.count).bytes.map { Data($0) }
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

    private static func readUInt32LE(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }
}
