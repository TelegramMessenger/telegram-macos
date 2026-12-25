import ApiCredentials
import Foundation
import FoundationUtils
import Localization
import LoomCore
import LoomSignalBridge
import LoomUI
import PlatformServices
import Postbox
import Strings
import TelegramContext

public final class TelegramStart {
    public struct LinksHandedOver: Error {}

    public static let size = CGSize(width: 900, height: 640)

    public let window: PortableWindow
    public var unopened: String? { app?.unopened }
    private let screenScale = StartScale(frame: .zero)
    private var app: StartApp?
    private var lock: StartLock?
    private var waiting: [(StartApp) -> Void] = []

    public static var home: URL { StartFolder.home }
    public static var hasOwnFolder: Bool { StartFolder.name != nil }

    static func isLink(_ argument: String) -> Bool { argument.lowercased().hasPrefix("tg:") }

    public static func takeMarkedLinks(from arguments: inout [String]) -> [String] {
        guard let mark = arguments.firstIndex(of: "--") else { return [] }
        defer { arguments.removeSubrange(mark...) }
        return arguments[(mark + 1)...].filter(isLink)
    }

    public static func takeLinks(from arguments: inout [String]) -> [String] {
        guard let first = arguments.first, isLink(first) else { return [] }
        return [arguments.removeFirst()]
    }

    public init(folder: URL, size: CGSize, isDark: Bool? = nil, usesTestServers: Bool = true, links: [String] = [], warn: @escaping (String) -> Void) throws {
        ApiEnvironment.ownFolder = folder
        DateUtils.setDateLocalizationFunc { _NSLocalizedString($0) }
        let folder = try StartFolder(folder, links: links, warn: warn), language = AppLanguage(in: folder.url)
        System.updateScaleFactor(Platform.current.screens.main?.backingScaleFactor ?? System.backingScale)
        window = PortableWindow(size: size)
        window.backingScaleFactor = System.backingScale
        window.root.addSubview(screenScale)
        let hide = { Platform.current.application.hide() }
        var menuKeys: [KeyboardKey: () -> Void] = [.Q: { Platform.current.application.terminate() }, .M: hide]
        #if os(macOS)
        menuKeys[.H] = hide
        #endif
        StartMenuKeys.install(menuKeys, in: window)
        let open = { [unowned self] (encryption: ValueBoxEncryptionParameters) in
            let app = StartApp(folder, encryption: encryption, window: window, scale: screenScale.scale, isDark: isDark, usesTestServers: usesTestServers, language: language, warn: warn)
            self.app = app
            waiting.forEach { $0(app) }
            waiting = []
            lock?.close()
            lock = nil
        }
        if let encryption = folder.encryption { open(encryption) } else { lock = StartLock(folder, window: window, isDark: isDark, warn: warn, opened: open) }
    }

    public func start(first screen: String? = nil, state: [String: Value] = [:], sample: String? = nil) {
        whenOpen { $0.start(first: screen, state: state, sample: sample) }
    }

    public func open(_ id: String, state: [String: Value] = [:]) -> Bool {
        if let app { return app.open(id, state: state) }
        whenOpen { _ = $0.open(id, state: state) }
        return true
    }

    #if DEBUG
    public func openEveryPage(of list: URL) throws {
        let pages = try String(contentsOf: list, encoding: .utf8)
        whenOpen { $0.openEveryPage(of: pages) }
    }
    #endif

    private func whenOpen(_ action: @escaping (StartApp) -> Void) {
        if let app { action(app) } else { waiting.append(action) }
    }

    public func finish() { app?.finish() }
}
