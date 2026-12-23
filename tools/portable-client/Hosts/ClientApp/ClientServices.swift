import CLoomHost
import ClientPlatform
import Foundation
import IsolatedProcess
import PlatformServices
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

enum ClientServices {
    #if os(Linux)
    static func install() {
        ProcessIsolatedBackend.install { linux(helpers: $0, portal: HostPortal(), notifications: HostNotifications(), settings: HostSettings()) }
    }

    static func linux(helpers: IsolatedBackend = HeadlessIsolatedHelpers(), portal: (PortalBus & PortalWorkspaceBus)?, notifications: DesktopNotificationBus?, settings: PortalAppearanceBus? = nil) -> PlatformServicing {
        Platform.headless(isolatedHelpers: helpers, workspace: portal.map { PortalWorkspace(bus: $0, base: Platform.headless().workspace) },
                          notifications: notifications.map { DesktopNotificationCenter(bus: $0) }, filePanels: portal.map { PortalFilePanels(bus: $0) },
                          appearance: settings.map { PortalAppearance(bus: $0) })
    }
    #elseif os(Windows)
    static func install() {
        let pasteboard = WindowsPasteboard(Clipboard(NativeOwner()))
        Screen.copy = pasteboard.copyText
        ProcessIsolatedBackend.install { windows(helpers: $0, shell: HostShell(), displays: HostDisplays(), pasteboard: pasteboard, settings: HostSettings()) }
    }

    static func windows(helpers: IsolatedBackend = HeadlessIsolatedHelpers(), shell: WindowsShellBus, displays: WindowsDisplaySource, pasteboard: PlatformPasteboard? = nil,
                        settings: WindowsSettingsSource? = nil) -> PlatformServicing {
        Platform.headless(isolatedHelpers: helpers, workspace: WindowsWorkspace(shell: shell, base: Platform.headless().workspace),
                          pasteboard: pasteboard, screens: WindowsScreens(source: displays), appearance: settings.map { WindowsAppearanceCenter(source: $0) })
    }
    #else
    static func install() {}
    #endif
}

#if os(Linux)
private final class HostPortal: PortalBus, PortalWorkspaceBus {
    private let lock = NSLock()
    private var connected: HostPortalBus?
    private var bus: HostPortalBus? { lock.withLock { connected } }

    init() {
        DispatchQueue.global().async { [self] in
            let bus = HostPortalBus.connect()
            lock.withLock { connected = bus }
        }
    }

    var uniqueName: String { bus?.uniqueName ?? "" }
    func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation { bus?.onResponse(handle: handle, handler) ?? PlatformBlockObservation({}) }
    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation { bus?.onServiceLoss(handler) ?? PlatformBlockObservation({}) }
    func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) { bus.map { $0.send(request, reply: reply) } ?? reply(nil) }
    func close(handle: String) { bus?.close(handle: handle) }

    func openURI(_ uri: String) -> Bool { bus?.openURI(uri) == true }
    func openFile(_ path: String) -> Bool { bus?.openFile(path) == true }
    func openDirectory(containing path: String) { bus?.openDirectory(containing: path) }
    func showItems(_ uris: [String]) -> Bool { bus?.showItems(uris) == true }
}

private final class HostNotifications: DesktopNotificationBus {
    private var bus: HostNotificationBus? { .connect() }
    private var handler: ((DesktopNotificationSignal) -> Void)?
    private var observation: PlatformObservation?

    func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation {
        self.handler = handler
        return PlatformBlockObservation { [self] in observation?.cancel() }
    }

    func capabilities(_ reply: @escaping ([String]?) -> Void) {
        guard let bus else { return reply(nil) }
        observation = observation ?? handler.map(bus.observe)
        bus.capabilities(reply)
    }

    func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void) { bus.map { $0.notify(call, replaces: replaces, reply: reply) } ?? reply(nil) }
    func close(id: UInt32) { bus?.close(id: id) }
}

private final class HostSettings: PortalAppearanceBus {
    private static let lock = NSLock()
    private static var snapshot: PortalAppearanceSnapshot?
    private static var changed: ((PortalAppearanceSignal) -> Void)?

    init() {
        loom_settings_follow { scheme in
            let changed: ((PortalAppearanceSignal) -> Void)? = HostSettings.lock.withLock {
                HostSettings.snapshot = PortalAppearanceSnapshot(colorScheme: Int(scheme))
                return HostSettings.changed
            }
            changed?(.changed)
        }
    }

    func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(Self.lock.withLock { Self.snapshot }) }

    func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
        Self.lock.withLock { Self.changed = handler }
        return PlatformBlockObservation { HostSettings.lock.withLock { HostSettings.changed = nil } }
    }
}
#elseif os(Windows)
private final class HostSettings: WindowsSettingsSource {
    private static let lock = NSLock()
    private static var changed: (() -> Void)?

    func currentSettings() -> WindowsSystemSettingsSnapshot { WindowsSystemSettingsSnapshot(appsUseLightTheme: UInt32(exactly: client_light_theme())) }

    func observeChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        Self.lock.withLock { Self.changed = handler }
        client_theme_watch { HostSettings.lock.withLock { HostSettings.changed }?() }
        return PlatformBlockObservation { HostSettings.lock.withLock { HostSettings.changed = nil } }
    }
}

private final class HostShell: WindowsShellBus {
    private func open(_ target: String) -> Bool { client_shell_open(Array(target.utf16) + [0]) }

    func openURI(_ uri: String) -> Bool { open(uri) }
    func openFile(_ path: String) -> Bool { open(path) }
    func openFolder(_ folder: String) { _ = open(folder) }
    func revealItems(_ paths: [String], inFolder folder: String) -> Bool { false }
    func recycle(_ paths: [String], completion: @escaping (Result<[String: String], Error>) -> Void) { completion(.failure(WindowsWorkspaceError.recycleFailed)) }
}

private final class HostDisplays: WindowsDisplaySource {
    private static let lock = NSLock()
    private static var monitors: [WindowsMonitor] = []
    private static var changed: (() -> Void)?

    func currentMonitors() -> [WindowsMonitor] {
        Self.lock.withLock {
            Self.monitors = []
            loom_displays_list { path, display in
                HostDisplays.monitors.append(WindowsMonitor(
                    devicePath: String(cString: path),
                    bounds: WindowsRect(left: Int(display.left), top: Int(display.top), right: Int(display.right), bottom: Int(display.bottom)),
                    workArea: WindowsRect(left: Int(display.work_left), top: Int(display.work_top), right: Int(display.work_right), bottom: Int(display.work_bottom)),
                    dpi: Int(display.dpi), refreshRate: Double(display.refresh), isPrimary: display.primary))
            }
            return Self.monitors
        }
    }

    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        Self.changed = handler
        loom_displays_observe { HostDisplays.changed?() }
        return PlatformBlockObservation { HostDisplays.changed = nil }
    }
}
#endif
