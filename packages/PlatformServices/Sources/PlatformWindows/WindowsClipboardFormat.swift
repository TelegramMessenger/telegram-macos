import Foundation
import PlatformServices
import TelegramRust
#if os(Windows)
import WinSDK
#endif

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

    private static let formats: [PlatformPasteboardType: [Self]] = [
        .string: [.unicodeText, .text], .html: [.html], .rtf: [.rtf], .url: [.url],
        .png: [.png, .dibV5, .dib], PlatformPasteboardType("public.jpeg"): [.jpeg, .jpegMIME],
        .tiff: [.tiff], .pdf: [.pdf], .concealed: [.concealedMarker, .excludeFromMonitor],
        .fileNames: [.dropFiles], .fileURL: [.dropFiles],
    ]

    public init?(pasteboardType: PlatformPasteboardType) {
        guard Self.validRegisteredName(pasteboardType.rawValue) else { return nil }
        self = Self.formats[pasteboardType]?.first ?? .registered(pasteboardType.rawValue)
    }

    public var pasteboardTypes: [PlatformPasteboardType] {
        if self == .dropFiles { return [.fileNames, .fileURL] }
        if let type = Self.formats.first(where: { $0.value.contains(self) })?.key { return [type] }
        guard case let .registered(name) = self, self != .canIncludeInHistory, self != .canUploadToCloud,
              Self.validRegisteredName(name) else { return [] }
        return [PlatformPasteboardType(name)]
    }

    var isImageFormat: Bool {
        [.dib, .dibV5, .png, .jpeg, .jpegMIME, .tiff, .pdf].contains(self)
    }
}

public enum WindowsClipboardCodec {
    public static let maxPayloadBytes = 64 << 20
    public static let maxTextBytes = 16 << 20
    public static let maxFiles = 4_096
    public static let maxImagePixels = 16 << 20
    public static let maxPastedBitmapBytes = 2 * maxPayloadBytes

    public static func encodeUnicodeText(_ text: String) -> Data {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(text.utf16.count * 2 + 2)
        var previous: UInt16 = 0
        for unit in text.utf16 where unit != 0 {
            if unit != 0x000A && unit != 0x000D {
                bytes.append(UInt8(unit & 0xFF))
                bytes.append(UInt8(unit >> 8))
            } else if unit == 0x000D || previous != 0x000D {
                bytes.append(contentsOf: [0x0D, 0, 0x0A, 0])
            }
            previous = unit
        }
        bytes.append(contentsOf: [0, 0])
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
        let start = Int(range.littleEndian(count: 4))
        let end = Int(range.littleEndian(at: 4, count: 4))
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
        decodeDropFiles(data, codePage: nil)
    }

    package static func decodeDropFiles(_ data: Data, codePage: UInt32?) -> [String] {
        guard (20...maxPayloadBytes).contains(data.count) else { return [] }
        var input = Array(data)
        #if os(Windows)
        let offset = Int(input.littleEndian(count: 4))
        if input.littleEndian(at: 16, count: 4) == 0, (20...input.count).contains(offset),
           String(validating: input[offset...], as: UTF8.self) == nil {
            let registry = WindowsRegistryReader(root: HKEY_LOCAL_MACHINE)
            let page = codePage ?? registry.string("ACP", at: #"SYSTEM\CurrentControlSet\Control\Nls\CodePage"#).flatMap(UInt32.init) ?? GetACP()
            if page != CP_UTF8 { input = narrowFiles(input, offset: offset, page: page) }
        }
        #endif
        guard let bytes = telegram_clipboard_read_files(0, input, input.count).bytes else { return [] }
        return bytes.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
    }

    #if os(Windows)
    private static func narrowFiles(_ input: [UInt8], offset: Int, page: UInt32) -> [UInt8] {
        var output = Array(input.prefix(offset)), rest = input[offset...]
        while let end = rest.firstIndex(of: 0), end != rest.startIndex {
            let path = rest[..<end]
            rest = rest[(end + 1)...]
            if String(validating: path, as: UTF8.self) != nil {
                output += path
            } else {
                guard path.count < 4 * 32768 else { continue }
                var units = [UInt16](repeating: 0, count: min(path.count, 32767))
                let count = MultiByteToWideChar(page, DWORD(MB_ERR_INVALID_CHARS), path.map(Int8.init(bitPattern:)), Int32(path.count), &units, Int32(units.count))
                guard count > 0 else { continue }
                output += String(decoding: units.prefix(Int(count)), as: UTF16.self).utf8
            }
            guard output.count < maxPayloadBytes else { return input }
            output.append(0)
        }
        return output
    }
    #endif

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
        return Int(output.littleEndian(count: 8))
    }

    public static func encodeDIB(width: Int, height: Int, premultipliedRGBA: Data) -> Data? {
        guard let byteCount = dibPixelByteCount(width: width, height: height), premultipliedRGBA.count == byteCount else { return nil }
        let dims = UInt64(width) | (UInt64(height) << 32)
        let input = Array(premultipliedRGBA)
        return telegram_clipboard_write_bitmap(dims, input, input.count).bytes.map { Data($0) }
    }

    public static func decodeDIBToPNG(_ data: Data, maximumPixels: Int = maxImagePixels) -> Data? {
        preparedBitmap(data, maximumPixels: maximumPixels)?()
    }

    static func preparedBitmap(_ data: Data, maximumPixels: Int = maxImagePixels) -> (() -> Data?)? {
        guard (40...maxPastedBitmapBytes).contains(data.count), maximumPixels > 0 else { return nil }
        let limit = UInt64(min(maximumPixels, maxImagePixels))
        var dims = [UInt8](repeating: 0, count: 8)
        let valid = data.withUnsafeBytes { telegram_clipboard_probe_bitmap(limit, $0.bindMemory(to: UInt8.self).baseAddress!, $0.count, &dims, dims.count) }
        guard valid == TELEGRAM_RUST_DONE else { return nil }
        let width = Int(dims.littleEndian(count: 4))
        let height = Int(dims.littleEndian(at: 4, count: 4))
        guard width > 0, height > 0, width <= maxImagePixels / height else { return nil }
        return {
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            let result = data.withUnsafeBytes { telegram_clipboard_decode_bitmap(limit, $0.bindMemory(to: UInt8.self).baseAddress!, $0.count, &rgba, rgba.count) }
            guard result == TELEGRAM_RUST_DONE else { return nil }
            return PlatformPNG.encode(width: width, height: height, premultipliedRGBA: rgba)
        }
    }

    static func isAllowedClipboardFilePath(_ path: String) -> Bool {
        path.utf8.count > 3 && !path.utf8.contains(127) && (WindowsFilePath.isLocalItem(path) || WindowsFilePath.isShareItem(path))
    }

    static func fileURL(from path: String) -> URL? {
        guard isAllowedClipboardFilePath(path) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)
    }
}
