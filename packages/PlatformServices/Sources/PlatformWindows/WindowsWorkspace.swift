import Dispatch
import Foundation
import PlatformServices

public protocol WindowsParentWindow: AnyObject {
    var windowHandle: UInt64 { get }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation
}

public enum WindowsWorkspaceError: Error, Equatable {
    case invalidPath
    case recycleFailed
}

public protocol WindowsShellBus: AnyObject {
    func openURI(_ uri: String) -> Bool
    func openFile(_ path: String) -> Bool
}

public final class WindowsWorkspace: DesktopWorkspace {
    public var linkHandler: WindowsLinkHandler?
    private let shell: WindowsShellBus
    private let icons: WindowsFileIcons?
    private let processShell: WindowsProcessShell?
    private let downloadMark: WindowsDownloadMark?

    public init(shell: WindowsShellBus, events: WindowsSessionEvents? = nil, base: PlatformWorkspace,
                fileIcons: WindowsFileIconShell? = WindowsWorkspace.systemFileIcons(),
                processShell: WindowsProcessShell? = nil,
                downloadMark: WindowsDownloadMark? = .system,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.shell = shell
        icons = fileIcons.map(WindowsFileIcons.init)
        self.processShell = processShell
        self.downloadMark = downloadMark
        super.init(base: base, browserScheme: "windows-browser", sessionEvents: events, deliver: deliver)
    }

    public override func openLocalFile(_ url: URL) -> Bool { WindowsFilePath.windowsPath(from: url).map(shell.openFile) ?? false }
    public override func openURI(_ uri: String) -> Bool { shell.openURI(uri) }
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

    public override func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let linkHandler else { return super.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
        linkHandler.register(scheme: scheme)
    }
}
