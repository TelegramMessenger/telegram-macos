import Foundation
import PlatformServices

public protocol LinuxFileIconBus: LinuxIconTheme {
    func loadIcon(_ icon: LinuxThemeIcon, pixels: Int) -> PlatformImage?
}

public final class PortalWorkspace: DesktopWorkspace {
    private let bus: AnyObject
    private let processShell: LinuxProcessShell?
    private let thumbnails: LinuxFileThumbnails?

    public convenience init(bus: AnyObject, base: PlatformWorkspace, processShell: LinuxProcessShell? = nil,
                            deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        self.init(bus: bus, base: base, processShell: processShell, thumbnails: (bus as? LinuxThumbnailBus).map { LinuxFileThumbnails(bus: $0, deliver: deliver) })
    }

    init(bus: AnyObject, base: PlatformWorkspace, processShell: LinuxProcessShell? = nil, thumbnails: LinuxFileThumbnails?) {
        (self.bus, self.processShell, self.thumbnails) = (bus, processShell, thumbnails)
        super.init(base: base)
    }

    static func localPath(_ url: URL, allowDirectory: Bool = true) -> String? {
        guard DesktopWorkspace.isLocalFileURL(url),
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
}
