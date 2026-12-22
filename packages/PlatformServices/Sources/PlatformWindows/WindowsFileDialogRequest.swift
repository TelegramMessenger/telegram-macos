import Foundation
import PlatformServices

public protocol WindowsParentWindow: AnyObject {
    var windowHandle: UInt64 { get }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation
}

public struct WindowsFileFilter: Equatable {
    public let name: String
    public let pattern: String

    public init(name: String, pattern: String) {
        self.name = name
        self.pattern = pattern
    }
}

public struct WindowsFileDialogOptions: OptionSet, Equatable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let overwritePrompt = WindowsFileDialogOptions(rawValue: 0x0000_0002)
    public static let strictFileTypes = WindowsFileDialogOptions(rawValue: 0x0000_0004)
    public static let noChangeDir = WindowsFileDialogOptions(rawValue: 0x0000_0008)
    public static let pickFolders = WindowsFileDialogOptions(rawValue: 0x0000_0020)
    public static let forceFileSystem = WindowsFileDialogOptions(rawValue: 0x0000_0040)
    public static let allowMultiSelect = WindowsFileDialogOptions(rawValue: 0x0000_0200)
    public static let pathMustExist = WindowsFileDialogOptions(rawValue: 0x0000_0800)
    public static let fileMustExist = WindowsFileDialogOptions(rawValue: 0x0000_1000)
}

public struct WindowsFileDialogRequest: Equatable {
    public enum Mode: Equatable {
        case open
        case save
    }

    public let mode: Mode
    public let ownerWindowHandle: UInt64?
    public let title: String?
    public let okButtonLabel: String?
    public let initialDirectory: String?
    public let fileName: String?
    public let defaultExtension: String?
    public let filters: [WindowsFileFilter]
    public let options: WindowsFileDialogOptions

    public init(open request: PlatformOpenPanelRequest, host: PlatformPanelHost) {
        let pickFolders = request.canChooseDirectories && !request.canChooseFiles
        var options: WindowsFileDialogOptions = [.forceFileSystem, .noChangeDir, .pathMustExist, .fileMustExist]
        if pickFolders { options.insert(.pickFolders) }
        if request.allowsMultipleSelection { options.insert(.allowMultiSelect) }
        let filters = pickFolders ? [] : Self.filters(extensions: request.allowedFileExtensions, contentTypes: request.allowedContentTypeIdentifiers)
        self.init(
            mode: .open,
            host: host,
            title: request.message,
            prompt: request.prompt,
            directoryURL: request.directoryURL,
            fileName: nil,
            defaultExtension: nil,
            filters: filters,
            options: options
        )
    }

    public init(save request: PlatformSavePanelRequest, host: PlatformPanelHost) {
        let extensions = Self.sanitizedExtensions(request.allowedFileExtensions)
        let filters = extensions.isEmpty ? [] : [Self.extensionFilter(extensions)]
        var options: WindowsFileDialogOptions = [.forceFileSystem, .noChangeDir, .overwritePrompt, .pathMustExist]
        if !filters.isEmpty { options.insert(.strictFileTypes) }
        let defaultExtension = extensions.first
        let fileName = Self.sanitizedFileName(request.nameFieldStringValue, extensions: extensions)
        self.init(
            mode: .save,
            host: host,
            title: request.message,
            prompt: request.prompt,
            directoryURL: request.directoryURL,
            fileName: fileName,
            defaultExtension: defaultExtension,
            filters: filters,
            options: options
        )
    }

    private init(
        mode: Mode,
        host: PlatformPanelHost,
        title: String?,
        prompt: String?,
        directoryURL: URL?,
        fileName: String?,
        defaultExtension: String?,
        filters: [WindowsFileFilter],
        options: WindowsFileDialogOptions
    ) {
        self.mode = mode
        if case let .sheet(window) = host, let parent = window as? WindowsParentWindow, parent.windowHandle != 0 {
            self.ownerWindowHandle = parent.windowHandle
        } else {
            self.ownerWindowHandle = nil
        }
        self.title = Self.nonEmpty(title)
        self.okButtonLabel = Self.nonEmpty(prompt)?.replacingOccurrences(of: "&", with: "&&")
        self.initialDirectory = directoryURL.flatMap(WindowsFilePath.windowsPath(from:))
        self.fileName = fileName
        self.defaultExtension = defaultExtension
        self.filters = filters
        self.options = options
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty, !text.contains("\0") else { return nil }
        return text
    }

    private static func filters(extensions: [String]?, contentTypes: [String]?) -> [WindowsFileFilter] {
        if let extensions {
            let clean = sanitizedExtensions(extensions)
            return clean.isEmpty ? [] : [extensionFilter(clean)]
        }
        guard let contentTypes, !contentTypes.isEmpty else { return [] }
        let mapping: [String: (String, [String])] = [
            "public.image": ("Images", ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "heic"]),
            "public.movie": ("Videos", ["mp4", "mov", "m4v", "mkv", "webm", "avi"]),
            "public.audio": ("Audio", ["mp3", "m4a", "aac", "ogg", "oga", "opus", "flac", "wav"]),
        ]
        var names: [String] = []
        var combined: [String] = []
        var seen: Set<String> = []
        for identifier in contentTypes {
            guard let (label, exts) = mapping[identifier] else { return [] }
            if !names.contains(label) { names.append(label) }
            for ext in exts where seen.insert(ext).inserted {
                combined.append(ext)
            }
        }
        guard !combined.isEmpty else { return [] }
        return [WindowsFileFilter(name: names.joined(separator: ", "), pattern: combined.map { "*.\($0)" }.joined(separator: ";"))]
    }

    private static func extensionFilter(_ extensions: [String]) -> WindowsFileFilter {
        WindowsFileFilter(
            name: extensions.map { "*.\($0)" }.joined(separator: ", "),
            pattern: extensions.map { "*.\($0)" }.joined(separator: ";")
        )
    }

    private static func sanitizedExtensions(_ raw: [String]?) -> [String] {
        guard let raw else { return [] }
        var result: [String] = []
        var seen: Set<String> = []
        for item in raw {
            let trimmed = String(item.drop(while: { $0 == "." }))
            guard !trimmed.isEmpty,
                  trimmed.utf8.allSatisfy({ byte in
                      byte >= 33 && byte != 127 && !Self.illegalExtensionBytes.contains(byte)
                  }) else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    private static func sanitizedFileName(_ raw: String, extensions: [String]) -> String? {
        var cleaned = String(raw.map { character -> Character in
            if character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || PlatformFileComponent.illegalFileNameScalars.contains($0) }) {
                return "_"
            }
            return character
        })
        while let last = cleaned.last, last == " " || last == "." {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return nil }
        var stem = cleaned.unicodeScalars.prefix { $0 != "." }
        while stem.last == " " { stem.removeLast() }
        if PlatformFileComponent.reservedDeviceNames.contains(String(stem).uppercased()) {
            cleaned = "_" + cleaned
        }
        let fitted = PlatformSaveSuggestion.fileName(cleaned, extensions: extensions, measure: .utf16Units(255))
        guard var suggestion = fitted else { return nil }
        var finalStem = suggestion.unicodeScalars.prefix { $0 != "." }
        while finalStem.last == " " { finalStem.removeLast() }
        if PlatformFileComponent.reservedDeviceNames.contains(String(finalStem).uppercased()) {
            suggestion = "_" + suggestion
        }
        return suggestion
    }

    private static let illegalExtensionBytes: Set<UInt8> = Set("<>:\"/\\|?*;".utf8)
}


enum WindowsASCIIStructure {
    static func hasPrefix(_ string: String, ascii prefix: String) -> Bool {
        let bytes = Array(prefix.utf8)
        return Array(string.utf8.prefix(bytes.count)) == bytes
    }

    static func hasSuffix(_ string: String, ascii suffix: String) -> Bool {
        let bytes = Array(suffix.utf8)
        return Array(string.utf8.suffix(bytes.count)) == bytes
    }

    static func components(_ string: String, separatedBy separator: UInt8, maxSplits: Int = .max) -> [String] {
        var parts: [String] = []
        var current: [UInt8] = []
        var splits = 0
        for byte in string.utf8 {
            if byte == separator, splits < maxSplits {
                parts.append(String(decoding: current, as: UTF8.self))
                current = []
                splits += 1
            } else {
                current.append(byte)
            }
        }
        parts.append(String(decoding: current, as: UTF8.self))
        return parts
    }

    static func dropASCIIPrefix(_ string: String, count: Int) -> String {
        String(decoding: string.utf8.dropFirst(count), as: UTF8.self)
    }

    static func lastASCIIPosition(of byte: UInt8, in string: String) -> String.Index? {
        string.utf8.lastIndex(of: byte)
    }

    static func replacingASCII(_ string: String, from: UInt8, to: UInt8) -> String {
        String(decoding: string.utf8.map { $0 == from ? to : $0 }, as: UTF8.self)
    }
}

enum WindowsFilePath {
    static func windowsPath(from url: URL) -> String? {
        guard url.isFileURL, url.query == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.user == nil, parts.password == nil, parts.port == nil,
              !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.percentEncodedPath.lowercased().contains("%5c") else { return nil }
        var path = WindowsASCIIStructure.replacingASCII(parts.path, from: 47, to: 92)
        if let host = parts.host, !host.isEmpty,
           !(host.lowercased() == "localhost" && hasDriveRoot(path.dropFirst())) {
            path = "\\\\" + host + path
        } else if WindowsASCIIStructure.hasPrefix(path, ascii: "\\"), !WindowsASCIIStructure.hasPrefix(path, ascii: "\\\\") {
            path = WindowsASCIIStructure.dropASCIIPrefix(path, count: 1)
        }
        if path.utf8.count > 3, WindowsASCIIStructure.hasSuffix(path, ascii: "\\") {
            path = String(decoding: path.utf8.dropLast(), as: UTF8.self)
        }
        return validWindowsPath(path) ? path : nil
    }

    static func fileURL(from rawPath: String, isDirectory: Bool) -> URL? {
        guard let path = normalizeReturnedPath(rawPath) else { return nil }
        var normalized = WindowsASCIIStructure.replacingASCII(path, from: 92, to: 47)
        var authority = ""
        if WindowsASCIIStructure.hasPrefix(normalized, ascii: "//") {
            let unc = WindowsASCIIStructure.components(WindowsASCIIStructure.dropASCIIPrefix(normalized, count: 2), separatedBy: 47, maxSplits: 1)
            guard unc.count == 2, !unc[0].isEmpty, !unc[1].isEmpty else { return nil }
            authority = percentEncodeHost(unc[0])
            normalized = "/" + unc[1]
        } else {
            normalized = "/" + normalized
        }
        if isDirectory, !normalized.hasSuffix("/") {
            normalized.append("/")
        }
        return URL(string: "file://" + authority + percentEncodePath(normalized))
    }

    static func percentEncodeHost(_ host: String) -> String {
        percentEncode(host, allowing: "-._~")
    }

    static func percentEncodePath(_ path: String) -> String {
        percentEncode(path, allowing: "-._~!$&'()*+,;=:@/")
    }

    private static func percentEncode(_ string: String, allowing allowed: String) -> String {
        let allowedBytes = Set(allowed.utf8)
        var out = ""
        for byte in string.utf8 {
            let alphanumeric = byte >= 48 && byte <= 57 || byte >= 65 && byte <= 90 || byte >= 97 && byte <= 122
            if alphanumeric || allowedBytes.contains(byte) {
                out.append(Character(UnicodeScalar(byte)))
            } else {
                out.append(String(format: "%%%02X", byte))
            }
        }
        return out
    }

    static func normalizeReturnedPath(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf16.count < 32_768,
              !raw.utf8.contains(where: { $0 < 32 }) else { return nil }
        var path = raw
        if WindowsASCIIStructure.hasPrefix(path, ascii: "\\\\?\\") {
            let remainder = WindowsASCIIStructure.dropASCIIPrefix(path, count: 4)
            if remainder.utf8.count > 4, String(decoding: remainder.utf8.prefix(4), as: UTF8.self).lowercased() == "unc\\" {
                path = "\\\\" + WindowsASCIIStructure.dropASCIIPrefix(remainder, count: 4)
            } else {
                path = remainder
            }
        }
        return validWindowsPath(path) ? path : nil
    }

    static func validWindowsPath(_ path: String) -> Bool {
        guard path.utf16.count < 32_768,
              !path.utf8.contains(where: { $0 < 32 || $0 == 47 }) else { return false }
        if WindowsASCIIStructure.hasPrefix(path, ascii: "\\\\") {
            let parts = WindowsASCIIStructure.components(WindowsASCIIStructure.dropASCIIPrefix(path, count: 2), separatedBy: 92, maxSplits: 2)
            return parts.count >= 2 && !parts[0].isEmpty && !parts[1].isEmpty && parts[0] != "." && parts[0] != "?"
        }
        return hasDriveRoot(path[...])
    }

    private static func hasDriveRoot(_ path: Substring) -> Bool {
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && (65...90).contains(prefix[0] & 0xdf) && prefix[1] == 58 && prefix[2] == 92
    }
}

extension WindowsFilePath {
    static func isLocalItem(_ path: String) -> Bool {
        guard !WindowsASCIIStructure.hasPrefix(path, ascii: "\\") else { return false }
        if path.utf8.count == 3 { return true }
        let components = WindowsASCIIStructure.components(WindowsASCIIStructure.dropASCIIPrefix(path, count: 3), separatedBy: 92)
        for component in components {
            guard !component.isEmpty, component.last != ".", component.last != " ",
                  !component.contains(where: { "<>:\"|?*".contains($0) }) else { return false }
            let stem = component.prefix { $0 != "." }.trimmingCharacters(in: .whitespaces).uppercased()
            if ["CON", "PRN", "AUX", "NUL"].contains(stem) { return false }
            if stem.count == 4, stem.hasPrefix("COM") || stem.hasPrefix("LPT"),
               stem.last?.isNumber == true { return false }
        }
        return true
    }
}
