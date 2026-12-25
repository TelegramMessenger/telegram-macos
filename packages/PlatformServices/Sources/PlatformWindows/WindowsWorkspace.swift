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
    public var linkHandler: WindowsLinkHandler?
    private let shell: WindowsShellBus
    private let icons: WindowsFileIcons?
    private let thumbnails: WindowsFileThumbnails?
    private let events: WindowsSessionEvents?
    private let processShell: WindowsProcessShell?
    private let downloadMark: WindowsDownloadMark?
    private let base: PlatformWorkspace
    private let deliver: (@escaping () -> Void) -> Void

    public init(
        shell: WindowsShellBus,
        events: WindowsSessionEvents? = nil,
        base: PlatformWorkspace,
        fileIcons: WindowsFileIconShell? = WindowsWorkspace.systemFileIcons(),
        processShell: WindowsProcessShell? = nil,
        thumbnails: WindowsFileThumbnails? = nil,
        downloadMark: WindowsDownloadMark? = .system,
        deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    ) {
        self.shell = shell
        icons = fileIcons.map(WindowsFileIcons.init)
        self.thumbnails = thumbnails
        self.events = events
        self.processShell = processShell
        self.downloadMark = downloadMark
        self.base = base
        self.deliver = deliver
    }

    @discardableResult
    public func open(_ url: URL) -> Bool {
        if url.isFileURL {
            guard let path = WindowsFilePath.windowsPath(from: url) else { return false }
            return shell.openFile(path)
        }
        guard let uri = Self.validExternalURI(from: url) else { return false }
        return shell.openURI(uri)
    }

    @discardableResult
    public func openCapturePrivacySettings(for device: PlatformCaptureDevice) -> Bool {
        switch device {
        case .audio: return openSettingsPage(.microphone)
        case .video: return openSettingsPage(.camera)
        }
    }

    @discardableResult
    public func openSettingsPage(_ page: PlatformSettingsPage) -> Bool {
        switch page {
        case .notifications: return shell.openURI("ms-settings:notifications")
        case .microphone: return shell.openURI("ms-settings:privacy-microphone")
        case .camera: return shell.openURI("ms-settings:privacy-webcam")
        }
    }

    public func open(_ urls: [URL], withApplicationAt application: URL) {
        if application.scheme?.lowercased() == WindowsBrowser.scheme {
            guard let bus = shell as? WindowsBrowserShell,
                  let browser = WindowsBrowser(application: application, shell: bus) else { return }
            for url in urls {
                if let file = WindowsBrowser.fileURI(url) {
                    bus.openBrowserItem(file, progID: browser.progID)
                } else if WindowsBrowser.webScheme(url) != nil, let link = Self.validExternalURI(from: url) {
                    bus.openBrowserItem(link, progID: browser.progID)
                }
            }
            return
        }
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
        typealias PathKey = [UInt16]
        var folderOrder: [PathKey] = []
        var canonicalFolders: [PathKey: String] = [:]
        var grouped: [PathKey: [String]] = [:]
        var seenFiles: [PathKey: Set<PathKey>] = [:]

        for url in urls {
            guard let path = WindowsFilePath.windowsPath(from: url),
                  let folder = Self.parentFolder(of: path) else { continue }
            let folderKey = PathKey(folder.lowercased().utf16)
            if canonicalFolders[folderKey] == nil {
                canonicalFolders[folderKey] = folder
                folderOrder.append(folderKey)
            }
            let fileKey = PathKey(path.lowercased().utf16)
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
            guard let path = WindowsFilePath.windowsPath(from: url), Self.isRecyclable(path) else {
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

    public func trash(_ item: URL) throws -> URL? {
        guard let path = WindowsFilePath.windowsPath(from: item), Self.isRecyclable(path) else { throw WindowsWorkspaceError.invalidPath }
        let finished = DispatchSemaphore(value: 0)
        var result: Result<[String: String], Error> = .failure(WindowsWorkspaceError.recycleFailed)
        shell.recycle([path]) {
            result = $0
            finished.signal()
        }
        finished.wait()
        return try result.get()[path].flatMap(Self.fileURL)
    }

    public var isScreenLocked: Bool? { events?.isScreenLocked ?? base.isScreenLocked }

    public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        if let events {
            return events.observe(event, handler)
        }
        return base.observe(event, handler)
    }

    public func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        guard let processShell else { return base.runningApplication(processIdentifier: processIdentifier) }
        return WindowsRunningApplication(processIdentifier: processIdentifier, shell: processShell)
    }

    public var frontmostApplication: PlatformRunningApplication? {
        guard let processShell else { return base.frontmostApplication }
        guard let window = processShell.foregroundWindow(), window.handle != 0, window.processIdentifier > 0 else { return nil }
        return WindowsRunningApplication(processIdentifier: window.processIdentifier, shell: processShell, foreground: window)
    }
    public func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { base.setIcon(image, forFile: path) }
    public func markDownloaded(_ file: URL) {
        guard let downloadMark else { return base.markDownloaded(file) }
        downloadMark.apply(to: file)
    }

    public func urlForApplication(withBundleIdentifier id: String) -> URL? { base.urlForApplication(withBundleIdentifier: id) }
    public func urlForApplication(toOpen url: URL) -> URL? {
        if let bus = shell as? WindowsBrowserShell, Self.validExternalURI(from: url) != nil,
           let scheme = WindowsBrowser.webScheme(url), let browser = WindowsBrowser(webScheme: scheme, shell: bus) {
            return browser.application
        }
        return base.urlForApplication(toOpen: url)
    }
    public func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? {
        guard let icons else { return base.iconImage(forFile: path, pixelSize: pixelSize) }
        let nativePath = path.replacingOccurrences(of: "/", with: "\\")
        guard let path = Self.normalizeWindowsPath(nativePath), WindowsFilePath.isLocalItem(path) else { return nil }
        return icons.image(path: path, size: pixelSize)
    }

    public func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> PlatformImage? {
        guard let icons else { return base.iconImage(forFileExtension: ext, pixelSize: pixelSize) }
        return icons.image(fileExtension: ext, size: pixelSize)
    }

    public func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        guard let thumbnails else { return base.thumbnail(for: url, size: size, scale: scale, completion: completion) }
        let path = WindowsFilePath.windowsPath(from: url).flatMap { WindowsFilePath.isLocalItem($0) ? $0 : nil }
        thumbnails.thumbnail(forPath: path, size: size, scale: scale) { [deliver] image in deliver { completion(image) } }
    }

    public func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {
        base.launchApplication(at: url, activates: activates, addsToRecentItems: addsToRecentItems)
    }

    public func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let linkHandler else { return base.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
        linkHandler.register(scheme: scheme)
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
        return WindowsFilePath.validWindowsPath(path) ? path : nil
    }

    private static func isRecyclable(_ path: String) -> Bool {
        if path.hasPrefix("\\\\") {
            let parts = path.unicodeScalars.dropFirst(2).split(separator: "\\", maxSplits: 2, omittingEmptySubsequences: false)
            return parts.count == 3 && !parts[2].isEmpty
        }
        return path.utf8.count > 3
    }

    private static func parentFolder(of path: String) -> String? {
        let scalars = path.unicodeScalars
        guard let slash = scalars.lastIndex(of: "\\") else { return nil }
        if path.hasPrefix("\\\\") {
            let parts = scalars.dropFirst(2).split(separator: "\\", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 3 else { return path }
        } else if slash == scalars.index(scalars.startIndex, offsetBy: 2) {
            return String(scalars.prefix(3))
        }
        return String(scalars[..<slash])
    }

    private static func fileURL(from rawPath: String) -> URL? {
        guard let path = normalizeWindowsPath(rawPath) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)
    }
}
