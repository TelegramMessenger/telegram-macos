import InAppSettings
import ApiCredentials
import AppUpdates
import AppWiring
import FeatureScreensUI
import Foundation
import ImageDecodeXPC
import LoomApp
import LoomSignalBridge
import PlatformServices
import TelegramContext
import TelegramCore
import WindowChrome

public final class TelegramStart {
    public struct LinksHandedOver: Error {}
    public struct NewerProfile: Error {}

    public static let size = CGSize(width: 900, height: 640)

    public let window: PortableWindow
    private let folder: StartFolder
    public var unopened: String? { app?.unopened }
    private lazy var screenScale = StartScale(frame: .zero)
    private let updates = StartUpdates { Platform.current.application.terminate() }
    private let warn: (String) -> Void
    private(set) var app: StartApp?
    private var lock: StartLock?
    private(set) var recovery: CrashRecoveryWindowController?
    private var waiting: [(StartApp) -> Void] = []

    public static var home: URL { StartFolder.home }
    public static var hasOwnFolder: Bool { StartFolder.name != nil }

    static func minimumSize(for size: CGSize, on screens: [PlatformScreen] = Platform.current.screens.all,
                            minimum: CGSize = WindowColumns.minimumSize, titleBar: CGFloat = 32) -> CGSize {
        CGSize(width: min(size.width, minimum.width, (screens.lazy.map(\.visibleFrame.width).min() ?? .infinity) / 2),
               height: min(size.height, minimum.height, (screens.lazy.map(\.visibleFrame.height).min() ?? .infinity) / 2 - titleBar))
    }

    public static func takeMarkedLinks(from arguments: inout [String]) -> [String] {
        guard let mark = arguments.firstIndex(of: "--") else { return [] }
        defer { arguments.removeSubrange(mark...) }
        return arguments[(mark + 1)...].filter(AppLinks.accepts)
    }

    public static func takeLinks(from arguments: inout [String]) -> [String] {
        guard let first = arguments.first, AppLinks.accepts(first) else { return [] }
        return [arguments.removeFirst()]
    }

    public static func restartArguments(_ arguments: [String], links: [String]) -> [String] {
        arguments.prefix { !["--", "--share"].contains($0) }.filter { !links.contains($0) }
    }

    public static func retryArguments(_ options: [String], links: [String], files: [String]) -> [String] {
        if !files.isEmpty { return links + options + [PlatformShareEntry.option] + files }
        return links.isEmpty ? options : options + ["--"] + links
    }

    public static func installsUpdate(_ arguments: [String], warn: (String) -> Void) -> Bool {
        guard arguments.first == UpdateInstallation.argument else { return false }
        do { try StartUpdates.installation.replaceAndRestart(restartArguments(Array(arguments.dropFirst()), links: [])) } catch { warn("The update isn't installed: \(error.localizedDescription)") }
        return true
    }

    public init(folder: URL, size: CGSize, isDark: Bool? = nil, usesTestServers: Bool = true, mapTiles: String? = nil, links: [String] = [], files: [String] = [], activationToken: @escaping (String) -> Void = { _ in }, warn: @escaping (String) -> Void) throws {
        self.warn = warn
        ApiEnvironment.ownFolder = folder
        AppHooks.installTexts()
        let folder = try StartAccounts.opening(folder, warn: warn) { try StartFolder(folder, links: links, files: files, activationToken: activationToken, warn: warn) }, language = AppLanguage(in: folder.url)
        self.folder = folder
        DeviceSettings.prepareWindow(in: folder.url)
        System.updateScaleFactor(Platform.current.screens.main?.backingScaleFactor ?? System.backingScale)
        Platform.desktopMap = { MapPage(location: Platform.current.location, tiles: Platform.mapTiles) }
        if let mapTiles {
            if let server = Self.tileServer(mapTiles) { Platform.mapTiles = server.tiles } else { warn("The map stays empty, because \(mapTiles) isn't the address of a tile server") }
        }
        PortableWindow.menuKeys = { StartMenuKeys.install(in: $0) }
        window = PortableWindow(size: size)
        window.minSize = Self.minimumSize(for: size)
        window.backingScaleFactor = System.backingScale
        window.root.addSubview(screenScale)
        _ = AppInterfaceDirection.follow()
        let open = { [unowned self] (encryption: EngineValueBoxEncryptionParameters) in
            armCrashMarker(folder: folder.crashFolder)
            let app = StartApp(folder, encryption: encryption, window: window, scale: screenScale.scale, isDark: isDark, usesTestServers: usesTestServers, language: language, updates: updates, warn: warn)
            self.app = app
            waiting.forEach { $0(app) }
            waiting = []
            lock?.close()
            lock = nil
        }
        updates.start()
        _ = folder.arrivals.signal().start(next: { [weak self] in self?.received($0) })
        links.forEach { received(.link($0)) }
        if !files.isEmpty { folder.share.receive(files) }
        let resume = { [weak self] in
            guard let self else { return }
            recovery = nil
            if folder.encryption == nil { armCrashMarker(folder: folder.crashFolder) }
            let start = StartLock(folder, window: window, isDark: isDark, warn: warn, opened: open)
            lock = start
            start.start()
        }
        if folder.previousCrash?.isInstantCrash == true {
            StartLock.connect(window, isDark: isDark)
            recovery = CrashRecoveryWindowController(in: window, update: updates.recovery) { choice in
                guard choice == .resetLocalData else { return resume() }
                if folder.erase() { return AppLock.startOver() }
                warn("The local data in \(folder.url.path) can't be reset")
                resume()
            }
            if let content = recovery?.content.platformView {
                let bounds = window.root.bounds
                content.frame = CGRect(x: (bounds.width - content.frame.width) / 2, y: 0, width: content.frame.width, height: bounds.height)
                content.autoresizingMask = [.height, .minXMargin, .maxXMargin]
                window.root.addSubview(content)
                window.makeKeyAndOrderFront(nil)
                return
            }
        }
        resume()
    }

    private static func tileServer(_ address: String) -> DesktopMapTileServer? {
        let pictures = ImageDecodeClient.shared.uncached()
        return DesktopMapTileServer(address) { data, show in
            PlatformBlockObservation(pictures.decodeWithRetry(data, options: ImageDecodeOptions(maxPixelSize: 256)) { show($0?.raster) }.cancel)
        }
    }

    public func start(first screen: String? = nil, peer: Int? = nil, sample: String? = nil, story: Int64? = nil) {
        whenOpen { $0.start(first: screen, peer: peer, sample: sample, story: story) }
    }

    public func open(_ id: String, state: [String: Value] = [:]) -> Bool {
        if let app { return app.open(id, state: state) }
        whenOpen { _ = $0.open(id, state: state) }
        return true
    }

    #if DEBUG
    public func openEveryPage(of list: URL) throws {
        let list = try String(contentsOf: list, encoding: .utf8)
        whenOpen { $0.openEveryPage(of: list) }
    }
    #endif

    private func received(_ arrival: StartArrival) {
        let isLocked = app == nil && folder.encryption == nil
        whenOpen { $0.open(arrival, receivedWhileLocked: isLocked) }
    }

    private func whenOpen(_ action: @escaping (StartApp) -> Void) {
        if let app { action(app) } else { waiting.append(action) }
    }

    public static func disarmCrashReports() { disarmCrashMarker() }

    public func finish(restart arguments: [String] = []) {
        disarmCrashMarker()
        clearCrashMarker(folder: folder.crashFolder)
        app?.finish()
        do { try updates.installAfterExit(arguments) } catch { warn("The update isn't installed: \(error.localizedDescription)") }
    }
}
