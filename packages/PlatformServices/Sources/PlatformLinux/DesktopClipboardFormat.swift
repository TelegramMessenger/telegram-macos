import Foundation
import PlatformServices; import TelegramRust

public struct DesktopClipboardContent: Equatable {
    public let format: String
    public let data: Data

    public init(format: String, data: Data) {
        self.format = format
        self.data = data
    }
}

struct DesktopClipboardLinks: Equatable {
    private static let mozilla = "text/x-moz-url"
    private static let uri = "text/uri-list", gnome = "x-special/gnome-copied-files"
    static let formats = [uri, uri + ";charset=utf-8", gnome, mozilla]
    var files: [URL] = [], web: [URL] = []
}

extension DesktopClipboardLinks {
    init(_ data: Data, format: String) {
        if DesktopClipboardFormat.normalized(format) == Self.mozilla {
            guard data.count.isMultiple(of: 2), let text = String(data: data, encoding: .utf16LittleEndian) else { return }
            let lines = text.drop(while: { $0 == "\u{FEFF}" }).prefix { $0 != "\0" }
                .split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
            for index in stride(from: 0, to: lines.count, by: 2) {
                if let url = URL(string: String(lines[index])), Self.isWebURL(url) { web.append(url) }
            }
            return
        }
        for bytes in data.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            guard let line = String(data: bytes, encoding: .utf8) else { continue }
            let uri = line.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\0")))
            if let file = DesktopFileURI.fileURL(uri, isDirectory: uri.hasSuffix("/")) {
                files.append(file)
            } else if let url = URL(string: uri), Self.isWebURL(url) {
                web.append(url)
            }
        }
    }

    var contents: [DesktopClipboardContent] {
        let fileURIs = files.map(\.absoluteString)
        let webURLs = files.isEmpty ? web : web.filter(Self.isWebURL)
        let uris = fileURIs + webURLs.map(\.absoluteString)
        guard !uris.isEmpty else { return [] }
        var result = [DesktopClipboardContent(format: Self.uri, data: Data(uris.map { $0 + "\r\n" }.joined().utf8))]
        if !fileURIs.isEmpty {
            result.append(DesktopClipboardContent(format: Self.gnome, data: Data((["copy"] + fileURIs).joined(separator: "\n").utf8)))
        }
        if let url = webURLs.first, Self.isWebURL(url), let data = (url.absoluteString + "\n").data(using: .utf16LittleEndian) {
            result.append(DesktopClipboardContent(format: Self.mozilla, data: data))
        }
        return result
    }

    private static func isWebURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && url.host?.isEmpty == false
    }
}

enum DesktopClipboardFormat {
    private struct Entry {
        let type: PlatformPasteboardType
        let written: [String]
        var alsoRead: [String] = []
    }

    static let images: [PlatformPasteboardType] = [.png, .tiff, .pdf] + otherImages.map(\.type)

    private static let otherImages = [
        Entry(type: PlatformPasteboardType("public.jpeg"), written: ["image/jpeg"], alsoRead: ["image/jpg"]),
        Entry(type: PlatformPasteboardType("public.heic"), written: ["image/heic"]),
        Entry(type: PlatformPasteboardType("public.heif"), written: ["image/heif"]),
        Entry(type: PlatformPasteboardType("public.svg-image"), written: ["image/svg+xml"], alsoRead: ["image/svg+xml;charset=utf-8"]),
        Entry(type: PlatformPasteboardType("org.webmproject.webp"), written: ["image/webp"]),
        Entry(type: PlatformPasteboardType("com.compuserve.gif"), written: ["image/gif"]),
        Entry(type: PlatformPasteboardType("com.microsoft.bmp"), written: ["image/bmp"], alsoRead: ["image/x-bmp"]),
        Entry(type: PlatformPasteboardType("com.microsoft.ico"), written: ["image/x-icon", "image/vnd.microsoft.icon"]),
        Entry(type: PlatformPasteboardType("com.adobe.photoshop-image"), written: ["image/vnd.adobe.photoshop"]),
    ]
    private static let charsets: [(String, String.Encoding)] = [
        ("utf-16", .utf16), ("utf-16le", .utf16LittleEndian), ("utf-16be", .utf16BigEndian), ("iso-8859-1", .isoLatin1),
    ]

    private static let entries = [
        Entry(type: .string, written: ["text/plain;charset=utf-8", "UTF8_STRING", "text/plain"], alsoRead: charsets.map { "text/plain;charset=" + $0.0 } + ["STRING"]),
        Entry(type: .html, written: ["text/html"], alsoRead: ["text/html;charset=utf-8"] + charsets.map { "text/html;charset=" + $0.0 }),
        Entry(type: .rtf, written: ["text/rtf", "application/rtf"]),
        Entry(type: .png, written: ["image/png"]),
        Entry(type: .tiff, written: ["image/tiff"]),
        Entry(type: .pdf, written: ["application/pdf"]),
        Entry(type: .concealed, written: ["x-kde-passwordManagerHint"]),
    ] + otherImages
    private static let privatePrefix = "application/x-telegram-pasteboard."
    private static let privateCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._")

    static func pasteboardType(_ format: String) -> PlatformPasteboardType? {
        if format.hasPrefix(privatePrefix) {
            return format.dropFirst(privatePrefix.count).removingPercentEncoding.map { PlatformPasteboardType($0) }
        }
        let key = normalized(format)
        return entries.first { ($0.written + $0.alsoRead).contains { normalized($0) == key } }?.type
    }

    static func offered(_ formats: [String], for type: PlatformPasteboardType) -> [String] {
        let accepted = entries.first { $0.type == type }.map { $0.written + $0.alsoRead } ?? privateFormat(type)
        return accepted.compactMap { wanted in formats.first { normalized($0) == normalized(wanted) } }
    }

    static func links(_ formats: [String]) -> [String] {
        DesktopClipboardLinks.formats.compactMap { wanted in formats.first { normalized($0) == wanted } }
    }

    static func contents(_ data: Data?, for type: PlatformPasteboardType) -> [DesktopClipboardContent] {
        guard let data = type == .concealed ? Data("secret".utf8) : data else { return [] }
        let formats = entries.first { $0.type == type }?.written ?? privateFormat(type)
        return formats.map { DesktopClipboardContent(format: $0, data: data) }
    }

    static func charset(_ format: String, data: Data) -> String.Encoding? {
        let key = normalized(format)
        if key == "string" { return .isoLatin1 }
        if key.hasPrefix("text/plain;") || key.hasPrefix("text/html;"),
           let match = charsets.first(where: { key.hasSuffix(";charset=" + $0.0) }) { return match.1 }
        return data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? .utf16 : nil
    }

    static func text(_ data: Data, format: String) -> String? {
        if let encoding = charset(format, data: data) {
            if encoding == .isoLatin1 {
                guard !data.isEmpty else { return "" }
                return data.withUnsafeBytes { source in guard let input = source.bindMemory(to: UInt8.self).baseAddress else { return nil }; return telegram_clipboard_latin1(0, input, source.count).bytes.map { String(decoding: $0, as: UTF8.self) } }
            }
            guard data.count.isMultiple(of: 2) else { return nil }
            var end = data.endIndex
            while end > data.startIndex, data[end - 1] == 0, data[end - 2] == 0 { end -= 2 }
            return String(data: data[..<end], encoding: encoding)
        }
        let end = data.lastIndex(where: { $0 != 0 }).map { $0 + 1 } ?? data.startIndex
        return String(data: data[..<end], encoding: .utf8)
    }

    private static func privateFormat(_ type: PlatformPasteboardType) -> [String] {
        type.rawValue.addingPercentEncoding(withAllowedCharacters: privateCharacters).map { [privatePrefix + $0] } ?? []
    }

    fileprivate static func normalized(_ format: String) -> String {
        let key = format.lowercased().filter { !$0.isWhitespace && $0 != "\"" }
        guard key.hasPrefix("text/"), key.contains(";") else { return key }
        let parts = key.split(separator: ";"), base = String(parts[0])
        guard ["text/plain", "text/html", "text/uri-list"].contains(base) else { return key }
        let parameters = parts.dropFirst().filter { $0.hasPrefix("charset=") || $0 == "charset" }
        guard let charset = parameters.first else { return base == "text/uri-list" ? base + ";charset=utf-8" : base }
        guard parameters.count == 1, parts.count > 2 || charset == "charset=utf8" || charset == "charset=utf-8" else { return key }
        return base + ";" + (charset == "charset=utf8" ? "charset=utf-8" : charset)
    }
}
