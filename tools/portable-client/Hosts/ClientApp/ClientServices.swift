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
import WinSDK
#endif

enum ClientServices {
    static var arrived: () -> Void = {}

    static func program(_ file: URL? = Bundle.main.executableURL) -> String? {
        guard let file = file?.resolvingSymlinksInPath() else { return nil }
        let launcher = file.deletingLastPathComponent().appendingPathComponent("Telegram").path
        return FileManager.default.isExecutableFile(atPath: launcher) ? launcher : file.path
    }

    #if os(Linux)
    static let microphone = LinuxNativeMicrophone(open: client_microphone_open, take: { client_microphone_take($0, &$1, $1.count) }, close: client_microphone_close)
    private static let displayOptions = PlatformObservers()
    private static var observation: PlatformObservation?
    static var secrets: PlatformSecrets? { HostSecretBus.connect().map { SecretServiceSecrets(bus: $0) } ?? UnavailableSecrets() }

    static func links(_ program: String) -> DesktopLinkHandler {
        let icon = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("app/icon.png").path
        return DesktopLinkHandler(executable: program, menuIcon: FileManager.default.fileExists(atPath: icon) ? icon : nil)
    }

    static func install() {
        LinuxCaptureDevices.hostMicrophone = microphone
        install(answers: { HostPortalBus.connect() != nil }) { LinuxPlatform.install() }
    }

    static func install(answers: @escaping () -> Bool, platform: @escaping () -> Void) {
        ProcessIsolatedBackend.install { Platform.headless(isolatedHelpers: $0, network: PortalNetwork(bus: HostConnectivity(), address: localAddress), passkeys: LinuxPasskeys(relyingParties: PlatformPasskeyDomains.telegram), captureDevices: LinuxCaptureDevices(), fonts: LinuxFonts()) }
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

    static func prepareToQuit() { (Platform.current.passkeys as? LinuxPasskeys)?.cancel() }
    static func inputReceived() { LinuxPlatform.inputReceived() }
    static func onPaste(_ handler: @escaping (PlatformPasteboardReading) -> Void) { (Platform.current.pasteboard as? DesktopPasteboard)?.onPaste(loom_host_on_paste, handler) }
    #elseif os(Windows)
    static let secrets: PlatformSecrets? = nil
    static let idle = WindowsIdleTime(lastInput: { UInt32(exactly: loom_idle_last_input()) }, ticks: { loom_idle_ticks() })

    static func install() {
        let pasteboard = WindowsPasteboard(Clipboard(NativeOwner()))
        Screen.copy = pasteboard.copyText
        let links = program().map { WindowsLinkHandler(executable: $0, registry: HostRegistry()) }
        ProcessIsolatedBackend.install { windows(helpers: $0, shell: HostShell(), displays: HostDisplays(), pasteboard: pasteboard, settings: HostSettings(), links: links, dialogs: HostFileDialogs(), idle: idle, network: HostConnectivity(), microphone: ClientMicrophone()) }
    }

    static func prepareToQuit() {}
    static func inputReceived() { idle.inputReceived() }

    private static var pasted: ((PlatformPasteboardReading) -> Void)?

    static func onPaste(_ handler: @escaping (PlatformPasteboardReading) -> Void) {
        pasted = handler
        loom_host_on_paste { ClientServices.pasted?(HostPasteboard()) }
    }

    static func windows(helpers: IsolatedBackend = HeadlessIsolatedHelpers(), shell: WindowsShellBus, displays: WindowsDisplaySource, pasteboard: PlatformPasteboard? = nil,
                        settings: WindowsSettingsSource? = nil, links: WindowsLinkHandler? = nil, dialogs: WindowsFileDialogDriver? = nil, idle: WindowsIdleTime? = nil,
                        network: WindowsNetworkSource? = nil, microphone: WindowsMicrophoneHost? = nil) -> PlatformServicing {
        let workspace = WindowsWorkspace(shell: shell, base: Platform.headless().workspace)
        workspace.linkHandler = links
        return Platform.headless(isolatedHelpers: helpers, workspace: workspace, pasteboard: pasteboard, screens: WindowsScreens(source: displays),
                                 filePanels: dialogs.map { WindowsFilePanels(driver: $0, owner: HostWindow()) }, appearance: settings.map { WindowsAppearanceCenter(source: $0) },
                                 input: idle.map { idle in HostInput(base: Platform.headless().input, idle: { idle.current }) },
                                 network: network.map { WindowsNetwork(source: $0, address: localAddress) }, captureDevices: WindowsCaptureDevices(microphone: microphone))
    }
    #else
    static let secrets: PlatformSecrets? = nil

    static func install() {}
    static func prepareToQuit() {}
    static func inputReceived() {}
    static func onPaste(_ handler: @escaping (PlatformPasteboardReading) -> Void) {}
    #endif

    static func localAddress() -> Data? {
        let address = withUnsafeBytes(of: pc_local_address()) { Data($0) }
        return address.contains { $0 != 0 } ? address : nil
    }
}

#if os(Linux)
private final class HostConnectivity: PortalNetworkBus {
    private static let lock = NSLock()
    private static var status: PortalNetworkStatus?
    private static let observers = PlatformObservers()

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
    private static let observers = PlatformObservers()

    init() { client_network_watch_once { HostConnectivity.observers.notify() } }

    func currentNetworkState() -> WindowsNetworkState? {
        var connectivity: UInt32 = 0, cost: UInt32 = 0
        guard client_network_read(&connectivity, &cost) else { return nil }
        let state = WindowsConnectivity(rawValue: connectivity), isInside = state == .ipv4LocalNetwork && ClientServices.localAddress() == nil
        return WindowsNetworkState(connectivity: isInside ? [] : state, cost: WindowsConnectionCost(rawValue: cost))
    }

    func observeNetworkChanges(_ handler: @escaping () -> Void) -> PlatformObservation { Self.observers.add(handler) }
}

final class HostPasteboard: PlatformPasteboardReading {
    private static let png = RegisterClipboardFormatW(Array("PNG".utf16) + [0]), maximumPixels = 4 << 20
    private let clipboard: Clipboard
    private let board: WindowsPasteboard

    init(_ clipboard: Clipboard = Clipboard(NativeOwner())) { (self.clipboard, board) = (clipboard, WindowsPasteboard(clipboard)) }

    var filePaths: [String]? { board.filePaths }
    func string(forType type: PlatformPasteboardType) -> String? { board.string(forType: type) }

    func availableType(from types: [PlatformPasteboardType]) -> PlatformPasteboardType? {
        types.first { $0 == .png ? IsClipboardFormatAvailable(Self.png) || IsClipboardFormatAvailable(UINT(CF_DIB)) : board.availableType(from: [$0]) != nil }
    }

    func data(forType type: PlatformPasteboardType) -> Data? {
        if let data = board.data(forType: type) { return data }
        return type == .png ? bitmap().flatMap { WindowsClipboardCodec.decodeDIBToPNG($0, maximumPixels: Self.maximumPixels) } : nil
    }

    private func bitmap() -> Data? {
        clipboard.snapshot { _ in
            let size = client_clipboard_bitmap(nil, 0)
            guard size > 0, size <= WindowsClipboardCodec.maxPayloadBytes else { return nil }
            var bytes = [UInt8](repeating: 0, count: Int(size))
            return client_clipboard_bitmap(&bytes, size) == size ? Data(bytes) : nil
        }
    }
}

private final class HostWindow: WindowsParentWindow {
    var windowHandle: UInt64 { UInt64(UInt(bitPattern: GetActiveWindow())) }
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
}

private final class HostShell: WindowsShellBus {
    private let explorer = DispatchQueue(label: "org.telegram.client.explorer")

    private func open(_ target: String) -> Bool { client_shell_open(Array(target.utf16) + [0]) }

    func openURI(_ uri: String) -> Bool { open(uri) }
    func openFile(_ path: String) -> Bool { open(path) }
    func openFolder(_ folder: String) { _ = open(folder) }
    func revealItems(_ paths: [String], inFolder folder: String) -> Bool {
        explorer.async { [self] in
            let isReady = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue)) >= 0
            defer { if isReady { CoUninitialize() } }
            let found = paths.filter(FileManager.default.fileExists(atPath:))
            if found.isEmpty || !loom_workspace_reveal(folder, found.joined(separator: "\n")) { DispatchQueue.main.async { self.openFolder(folder) } }
        }
        return true
    }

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
