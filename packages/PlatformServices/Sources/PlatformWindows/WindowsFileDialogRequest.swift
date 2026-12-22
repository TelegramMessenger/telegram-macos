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
        let fileName = Self.sanitizedFileName(request.nameFieldStringValue, extensions: extensions).flatMap { candidate -> String? in
            guard candidate.utf16.count > 255 else { return candidate }
            guard let shortened = PlatformSavePanelRequest.ComponentLimit.windows.suggestion(candidate, extensions: extensions),
                  let checked = Self.sanitizedFileName(shortened, extensions: extensions), checked.utf16.count <= 255 else { return nil }
            return checked
        }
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
            if character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || Self.illegalFileNameScalars.contains($0) }) {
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
        if Self.reservedDeviceNames.contains(String(stem).uppercased()) {
            cleaned = "_" + cleaned
        }
        guard let first = extensions.first else { return cleaned }
        let matches = extensions.contains { cleaned.lowercased().hasSuffix("." + $0.lowercased()) }
        return matches ? cleaned : cleaned + "." + first
    }

    private static let illegalExtensionBytes: Set<UInt8> = Set("<>:\"/\\|?*;".utf8)
    private static let illegalFileNameScalars = Set("<>:\"/\\|?*".unicodeScalars)
    private static let reservedDeviceNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³",
    ]
}

enum WindowsFilePath {
    static func windowsPath(from url: URL) -> String? {
        guard url.isFileURL, url.query == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.user == nil, parts.password == nil, parts.port == nil,
              !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.percentEncodedPath.lowercased().contains("%5c") else { return nil }
        var path = parts.path.replacingOccurrences(of: "/", with: "\\", options: .literal)
        if let host = parts.host, !host.isEmpty,
           !(host.lowercased() == "localhost" && hasDriveRoot(path.dropFirst())) {
            path = "\\\\" + host + path
        } else if path.hasPrefix("\\"), !path.hasPrefix("\\\\") {
            path.removeFirst()
        }
        if path.utf8.count > 3, path.hasSuffix("\\") {
            path.removeLast()
        }
        return validWindowsPath(path) ? path : nil
    }

    static func fileURL(from rawPath: String, isDirectory: Bool) -> URL? {
        guard let path = normalizeReturnedPath(rawPath) else { return nil }
        var parts = URLComponents()
        parts.scheme = "file"
        let relative: String
        if path.hasPrefix("\\\\") {
            guard let unc = uncComponents(path) else { return nil }
            parts.host = unc.host
            relative = unc.path
        } else {
            parts.host = ""
            relative = path
        }
        var normalized = "/" + relative.replacingOccurrences(of: "\\", with: "/", options: .literal)
        if isDirectory, !normalized.hasSuffix("/") {
            normalized.append("/")
        }
        parts.path = normalized
        return parts.url
    }

    static func normalizeReturnedPath(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.utf16.count < 32_768,
              !raw.utf8.contains(where: { $0 < 32 }) else { return nil }
        var path = raw
        if path.hasPrefix("\\\\?\\") {
            let remainder = String(path.dropFirst(4))
            if remainder.count > 4, remainder.prefix(4).lowercased() == "unc\\" {
                path = "\\\\" + remainder.dropFirst(4)
            } else {
                path = remainder
            }
        }
        return validWindowsPath(path) ? path : nil
    }

    static func validWindowsPath(_ path: String) -> Bool {
        guard path.utf16.count < 32_768,
              !path.utf8.contains(where: { $0 < 32 || $0 == 47 }) else { return false }
        if path.hasPrefix("\\\\") { return uncComponents(path) != nil }
        return hasDriveRoot(path[...])
    }

    private static func uncComponents(_ path: String) -> (host: String, path: String)? {
        let parts = path.unicodeScalars.dropFirst(2).split(separator: "\\", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, parts[1].first != "\\" else { return nil }
        let host = String(parts[0])
        guard host != ".", host != "?" else { return nil }
        return (host, String(parts[1]))
    }

    private static func hasDriveRoot(_ path: Substring) -> Bool {
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && (65...90).contains(prefix[0] & 0xdf) && prefix[1] == 58 && prefix[2] == 92
    }
}

extension WindowsFilePath {
    static func isLocalItem(_ path: String) -> Bool {
        guard !path.hasPrefix("\\") else { return false }
        if path.count == 3 { return true }
        let components = path.dropFirst(3).split(separator: "\\", omittingEmptySubsequences: false)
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
