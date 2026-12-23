import CLoomHost
import ClientNative
import ClientPlatform
import Foundation
import HostInput
import IsolatedProcess
import LoomCore
import PlatformServices
#if os(Linux)
import LinuxPortal
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

enum ClientServices {
    static var arrived: () -> Void = {}

    static func program(_ file: URL? = Bundle.main.executableURL) -> String? {
        guard let file = file?.resolvingSymlinksInPath() else { return nil }
        let launcher = file.deletingLastPathComponent().appendingPathComponent("Telegram").path
        return FileManager.default.isExecutableFile(atPath: launcher) ? launcher : file.path
    }

    #if os(Linux)
    private static let displayOptions = HostObservers()
    private static var observation: PlatformObservation?
    static var secrets: PlatformSecrets? { HostSecretBus.connect().map { SecretServiceSecrets(bus: $0) } ?? UnavailableSecrets() }

    static func links(_ program: String) -> DesktopLinkHandler {
        let icon = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("app/icon.png").path
        return DesktopLinkHandler(executable: program, menuIcon: FileManager.default.fileExists(atPath: icon) ? icon : nil)
    }

    static func install() { install(answers: { HostPortalBus.connect() != nil }) { LinuxPlatform.install() } }

    static func install(answers: @escaping () -> Bool, platform: @escaping () -> Void) {
        ProcessIsolatedBackend.install { Platform.headless(isolatedHelpers: $0, network: PortalNetwork(bus: HostConnectivity(), address: localAddress)) }
        LoomStandardLibrary.reduceMotionSource = (current: { Platform.current.accessibility.reduceMotion }, observe: { displayOptions.add($0).cancel })
        SystemDisplay.follow(reduceTransparency: { Platform.current.accessibility.reduceTransparency }, observe: { displayOptions.add($0).cancel })
        func connect() {
            platform()
            (Platform.current.workspace as? PortalWorkspace)?.linkHandler = program().map(links)
            Screen.copy = LinuxPlatform.copyThroughPasteboard() ?? Screen.copy
            observation = Platform.current.accessibility.observeDisplayOptions(displayOptions.notify)
        }
        let bus = DispatchGroup()
        var isThere = false
        DispatchQueue.global().async(group: bus) { isThere = answers() }
        guard bus.wait(timeout: .now() + .milliseconds(500)) == .timedOut else { return connect() }
        bus.notify(queue: .main) {
            if isThere { connect() }
            displayOptions.notify()
            arrived()
        }
    }

    static func inputReceived() { LinuxPlatform.inputReceived() }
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
                                 appearance: settings.map { WindowsAppearanceCenter(source: $0) }, input: idle.map { idle in HostInput(base: Platform.headless().input, idle: { idle.current }) },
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
