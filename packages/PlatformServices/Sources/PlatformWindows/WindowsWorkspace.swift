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
    private let downloadMark: WindowsDownloadMark?

    public init(shell: WindowsShellBus, events: WindowsSessionEvents? = nil, base: PlatformWorkspace,
                downloadMark: WindowsDownloadMark? = .system,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.shell = shell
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

    public override func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let linkHandler else { return super.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
        linkHandler.register(scheme: scheme)
    }
}
