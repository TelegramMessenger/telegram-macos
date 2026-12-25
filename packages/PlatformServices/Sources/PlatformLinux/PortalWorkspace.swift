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

public final class PortalWorkspace: PlatformWorkspace {
    public var linkHandler: DesktopLinkHandler?
    let fileViewer = DispatchQueue(label: "org.telegram.file-viewer", qos: .userInitiated)
    private let bus: PortalWorkspaceBus
    private let base: PlatformWorkspace
    private let processShell: LinuxProcessShell?
    private let sessionEvents: DesktopSessionEvents?
    private let thumbnails: LinuxFileThumbnails?
    private let programs: LinuxProgramStarter
    private let desktops: [String]
    #if os(Linux)
    private let trash: DesktopTrash
    private let trashQueue: DispatchQueue
    private let deliver: (@escaping () -> Void) -> Void
    #endif

    public convenience init(bus: PortalWorkspaceBus, base: PlatformWorkspace, processShell: LinuxProcessShell? = nil,
                            sessionEvents: DesktopSessionEvents? = nil,
                            deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                            programs: LinuxProgramStarter = LinuxProcessStarter(), desktops: [String] = LinuxSettingsCommand.desktops()) {
        let thumbnails = (bus as? LinuxThumbnailBus).map { LinuxFileThumbnails(bus: $0, deliver: deliver) }
        self.init(bus: bus, base: base, processShell: processShell, sessionEvents: sessionEvents, thumbnails: thumbnails, deliver: deliver,
                  programs: programs, desktops: desktops)
    }

    init(bus: PortalWorkspaceBus, base: PlatformWorkspace, processShell: LinuxProcessShell? = nil,
         sessionEvents: DesktopSessionEvents? = nil, thumbnails: LinuxFileThumbnails?,
         dataDirectory: String? = nil, trashQueue: DispatchQueue? = nil,
         deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
         programs: LinuxProgramStarter = LinuxProcessStarter(), desktops: [String] = LinuxSettingsCommand.desktops()) {
        self.programs = programs
        self.desktops = desktops
        #if os(Linux)
        self.trash = dataDirectory.map { DesktopTrash(dataDirectory: $0, userID: UInt32(geteuid())) } ?? DesktopTrash()
        self.trashQueue = trashQueue ?? DispatchQueue(label: "org.telegram.trash", qos: .userInitiated)
        self.deliver = deliver
        #endif
        self.processShell = processShell
        self.sessionEvents = sessionEvents
        self.thumbnails = thumbnails
        self.bus = bus
        self.base = base
    }

    @discardableResult public func open(_ url: URL) -> Bool {
        if url.isFileURL {
            guard let path = Self.localPath(url) else { return false }
            return bus.openFile(path)
        }
        switch url.scheme?.lowercased() {
        case "http", "https": guard url.host?.isEmpty == false else { return false }
        case "mailto", "tel": guard URLComponents(string: url.absoluteString)?.percentEncodedPath.isEmpty == false else { return false }
        default: return false
        }
        return bus.openURI(url.absoluteString)
    }

    @discardableResult public func openSettingsPage(_ page: PlatformSettingsPage) -> Bool {
        guard let command = LinuxSettingsCommand.command(for: page, desktops: desktops) else { return false }
        return command.programs.contains { programs.start($0, arguments: command.arguments) }
    }

    @discardableResult public func openCapturePrivacySettings(for device: PlatformCaptureDevice) -> Bool {
        openSettingsPage(device == .audio ? .microphone : .camera)
    }

    public func open(_ urls: [URL], withApplicationAt application: URL) {
        if application.scheme?.lowercased() == LinuxBrowser.scheme {
            guard let browser = bus as? LinuxBrowserBus,
                  let target = LinuxBrowser.resolve(application, on: browser) else { return }
            let uris = urls.compactMap { url -> String? in
                if LinuxBrowser.webScheme(url) != nil { return url.absoluteString }
                guard let path = Self.localPath(url, allowDirectory: false),
                      !url.absoluteString.lowercased().contains("%2f") else { return nil }
                return URL(fileURLWithPath: path).absoluteString
            }
            if !uris.isEmpty { browser.openBrowser(target, uris: uris) }
            return
        }
        for url in urls { open(url) }
    }

    public func openFile(_ path: String) -> Bool {
        guard !path.isEmpty, !path.contains("\0") else { return false }
        return open(URL(fileURLWithPath: path))
    }

    public func activateFileViewerSelecting(_ urls: [URL]) {
        let files = urls.compactMap { Self.localPath($0) }.map { URL(fileURLWithPath: $0) }
        guard !files.isEmpty else { return }
        fileViewer.async { [bus] in
            guard !bus.showItems(files.map(\.absoluteString)) else { return }
            var folders = Set<URL>()
            for file in files where folders.insert(file.deletingLastPathComponent()).inserted {
                bus.openDirectory(containing: file.path)
            }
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

    public func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? {
        guard let shell = processShell else { return base.runningApplication(processIdentifier: processIdentifier) }
        return LinuxRunningApplication(pid: processIdentifier, shell: shell)
    }

    public var frontmostApplication: PlatformRunningApplication? {
        guard let shell = processShell else { return base.frontmostApplication }
        return shell.frontmostPID.flatMap { runningApplication(processIdentifier: $0) }
    }

    public func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { base.setIcon(image, forFile: path) }
    public func urlForApplication(withBundleIdentifier id: String) -> URL? { base.urlForApplication(withBundleIdentifier: id) }
    public func urlForApplication(toOpen url: URL) -> URL? {
        if let browser = bus as? LinuxBrowserBus, let scheme = LinuxBrowser.webScheme(url),
           let target = LinuxBrowser.lookup(scheme, on: browser) { return target }
        return base.urlForApplication(toOpen: url)
    }
    public func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? {
        guard let theme = bus as? LinuxFileIconBus else { return base.iconImage(forFile: path, pixelSize: pixelSize) }
        return LinuxFileIcons.image(for: .path(path), size: pixelSize, theme: theme, load: theme.loadIcon)
    }

    public func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> PlatformImage? {
        guard let theme = bus as? LinuxFileIconBus else { return base.iconImage(forFileExtension: ext, pixelSize: pixelSize) }
        return LinuxFileIcons.image(for: .fileExtension(ext), size: pixelSize, theme: theme, load: theme.loadIcon)
    }
    public func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) {
        guard let thumbnails else { return base.thumbnail(for: url, size: size, scale: scale, completion: completion) }
        thumbnails.thumbnail(forPath: Self.localPath(url, allowDirectory: false), size: size, scale: scale, completion: completion)
    }
    public func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) {
        #if os(Linux)
        trashQueue.async { [trash, deliver] in
            trash.recycle(urls) { moved, error in
                if let completion { deliver { completion(moved, error) } }
            }
        }
        #else
        base.recycle(urls, completion: completion)
        #endif
    }
    public func trash(_ item: URL) throws -> URL? {
        #if os(Linux)
        return try trash.trash(item)
        #else
        return try base.trash(item)
        #endif
    }
    public func markDownloaded(_ file: URL) { base.markDownloaded(file) }
    public func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) {
        base.launchApplication(at: url, activates: activates, addsToRecentItems: addsToRecentItems)
    }
    public func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) {
        guard let linkHandler = linkHandler else { return base.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
        linkHandler.register(scheme: scheme)
    }
    public var isScreenLocked: Bool? { sessionEvents?.isScreenLocked ?? base.isScreenLocked }
    public func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation {
        sessionEvents?.observe(event, handler) ?? base.observe(event, handler)
    }
}
