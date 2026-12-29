import Dispatch
import Foundation

open class DesktopWorkspace: PlatformWorkspace {
    private let base: PlatformWorkspace
    private let browserScheme: String?
    private let sessionEvents: DesktopSessionSource?
    public let deliver: (@escaping () -> Void) -> Void

    public init(base: PlatformWorkspace, browserScheme: String? = nil, sessionEvents: DesktopSessionSource? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.base = base
        self.browserScheme = browserScheme
        self.sessionEvents = sessionEvents
        self.deliver = deliver
    }

    public static func validExternalURI(from url: URL) -> String? {
        let string = url.absoluteString
        guard !string.isEmpty, !string.utf8.contains(where: { $0 < 32 || $0 == 127 }),
              !string.contains(where: \.isWhitespace), !string.contains("%00") else { return nil }
        switch url.scheme?.lowercased() {
        case "http", "https": guard url.host?.isEmpty == false else { return nil }
        case "mailto", "tel": guard URLComponents(string: string)?.percentEncodedPath.isEmpty == false else { return nil }
        default: return nil
        }
        return string
    }

    package static func webScheme(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return scheme
    }

    package func browserApplication(_ scheme: String, lookup: (String) -> String?) -> URL? {
        guard let browserScheme, scheme == "http" || scheme == "https", let id = lookup(scheme) else { return nil }
        return URL(string: "\(browserScheme)://\(scheme)/\(id)")
    }

    package func currentBrowser(_ application: URL, lookup: (String) -> String?) -> String? {
        guard let scheme = application.host?.lowercased(), let current = browserApplication(scheme, lookup: lookup),
              var parts = URLComponents(url: application, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = scheme
        return parts.url == current ? current.lastPathComponent : nil
    }

    package static func isLocalFileURL(_ url: URL, requiresLeadingSlash: Bool = true) -> Bool {
        guard url.isFileURL, ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil else { return false }
        guard !requiresLeadingSlash || url.path.unicodeScalars.first == "/" else { return false }
        return !url.path.isEmpty && !url.path.utf8.contains(0) && !url.absoluteString.contains("%00")
    }

    public static func groupFileViewerItems(_ urls: [URL], item: (URL) -> String?, folder: (String) -> String?,
                                            key: (String) -> [UInt16] = { Array($0.utf16) }) -> [(folder: String, items: [String])] {
        var order: [[UInt16]] = [], folders: [[UInt16]: String] = [:], items: [[UInt16]: [String]] = [:], seen: [[UInt16]: Set<[UInt16]>] = [:]
        for url in urls {
            guard let path = item(url), let parent = folder(path) else { continue }
            let folderKey = key(parent)
            if folders[folderKey] == nil { folders[folderKey] = parent; order.append(folderKey) }
            if seen[folderKey, default: []].insert(key(path)).inserted { items[folderKey, default: []].append(path) }
        }
        return order.compactMap { k in folders[k].flatMap { p in items[k].map { (folder: p, items: $0) } } }
    }

    @discardableResult public final func open(_ url: URL) -> Bool {
        url.isFileURL ? openLocalFile(url) : Self.validExternalURI(from: url).map(openURI) ?? false
    }

    public final func open(_ urls: [URL], withApplicationAt application: URL) {
        if let browserScheme, application.scheme?.lowercased() == browserScheme { return openWithBrowser(urls, application: application) }
        for url in urls { _ = open(url) }
    }

    open func openDocumentOrReveal(_ file: URL) {
        let type = try? FileManager.default.attributesOfItem(atPath: file.path)[.type] as? FileAttributeType
        if type != .typeRegular || !openDocument(file) { activateFileViewerSelecting([file]) }
    }

    open func openDocument(_ file: URL) -> Bool { PlatformDownloadName.isDocument(file.lastPathComponent) && open(file) }
    open func openLocalFile(_ url: URL) -> Bool { base.open(url) }
    open func openURI(_ uri: String) -> Bool { false }
    open func openWithBrowser(_ urls: [URL], application: URL) {}
    @discardableResult open func openSettings(_ page: PlatformSettingsPage) -> Bool { base.openSettings(page) }
    @discardableResult open func openFile(_ path: String) -> Bool { base.openFile(path) }
    open func activateFileViewerSelecting(_ urls: [URL]) { base.activateFileViewerSelecting(urls) }
    open func runningApplication(processIdentifier: Int32) -> PlatformRunningApplication? { base.runningApplication(processIdentifier: processIdentifier) }
    open var frontmostApplication: PlatformRunningApplication? { base.frontmostApplication }
    open func setIcon(_ image: PlatformApplicationIcon?, forFile path: String) -> Bool { base.setIcon(image, forFile: path) }
    open func urlForApplication(withBundleIdentifier id: String) -> URL? { base.urlForApplication(withBundleIdentifier: id) }
    open func urlForApplication(toOpen url: URL) -> URL? { base.urlForApplication(toOpen: url) }
    open func iconImage(forFile path: String, pixelSize: CGSize) -> PlatformImage? { base.iconImage(forFile: path, pixelSize: pixelSize) }
    open func iconImage(forFileExtension ext: String, pixelSize: CGSize) -> PlatformImage? { base.iconImage(forFileExtension: ext, pixelSize: pixelSize) }
    open func thumbnail(for url: URL, size: CGSize, scale: CGFloat, completion: @escaping (PlatformImage?) -> Void) { base.thumbnail(for: url, size: size, scale: scale, completion: completion) }
    open func recycle(_ urls: [URL], completion: (([URL: URL], Error?) -> Void)?) { base.recycle(urls, completion: completion) }
    open func trash(_ item: URL) throws -> URL? { try base.trash(item) }
    open func markDownloaded(_ file: URL) { base.markDownloaded(file) }
    open func launchApplication(at url: URL, activates: Bool, addsToRecentItems: Bool) { base.launchApplication(at: url, activates: activates, addsToRecentItems: addsToRecentItems) }
    open func becomeDefaultApplication(toOpenURLsWithScheme scheme: String) { base.becomeDefaultApplication(toOpenURLsWithScheme: scheme) }
    open var isScreenLocked: Bool? { sessionEvents?.isScreenLocked ?? base.isScreenLocked }
    open func observe(_ event: PlatformWorkspaceEvent, _ handler: @escaping () -> Void) -> PlatformObservation { sessionEvents?.observe(event, handler) ?? base.observe(event, handler) }
}
