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
        var options: WindowsFileDialogOptions = [.forceFileSystem, .noChangeDir, .pathMustExist, .fileMustExist]
        if request.choosesOnlyFolders { options.insert(.pickFolders) }
        if request.allowsMultipleSelection { options.insert(.allowMultiSelect) }
        self.init(
            mode: .open,
            host: host,
            title: request.message,
            prompt: request.prompt,
            directoryURL: request.directoryURL,
            fileName: nil,
            defaultExtension: nil,
            filter: DesktopFileRules.windows.filter(for: request),
            options: options
        )
    }

    public init(save request: PlatformSavePanelRequest, host: PlatformPanelHost) {
        let rules = DesktopFileRules.windows, filter = rules.filter(request.allowedFileExtensions), fileName = rules.suggestedName(for: request)
        var options: WindowsFileDialogOptions = [.forceFileSystem, .noChangeDir, .overwritePrompt, .pathMustExist]
        if filter != nil { options.insert(.strictFileTypes) }
        self.init(
            mode: .save,
            host: host,
            title: request.message,
            prompt: request.prompt,
            directoryURL: request.directoryURL,
            fileName: fileName,
            defaultExtension: filter?.extensions.first ?? fileName.flatMap { rules.filter([($0 as NSString).pathExtension])?.extensions.first },
            filter: filter,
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
        filter: DesktopFileFilter?,
        options: WindowsFileDialogOptions
    ) {
        self.mode = mode
        if case let .sheet(window) = host, let parent = window as? WindowsParentWindow, parent.windowHandle != 0 {
            self.ownerWindowHandle = parent.windowHandle
        } else {
            self.ownerWindowHandle = nil
        }
        self.title = DesktopFileRules.label(title)
        self.okButtonLabel = DesktopFileRules.label(prompt)?.replacingOccurrences(of: "&", with: "&&", options: .literal)
        self.initialDirectory = directoryURL.flatMap(WindowsFilePath.windowsPath(from:))
        self.fileName = fileName
        self.defaultExtension = defaultExtension
        self.filters = filter.map { [WindowsFileFilter(name: $0.name, pattern: $0.extensions.map { "*." + $0 }.joined(separator: ";"))] } ?? []
        self.options = options
    }
}

enum WindowsFilePath {
    static func windowsPath(from url: URL) -> String? {
        guard url.isFileURL, url.query == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.user == nil, parts.password == nil, parts.port == nil,
              !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.percentEncodedPath.lowercased().contains("%5c"),
              !parts.percentEncodedPath.contains("%00") else { return nil }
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
        parts.host = ""
        var normalized = (path.hasPrefix("\\\\") ? "" : "/") + path.replacingOccurrences(of: "\\", with: "/", options: .literal)
        if isDirectory, !normalized.hasSuffix("/") {
            normalized.append("/")
        }
        parts.path = normalized
        return parts.url
    }

    static func normalizeReturnedPath(_ raw: String, trimmingTrailingSeparator: Bool = false) -> String? {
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
        if trimmingTrailingSeparator, path.count > 3, path.hasSuffix("\\") {
            path.removeLast()
        }
        return validWindowsPath(path) ? path : nil
    }

    static func validWindowsPath(_ path: String) -> Bool {
        guard path.utf16.count < 32_768,
              !path.utf8.contains(where: { $0 < 32 || $0 == 47 }) else { return false }
        if path.hasPrefix("\\\\") { return hasShare(path) }
        return hasDriveRoot(path[...])
    }

    private static func hasShare(_ path: String) -> Bool {
        let parts = path.unicodeScalars.dropFirst(2).split(separator: "\\", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, parts[1].first != "\\" else { return false }
        return ![".", "?"].contains(String(parts[0]))
    }

    private static func hasDriveRoot(_ path: Substring) -> Bool {
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && (65...90).contains(prefix[0] & 0xdf) && prefix[1] == 58 && prefix[2] == 92
    }
}

extension WindowsFilePath {
    static func isLocalItem(_ path: String) -> Bool {
        guard !path.hasPrefix("\\") else { return false }
        let relative = path.unicodeScalars.dropFirst(3)
        return relative.isEmpty || relative.split(separator: "\\", omittingEmptySubsequences: false).allSatisfy(isItemName)
    }

    static func isShareItem(_ path: String) -> Bool {
        let names = path.unicodeScalars.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false)
        return path.hasPrefix("\\\\") && names.count > 2 && names.allSatisfy(isItemName)
            && !["pipe", "mailslot"].contains(String(names[1]).lowercased())
    }

    private static func isItemName(_ name: Substring.UnicodeScalarView) -> Bool {
        !name.isEmpty && name.last != "." && name.last != " " && !name.contains(where: { "<>:\"|?*".unicodeScalars.contains($0) })
            && !PlatformDownloadName.isWindowsDeviceName(String(name))
    }
}
