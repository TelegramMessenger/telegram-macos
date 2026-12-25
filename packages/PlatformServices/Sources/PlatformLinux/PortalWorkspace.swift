import Foundation
import PlatformServices

public protocol PortalWorkspaceBus: AnyObject {
    func openURI(_ uri: String) -> Bool
    func openFile(_ path: String) -> Bool
    func showItems(_ uris: [String]) -> Bool
    func openDirectory(containing path: String)
}

public protocol LinuxFileIconBus: PortalWorkspaceBus, LinuxIconTheme {
    func loadIcon(_ icon: LinuxThemeIcon, pixels: Int) -> PlatformImage?
}

public final class PortalWorkspace: DesktopWorkspace {
    public var linkHandler: DesktopLinkHandler?
    let fileViewer = DispatchQueue(label: "org.telegram.file-viewer", qos: .userInitiated)
    var settingsDesktops = LinuxSettingsCommand.desktops(), programFolders = LinuxPrograms.folders
    private let bus: PortalWorkspaceBus
    private let processShell: LinuxProcessShell?
    private let thumbnails: LinuxFileThumbnails?
    #if os(Linux)
    private let trash: DesktopTrash
    private let trashQueue: DispatchQueue
    #endif

    public convenience init(bus: PortalWorkspaceBus, base: PlatformWorkspace, processShell: LinuxProcessShell? = nil,
                            sessionEvents: DesktopSessionEvents? = nil,
                            deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        let thumbnails = (bus as? LinuxThumbnailBus).map { LinuxFileThumbnails(bus: $0, deliver: deliver) }
        self.init(bus: bus, base: base, processShell: processShell, sessionEvents: sessionEvents, thumbnails: thumbnails, deliver: deliver)
    }

    init(bus: PortalWorkspaceBus, base: PlatformWorkspace, processShell: LinuxProcessShell? = nil,
         sessionEvents: DesktopSessionEvents? = nil, thumbnails: LinuxFileThumbnails?,
         dataDirectory: String? = nil, trashQueue: DispatchQueue? = nil,
         deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        #if os(Linux)
        self.trash = dataDirectory.map { DesktopTrash(dataDirectory: $0, userID: UInt32(geteuid())) } ?? DesktopTrash()
        self.trashQueue = trashQueue ?? DispatchQueue(label: "org.telegram.trash", qos: .userInitiated)
        #endif
        self.processShell = processShell
        self.thumbnails = thumbnails
        self.bus = bus
        super.init(base: base, browserScheme: LinuxBrowser.scheme, sessionEvents: sessionEvents, deliver: deliver)
    }

    @discardableResult public override func openSettingsPage(_ page: PlatformSettingsPage) -> Bool {
        LinuxSettingsCommand(page, desktops: settingsDesktops)?.start(in: programFolders) ?? false
    }

    public override func openLocalFile(_ url: URL) -> Bool { Self.localPath(url).map(bus.openFile) ?? false }
    public override func openURI(_ uri: String) -> Bool { bus.openURI(uri) }

    public override func openWithBrowser(_ urls: [URL], application: URL) {
        guard let browser = bus as? LinuxBrowserBus, let target = LinuxBrowser.resolve(application, on: browser) else { return }
        let uris = urls.compactMap { url -> String? in
            if LinuxBrowser.webScheme(url) != nil { return url.absoluteString }
            guard let path = Self.localPath(url, allowDirectory: false), !url.absoluteString.lowercased().contains("%2f") else { return nil }
            return URL(fileURLWithPath: path).absoluteString
        }
        if !uris.isEmpty { browser.openBrowser(target, uris: uris) }
    }

    @discardableResult public override func openFile(_ path: String) -> Bool {
        guard !path.isEmpty, !path.contains("\0") else { return false }
        return open(URL(fileURLWithPath: path))
    }

    public override func activateFileViewerSelecting(_ urls: [URL]) {
        let groups = Self.groupFileViewerItems(urls, item: { Self.localPath($0) }, folder: { URL(fileURLWithPath: $0).deletingLastPathComponent().path })
        guard !groups.isEmpty else { return }
        let uris = groups.flatMap(\.items).map { URL(fileURLWithPath: $0).absoluteString }
        fileViewer.async { [bus] in
            guard !bus.showItems(uris) else { return }
            for group in groups { if let first = group.items.first { bus.openDirectory(containing: first) } }
        }
    }

    static func isLocalFileURL(_ url: URL) -> Bool {
        url.isFileURL && ["", "localhost"].contains(url.host?.lowercased() ?? "")
            && url.user == nil && url.password == nil && url.port == nil && url.query == nil && url.fragment == nil
            && url.path.hasPrefix("/") && !url.absoluteString.contains("%00")
    }

    static func localPath(_ url: URL, allowDirectory: Bool = true) -> String? {
        guard isLocalFileURL(url),
              let type = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path)[.type] as? FileAttributeType,
              type == .typeRegular || (allowDirectory && type == .typeDirectory) else { return nil }
        return url.path
    }

    public override func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        processShell.map { LinuxRunningApplication.make(pid: processIdentifier, shell: $0) } ?? super.runningApplication(processIdentifier: processIdentifier)
    }

    public override var frontmostApplication: PlatformRunningApplication? {
        guard let shell = processShell else { return super.frontmostApplication }
        return shell.frontmostPID.flatMap { runningApplication(processIdentifier: $0) }
    }

    public override func urlForApplication(toOpen url: URL) -> URL? {
        if let browser = bus as? LinuxBrowserBus, let scheme = LinuxBrowser.webScheme(url),
           let target = LinuxBrowser.lookup(scheme, on: browser) { return target }
        return super.urlForApplication(toOpen: url)
    }

    public override func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? {
        guard let theme = bus as? LinuxFileIconBus else { return super.iconImage(forFile: path, pixelSize: pixelSize) }
        return LinuxFileIcons.image(for: .path(path), size: pixelSize, theme: theme, load: theme.loadIcon)
    }

    public override func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> PlatformImage? {
        guard let theme = bus as? LinuxFileIconBus else { return super.iconImage(forFileExtension: ext, pixelSize: pixelSize) }
        return LinuxFileIcons.image(for: .fileExtension(ext), size: pixelSize, theme: theme, load: theme.loadIcon)
    }

    public override func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        guard let thumbnails else { return super.thumbnail(for: url, size: size, scale: scale, completion: completion) }
        thumbnails.thumbnail(forPath: Self.localPath(url, allowDirectory: false), size: size, scale: scale, completion: completion)
    }

    #if os(Linux)
    public override func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
        let deliver = self.deliver
        trashQueue.async { [trash] in
            trash.recycle(urls) { moved, error in if let completion { deliver { completion(moved, error) } } }
        }
    }
    public override func trash(_ item: URL) throws -> URL? { try trash.trash(item) }
    #endif

    public override func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let linkHandler else { return super.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
        linkHandler.register(scheme: scheme)
    }
}
