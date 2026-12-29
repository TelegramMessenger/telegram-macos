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

public final class WindowsWorkspace: DesktopWorkspace {
    public var linkHandler: WindowsLinkHandler?
    private let shell: WindowsShellBus
    private let icons: WindowsFileIcons?
    private let thumbnails: WindowsFileThumbnails?
    private let processShell: WindowsProcessShell?
    private let downloadMark: WindowsDownloadMark?

    public init(shell: WindowsShellBus, events: WindowsSessionEvents? = nil, base: PlatformWorkspace,
                fileIcons: WindowsFileIconShell? = WindowsWorkspace.systemFileIcons(),
                processShell: WindowsProcessShell? = nil, thumbnails: WindowsFileThumbnails? = nil,
                downloadMark: WindowsDownloadMark? = .system,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.shell = shell
        icons = fileIcons.map(WindowsFileIcons.init)
        self.thumbnails = thumbnails
        self.processShell = processShell
        self.downloadMark = downloadMark
        super.init(base: base, browserScheme: "windows-browser", sessionEvents: events, deliver: deliver)
    }

    public override func openLocalFile(_ url: URL) -> Bool { WindowsFilePath.windowsPath(from: url).map(shell.openFile) ?? false }
    public override func openURI(_ uri: String) -> Bool { shell.openURI(uri) }
    public override func openDocumentOrReveal(_ file: URL) {
        DispatchQueue.global(qos: .userInitiated).async { super.openDocumentOrReveal(file) }
    }

    public override func openDocument(_ file: URL) -> Bool { !". ".contains(file.lastPathComponent.suffix(1)) && downloadMark?.isMarked(file) == true && super.openDocument(file) }

    private static let settings: [PlatformSettingsPage: String] = [
        .notifications: "notifications", .microphone: "privacy-microphone", .camera: "privacy-webcam",
        .speechRecognition: "privacy-speech", .storage: "storagesense",
    ]

    @discardableResult
    public override func openSettings(_ page: PlatformSettingsPage) -> Bool {
        Self.settings[page].map { shell.openURI("ms-settings:" + $0) } ?? false
    }

    public override func openWithBrowser(_ urls: [URL], application: URL) {
        guard let bus = shell as? WindowsBrowserShell, let browser = currentBrowser(application, lookup: bus.browserID) else { return }
        for url in urls {
            if let file = Self.fileURI(url) { bus.openBrowserItem(file, progID: browser) }
            else if Self.webScheme(url) != nil, let link = Self.validExternalURI(from: url) { bus.openBrowserItem(link, progID: browser) }
        }
    }

    @discardableResult
    public override func openFile(_ path: String) -> Bool { WindowsFilePath.normalizeReturnedPath(path, trimmingTrailingSeparator: true).map(shell.openFile) ?? false }

    public override func activateFileViewerSelecting(_ urls: [URL]) {
        let groups = Self.groupFileViewerItems(urls, item: WindowsFilePath.windowsPath(from:), folder: Self.parentFolder(of:), key: { Array($0.lowercased().utf16) })
        for group in groups where !shell.revealItems(group.items, inFolder: group.folder) { shell.openFolder(group.folder) }
    }

    public override func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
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

    public override func trash(_ item: URL) throws -> URL? {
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

    public override func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        processShell.map { WindowsRunningApplication.make(processIdentifier: processIdentifier, shell: $0) } ?? super.runningApplication(processIdentifier: processIdentifier)
    }

    public override var frontmostApplication: PlatformRunningApplication? {
        guard let processShell else { return super.frontmostApplication }
        guard let window = processShell.foregroundWindow(), window.handle != 0, window.processIdentifier > 0 else { return nil }
        return WindowsRunningApplication.make(processIdentifier: window.processIdentifier, shell: processShell, foreground: window)
    }

    public override func markDownloaded(_ file: URL) {
        guard let downloadMark else { return super.markDownloaded(file) }
        downloadMark.apply(to: file)
    }

    public override func urlForApplication(toOpen url: URL) -> URL? {
        if let bus = shell as? WindowsBrowserShell, Self.validExternalURI(from: url) != nil,
           let scheme = Self.webScheme(url), let browser = browserApplication(scheme, lookup: bus.browserID) {
            return browser
        }
        return super.urlForApplication(toOpen: url)
    }

    public override func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? {
        guard let icons else { return super.iconImage(forFile: path, pixelSize: pixelSize) }
        let nativePath = path.replacingOccurrences(of: "/", with: "\\")
        guard let path = WindowsFilePath.normalizeReturnedPath(nativePath, trimmingTrailingSeparator: true), WindowsFilePath.isLocalItem(path) else { return nil }
        return icons.image(path: path, size: pixelSize)
    }

    public override func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> PlatformImage? {
        guard let icons else { return super.iconImage(forFileExtension: ext, pixelSize: pixelSize) }
        return icons.image(fileExtension: ext, size: pixelSize)
    }

    public override func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        guard let thumbnails else { return super.thumbnail(for: url, size: size, scale: scale, completion: completion) }
        let path = WindowsFilePath.windowsPath(from: url).flatMap { WindowsFilePath.isLocalItem($0) ? $0 : nil }
        let deliver = self.deliver
        thumbnails.thumbnail(forPath: path, size: size, scale: scale) { image in deliver { completion(image) } }
    }

    public override func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let linkHandler else { return super.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
        linkHandler.register(scheme: scheme)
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
        guard let path = WindowsFilePath.normalizeReturnedPath(rawPath, trimmingTrailingSeparator: true) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)
    }
}
