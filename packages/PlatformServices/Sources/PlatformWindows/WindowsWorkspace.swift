#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Dispatch
import Foundation
import PlatformServices

public enum WindowsWorkspaceError: Error, Equatable {
    case invalidPath
    case recycleFailed
}

public protocol WindowsShellBus: AnyObject {
    func openURI(_ uri: String) -> Bool
    func openFile(_ path: String) -> Bool
    func revealItems(_ paths: [String], inFolder folder: String) -> Bool
    func openFolder(_ folder: String)
    func recycle(_ paths: [String], completion: @escaping (Result<[String: String], Error>) -> Void)
}

public final class WindowsWorkspace: PlatformWorkspace {
    private let shell: WindowsShellBus
    private let events: WindowsSessionEvents?
    private let base: PlatformWorkspace
    private let deliver: (@escaping () -> Void) -> Void

    public init(
        shell: WindowsShellBus,
        events: WindowsSessionEvents? = nil,
        base: PlatformWorkspace,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.shell = shell
        self.events = events
        self.base = base
        self.deliver = deliver
    }

    @discardableResult
    public func open(_ url: URL) -> Bool {
        if url.isFileURL {
            guard let path = Self.windowsPath(from: url) else { return false }
            return shell.openFile(path)
        }
        guard let uri = Self.validExternalURI(from: url) else { return false }
        return shell.openURI(uri)
    }

    public func open(_ urls: [URL], withApplicationAt application: URL) {
        for url in urls {
            _ = open(url)
        }
    }

    @discardableResult
    public func openFile(_ path: String) -> Bool {
        guard let normalized = Self.normalizeWindowsPath(path) else { return false }
        return shell.openFile(normalized)
    }

    public func activateFileViewerSelecting(_ urls: [URL]) {
        var folderOrder: [String] = []
        var canonicalFolders: [String: String] = [:]
        var grouped: [String: [String]] = [:]
        var seenFiles: [String: Set<String>] = [:]

        for url in urls {
            guard let path = Self.windowsPath(from: url),
                  let folder = Self.parentFolder(of: path) else { continue }
            let folderKey = folder.lowercased()
            if canonicalFolders[folderKey] == nil {
                canonicalFolders[folderKey] = folder
                folderOrder.append(folderKey)
            }
            let fileKey = path.lowercased()
            if seenFiles[folderKey, default: []].insert(fileKey).inserted {
                grouped[folderKey, default: []].append(path)
            }
        }

        for folderKey in folderOrder {
            guard let folder = canonicalFolders[folderKey],
                  let paths = grouped[folderKey], !paths.isEmpty else { continue }
            if !shell.revealItems(paths, inFolder: folder) {
                shell.openFolder(folder)
            }
        }
    }

    public func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
        guard !urls.isEmpty else {
            if let completion { deliver { completion([:], WindowsWorkspaceError.invalidPath) } }
            return
        }
        var pairs: [(url: URL, path: String)] = []
        pairs.reserveCapacity(urls.count)
        for url in urls {
            guard let path = Self.windowsPath(from: url), Self.isRecyclable(path) else {
                if let completion { deliver { completion([:], WindowsWorkspaceError.invalidPath) } }
                return
            }
            pairs.append((url, path))
        }
        let deliver = self.deliver
        shell.recycle(pairs.map(\.path)) { result in
            guard let completion else { return }
            switch result {
            case let .success(moved):
                var mapped: [URL: URL] = [:]
                for (original, path) in pairs {
                    if let destination = moved[path], let destURL = Self.fileURL(from: destination) {
                        mapped[original] = destURL
                    }
                }
                deliver { completion(mapped, nil) }
            case let .failure(error):
                deliver { completion([:], error) }
            }
        }
    }

    public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        if let events {
            return events.observe(event, handler)
        }
        return base.observe(event, handler)
    }

    public func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { base.runningApplication(processIdentifier: processIdentifier) }
    public var frontmostApplication: PlatformRunningApplication? { base.frontmostApplication }
    public func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { base.setIcon(image, forFile: path) }
    public func urlForApplication(withBundleIdentifier id: String) -> URL? { base.urlForApplication(withBundleIdentifier: id) }
    public func urlForApplication(toOpen url: URL) -> URL? { base.urlForApplication(toOpen: url) }
    public func iconImage(forFile path: String, pixelSize: CGSize) -> CGImage? { base.iconImage(forFile: path, pixelSize: pixelSize) }
    public func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> CGImage? { base.iconImage(forFileExtension: ext, pixelSize: pixelSize) }
    public func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {
        base.launchApplication(at: url, activates: activates, addsToRecentItems: addsToRecentItems)
    }

    private static func validExternalURI(from url: URL) -> String? {
        let string = url.absoluteString
        guard !string.isEmpty,
              !string.utf8.contains(where: { $0 < 32 || $0 == 127 }),
              !string.contains(where: \.isWhitespace) else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https":
            guard url.host?.isEmpty == false else { return nil }
            return string
        case "mailto", "tel":
            guard URLComponents(string: string)?.percentEncodedPath.isEmpty == false else { return nil }
            return string
        default:
            return nil
        }
    }

    private static func windowsPath(from url: URL) -> String? {
        guard url.isFileURL, url.query == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.percentEncodedPath.lowercased().contains("%5c") else { return nil }
        var path = parts.path
        if let host = parts.host, !host.isEmpty, host.lowercased() != "localhost" {
            path = "//" + host + path
        } else if path.hasPrefix("/"), !path.hasPrefix("//") {
            path.removeFirst()
        }
        path = path.replacingOccurrences(of: "/", with: "\\")
        if path.count > 3, path.hasSuffix("\\") {
            path.removeLast()
        }
        return validWindowsPath(path) ? path : nil
    }

    private static func normalizeWindowsPath(_ raw: String) -> String? {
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
        if path.count > 3, path.hasSuffix("\\") {
            path.removeLast()
        }
        return validWindowsPath(path) ? path : nil
    }

    private static func validWindowsPath(_ path: String) -> Bool {
        guard path.utf16.count < 32_768,
              !path.utf8.contains(where: { $0 < 32 || $0 == 47 }) else { return false }
        if path.hasPrefix("\\\\") {
            let parts = path.dropFirst(2).split(separator: "\\", maxSplits: 2, omittingEmptySubsequences: false)
            return parts.count >= 2 && !parts[0].isEmpty && !parts[1].isEmpty && parts[0] != "." && parts[0] != "?"
        }
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && (65...90).contains(prefix[0] & 0xdf) && prefix[1] == 58 && prefix[2] == 92
    }

    private static func isRecyclable(_ path: String) -> Bool {
        if path.hasPrefix("\\\\") {
            return path.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false).count >= 3
        }
        return path.count > 3
    }

    private static func parentFolder(of path: String) -> String? {
        guard let slash = path.lastIndex(of: "\\") else { return nil }
        if path.hasPrefix("\\\\") {
            let parts = path.dropFirst(2).split(separator: "\\", omittingEmptySubsequences: false)
            guard parts.count >= 3 else { return path }
            return String(path[..<slash])
        }
        let driveRootEnd = path.index(path.startIndex, offsetBy: 3)
        if slash < driveRootEnd {
            return String(path[..<driveRootEnd])
        }
        return String(path[..<slash])
    }

    private static func fileURL(from rawPath: String) -> URL? {
        guard let path = normalizeWindowsPath(rawPath) else { return nil }
        var parts = URLComponents()
        parts.scheme = "file"
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        if normalized.hasPrefix("//") {
            let unc = normalized.dropFirst(2).split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
            guard unc.count == 2, !unc[0].isEmpty, !unc[1].isEmpty else { return nil }
            parts.host = String(unc[0])
            parts.path = "/" + String(unc[1])
        } else {
            parts.host = ""
            parts.path = "/" + normalized
        }
        return parts.url
    }
}
