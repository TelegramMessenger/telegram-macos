import CLoomHost
import ClientNative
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
    static func program(_ file: URL? = Bundle.main.executableURL) -> String? {
        guard let file = file?.resolvingSymlinksInPath() else { return nil }
        let launcher = file.deletingLastPathComponent().appendingPathComponent("Telegram").path
        return FileManager.default.isExecutableFile(atPath: launcher) ? launcher : file.path
    }

    #if os(Linux)
    static func cameraSettings(sample: Bool) -> ClientCameraSettings {
        if sample { return ClientCameraSettings() }
        let services = Platform.current
        return ClientCameraSettings(devices: services.captureDevices, makeSession: services.makeCameraSession)
    }

    static var secrets: PlatformSecrets? { HostSecretBus.connect().map { SecretServiceSecrets(bus: $0) } ?? UnavailableSecrets() }
    static let idle = LinuxIdleTime(isWaylandSession: isWaylandSession(ProcessInfo.processInfo.environment), mutter: { UInt64(exactly: loom_idle_mutter()) },
                                    screenSaver: { UInt32(exactly: loom_idle_screen_saver()) })

    static func links(_ program: String) -> DesktopLinkHandler {
        let icon = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("app/icon.png").path
        return DesktopLinkHandler(executable: program, menuIcon: FileManager.default.fileExists(atPath: icon) ? icon : nil)
    }

    static func install() {
        let links = program().map(links)
        ProcessIsolatedBackend.install { linux(helpers: $0, portal: HostPortal(), notifications: HostNotifications(), settings: HostSettings(), links: links, idle: idle, network: HostConnectivity(), microphone: ClientMicrophone()) }
    }

    static func inputReceived() { idle.inputReceived() }

    static func isWaylandSession(_ environment: [String: String]) -> Bool {
        environment["XDG_SESSION_TYPE"] == "wayland" || environment["WAYLAND_DISPLAY"]?.isEmpty == false
    }

    static func linux(helpers: IsolatedBackend = HeadlessIsolatedHelpers(), portal: (PortalBus & PortalWorkspaceBus & PortalCameraBus)?, notifications: DesktopNotificationBus?, settings: PortalAppearanceBus? = nil,
                      links: DesktopLinkHandler? = nil, idle: LinuxIdleTime? = nil, network: PortalNetworkBus? = nil, microphone: LinuxMicrophoneBus? = nil,
                      camera: LinuxCameraHost? = nil) -> PlatformServicing {
        let workspace = portal.map { PortalWorkspace(bus: $0, base: Platform.headless().workspace) }
        workspace?.linkHandler = links
        let devices = LinuxCaptureDevices(microphone: microphone)
        let host = camera ?? HostCamera(portal: portal != nil)
        let permissions: PlatformCapturePermissions = portal.map { PortalCapturePermissions(bus: $0) } ?? HeadlessCapturePermissions()
        return Platform.headless(isolatedHelpers: helpers, workspace: workspace,
                                 notifications: notifications.map { DesktopNotificationCenter(bus: $0) }, filePanels: portal.map { PortalFilePanels(bus: $0) },
                                 appearance: settings.map { PortalAppearance(bus: $0) }, input: idle.map { idle in DesktopInput(host: HostInput { idle.current }) },
                                 network: network.map { PortalNetwork(bus: $0, address: localAddress) },
                                 capturePermissions: permissions, captureDevices: devices,
                                 cameraSession: { devices.makeCameraSession(uniqueID: $0, permissions: $1, host: host) })
    }
    #elseif os(Windows)
    static let secrets: PlatformSecrets? = nil
    static let idle = WindowsIdleTime(lastInput: { UInt32(exactly: loom_idle_last_input()) }, ticks: { loom_idle_ticks() })

    static func install() {
        let pasteboard = WindowsPasteboard(Clipboard(NativeOwner()))
        Screen.copy = pasteboard.copyText
        let links = program().map { WindowsLinkHandler(executable: $0, registry: HostRegistry()) }
        ProcessIsolatedBackend.install { windows(helpers: $0, shell: HostShell(), displays: HostDisplays(), pasteboard: pasteboard, settings: HostSettings(), links: links, idle: idle, network: HostConnectivity(), microphone: ClientMicrophone()) }
    }

    static func inputReceived() { idle.inputReceived() }

    static func windows(helpers: IsolatedBackend = HeadlessIsolatedHelpers(), shell: WindowsShellBus, displays: WindowsDisplaySource, pasteboard: PlatformPasteboard? = nil,
                        settings: WindowsSettingsSource? = nil, links: WindowsLinkHandler? = nil, idle: WindowsIdleTime? = nil,
                        network: WindowsNetworkSource? = nil, microphone: WindowsMicrophoneHost? = nil) -> PlatformServicing {
        let workspace = WindowsWorkspace(shell: shell, base: Platform.headless().workspace)
        workspace.linkHandler = links
        return Platform.headless(isolatedHelpers: helpers, workspace: workspace, pasteboard: pasteboard, screens: WindowsScreens(source: displays),
                                 appearance: settings.map { WindowsAppearanceCenter(source: $0) }, input: idle.map { idle in DesktopInput(host: HostInput { idle.current }) },
                                 network: network.map { WindowsNetwork(source: $0, address: localAddress) }, captureDevices: WindowsCaptureDevices(microphone: microphone))
    }
    #else
    static let secrets: PlatformSecrets? = nil

    static func install() {}
    static func inputReceived() {}
    #endif

    static func localAddress() -> Data? {
        let address = withUnsafeBytes(of: pc_local_address()) { Data($0) }
        return address.contains { $0 != 0 } ? address : nil
    }
}

#if os(Linux) || os(Windows)
private final class HostInput: DesktopInputHost {
    let currentEvent: DesktopInputEvent? = nil, mouseLocation = CGPoint.zero, pressedMouseButtons = 0
    let keyboardLanguages: [String] = [], keyboardLanguage: String? = nil, keyboardSelectionDidChange = Notification.Name("Platform.keyboardSelectionDidChange")
    private let idle: () -> TimeInterval
    var idleTime: TimeInterval { idle() }

    init(_ idle: @escaping () -> TimeInterval) { self.idle = idle }

    func postEvent(_ event: DesktopInputEvent, atStart: Bool) {}
}

private final class HostObservers {
    private let lock = NSLock()
    private var handlers: [UUID: () -> Void] = [:]

    func add(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = UUID()
        lock.withLock { handlers[id] = handler }
        return PlatformBlockObservation { [self] in lock.withLock { handlers[id] = nil } }
    }

    func notify() { lock.withLock { Array(handlers.values) }.forEach { $0() } }
}
#endif

#if os(Linux)
private final class HostPortal: PortalBus, PortalWorkspaceBus, PortalCameraBus {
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
    func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation { bus?.onResponse(handle: handle, handler) ?? PlatformBlockObservation({}) }
    func accessCamera(token: String, reply: @escaping (String?) -> Void) { bus.map { $0.accessCamera(token: token, reply: reply) } ?? reply(nil) }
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

private final class HostConnectivity: PortalNetworkBus {
    private static let lock = NSLock()
    private static var status: PortalNetworkStatus?
    private static let observers = HostObservers()

    init() {
        loom_network_follow { network in
            HostConnectivity.lock.withLock {
                HostConnectivity.status = network.known ? PortalNetworkStatus(isAvailable: network.available, isMetered: network.metered, connectivity: network.connectivity) : nil
            }
            HostConnectivity.observers.notify()
        }
    }

    func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) { reply(Self.lock.withLock { Self.status }) }

    func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation { Self.observers.add(handler) }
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

final class HostConnectivity: WindowsNetworkSource {
    private static let observers = HostObservers()

    init() { client_network_watch_once { HostConnectivity.observers.notify() } }

    func currentNetworkState() -> WindowsNetworkState? {
        var connectivity: UInt32 = 0, cost: UInt32 = 0
        guard client_network_read(&connectivity, &cost) else { return nil }
        let state = WindowsConnectivity(rawValue: connectivity), isInside = state == .ipv4LocalNetwork && ClientServices.localAddress() == nil
        return WindowsNetworkState(connectivity: isInside ? [] : state, cost: WindowsConnectionCost(rawValue: cost))
    }

    func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation { Self.observers.add(handler) }
}

private final class HostShell: WindowsShellBus {
    private func open(_ target: String) -> Bool { client_shell_open(Array(target.utf16) + [0]) }

    func openURI(_ uri: String) -> Bool { open(uri) }
    func openFile(_ path: String) -> Bool { open(path) }
    func openFolder(_ folder: String) { _ = open(folder) }
    func revealItems(_ paths: [String], inFolder folder: String) -> Bool { false }
    func recycle(_ paths: [String], completion: @escaping (Result<[String: String], Error>) -> Void) { completion(.failure(WindowsWorkspaceError.recycleFailed)) }
}

final class HostRegistry: WindowsRegistryDriver {
    var hasPackageIdentity: Bool { client_is_packaged() }

    func string(_ name: String, inUserKey key: String) -> String? {
        var value = [UInt16](repeating: 0, count: 4096)
        let count = client_registry_read(Array(key.utf16) + [0], Array(name.utf16) + [0], &value, Int32(value.count))
        return count < 0 ? nil : String(decoding: value.prefix(Int(count)), as: UTF16.self)
    }

    func setString(_ value: String, for name: String, inUserKey key: String) -> Bool {
        client_registry_write(Array(key.utf16) + [0], Array(name.utf16) + [0], Array(value.utf16) + [0])
    }

    func associationsDidChange() { client_associations_changed() }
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
