@testable import ClientApp
import Foundation
import PlatformServices
import XCTest
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
import WinSDK
#endif

final class ClientServicesTests: XCTestCase {
    override func tearDown() {
        Platform.install(Platform.headless())
    }

    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

    #if os(Linux)
    private final class SilentBus: LinuxMicrophoneBus {
        func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation { throw PlatformMicrophoneError.denied }
    }

    func testTheMicrophoneIsReachedAfterInstall() {
        Platform.install(ClientServices.linux(portal: nil, notifications: nil, microphone: SilentBus()))
        XCTAssertThrowsError(try Platform.current.captureDevices.startMicrophone(uniqueID: nil, on: .main) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .denied) }
    }

    private final class Camera: LinuxCameraHost {
        private(set) var opened: [String] = []

        func openPipeWireCamera(uniqueID: String, videoNode: UInt32?, receive: @escaping (PlatformCameraEvent) -> Void) -> LinuxCameraConnection {
            opened.append(uniqueID)
            return .failed(.deviceRemoved)
        }

        func openV4L2Camera(node: UInt32, receive: @escaping (PlatformCameraEvent) -> Void) -> PlatformObservation? {
            XCTFail("No fallback after a portal failure")
            return nil
        }
    }

    func testCameraWaitsForPermissionAndOpensOnlyTheSelectedDevice() throws {
        for granted in [false, true] {
            let portal = Portal(), host = Camera()
            let services = ClientServices.linux(portal: portal, notifications: nil, camera: host)
            let session = try XCTUnwrap(services.makeCameraSession(uniqueID: "front"))
            let failed = expectation(description: "camera failure")
            session.start { event in
                guard case let .failed(reason) = event else { return XCTFail("unexpected frame") }
                XCTAssertEqual(reason, granted ? .deviceRemoved : .permissionDenied)
                failed.fulfill()
            }
            XCTAssertTrue(host.opened.isEmpty)
            let respond = try XCTUnwrap(portal.cameraResponse)
            respond(granted ? 0 : 1)
            wait(for: [failed], timeout: 5)
            XCTAssertEqual(host.opened, granted ? ["front"] : [])
            session.stop()
        }
    }

    func testLinksOpenThroughThePortalAfterInstall() throws {
        let portal = Portal()
        Platform.install(ClientServices.linux(portal: portal, notifications: nil))
        XCTAssertTrue(Platform.current.workspace.open(try url("https://telegram.org/faq")))
        XCTAssertTrue(Platform.current.workspace.open(try url("mailto:a@example.org")))
        XCTAssertFalse(Platform.current.workspace.open(try url("javascript:alert(1)")))
        XCTAssertEqual(portal.opened, ["https://telegram.org/faq", "mailto:a@example.org"])
    }

    func testFilePanelsAskThePortal() {
        let portal = Portal()
        let services = ClientServices.linux(portal: portal, notifications: nil)
        let chosen = expectation(description: "a file is chosen")
        services.filePanels.open(PlatformOpenPanelRequest(), host: .floating) { result in
            XCTAssertEqual(result.value?.map(\.path), ["/tmp/a"])
            chosen.fulfill()
        }
        XCTAssertEqual(portal.requests, [.open])
        wait(for: [chosen], timeout: 5)
    }

    func testNotificationsReachTheDaemon() {
        let daemon = Daemon()
        let services = ClientServices.linux(portal: nil, notifications: daemon)
        let posted = expectation(description: "the notification is posted")
        services.notifications.post(PlatformNotificationRequest(identifier: "1", title: "Mira", body: "Hello")) { error in
            XCTAssertNil(error)
            posted.fulfill()
        }
        wait(for: [posted], timeout: 5)
        XCTAssertEqual(daemon.shown, ["Mira"])
    }

    func testTheSystemOpensTelegramLinksWithTheLauncherOfThePackage() throws {
        let files = FileManager.default, folder = files.temporaryDirectory.appendingPathComponent("client-links-" + UUID().uuidString)
        let program = folder.appendingPathComponent("ClientApp"), launcher = folder.appendingPathComponent("Telegram").path
        let variables = ["XDG_DATA_HOME", "XDG_CONFIG_HOME"].map { ($0, ProcessInfo.processInfo.environment[$0]) }
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        variables.forEach { setenv($0.0, folder.path, 1) }
        defer {
            for (name, value) in variables { if let value { setenv(name, value, 1) } else { unsetenv(name) } }
            try? files.removeItem(at: folder)
        }
        XCTAssertEqual(ClientServices.program(program), program.path)
        XCTAssertTrue(files.createFile(atPath: launcher, contents: nil, attributes: [.posixPermissions: 0o755]))
        XCTAssertEqual(ClientServices.program(program), launcher)
        Platform.install(ClientServices.linux(portal: Portal(), notifications: nil, links: ClientServices.links(launcher)))
        Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        let entry = folder.appendingPathComponent("applications/org.telegram.LinkHandler.tg.desktop")
        let hidden = try String(contentsOf: entry, encoding: .utf8)
        XCTAssertTrue(hidden.contains("\nExec=\(launcher) %u\n") && hidden.contains("\nNoDisplay=true\n"), hidden)
        let icon = folder.appendingPathComponent("app/icon.png")
        try files.createDirectory(at: icon.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: icon)
        Platform.install(ClientServices.linux(portal: Portal(), notifications: nil, links: ClientServices.links(launcher)))
        Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        let shown = try String(contentsOf: entry, encoding: .utf8)
        XCTAssertTrue(shown.contains("\nIcon=\(icon.path)\n") && !shown.contains("NoDisplay"), shown)
        let list = try String(contentsOf: folder.appendingPathComponent("mimeapps.list"), encoding: .utf8)
        XCTAssertTrue(list.hasPrefix("[Default Applications]\nx-scheme-handler/tg=org.telegram.LinkHandler.tg.desktop;\n"), list)
    }

    func testTheStartDoesNotWaitForASilentBus() throws {
        setenv("DBUS_SESSION_BUS_ADDRESS", "unixexec:path=sleep,argv1=10", 1)
        defer { unsetenv("DBUS_SESSION_BUS_ADDRESS") }
        let started = Date()
        ClientServices.install()
        XCTAssertEqual(Platform.current.application.effectiveAppearance, .light)
        XCTAssertFalse(Platform.current.workspace.open(try url("https://telegram.org/faq")))
        XCTAssertLessThan(Date().timeIntervalSince(started), 1)
    }

    func testTheIdleTimeComesFromTheDesktop() {
        let idle = LinuxIdleTime(isWaylandSession: true, mutter: { 4_200 }, screenSaver: { nil })
        XCTAssertEqual(ClientServices.linux(portal: nil, notifications: nil, idle: idle).input.idleTime, 4.2)
        XCTAssertTrue(ClientServices.isWaylandSession(["WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertTrue(ClientServices.isWaylandSession(["XDG_SESSION_TYPE": "wayland"]))
        XCTAssertFalse(ClientServices.isWaylandSession(["XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": "", "DISPLAY": ":0"]))
    }

    func testTheIdleTimeOfGNOMEComesOverTheSessionBus() throws {
        let bus = try SessionBus(SessionBus.idleTime)
        setenv("DBUS_SESSION_BUS_ADDRESS", bus.address, 1)
        defer { unsetenv("DBUS_SESSION_BUS_ADDRESS") }
        ClientServices.install()
        XCTAssertEqual(Platform.current.input.idleTime, 4.2)
    }

    func testTheStateOfTheNetworkComesFromThePortal() throws {
        let bus = try SessionBus(SessionBus.network)
        setenv("DBUS_SESSION_BUS_ADDRESS", bus.address, 1)
        defer { unsetenv("DBUS_SESSION_BUS_ADDRESS") }
        ClientServices.install()
        let paths = Paths()
        XCTAssertTrue(paths.wait(self) { $0.isConnected && !$0.isMetered && $0.address == ClientServices.localAddress() })
        try bus.send("off")
        XCTAssertTrue(paths.wait(self) { !$0.isConnected })
        try bus.send("on")
        XCTAssertTrue(paths.wait(self) { $0.isConnected && !$0.isMetered })
        try bus.send("late")
        XCTAssertTrue(paths.wait(self) { !$0.isConnected })
        try bus.send("gone")
        XCTAssertTrue(paths.wait(self) { $0 == .unknown })
    }
    #elseif os(Windows)
    private final class SilentHost: WindowsMicrophoneHost {
        func open(endpoint: String?, ready: @escaping () -> Void) -> Result<WindowsMicrophoneSource, WindowsMicrophoneFailure> { .failure(WindowsMicrophoneFailure(.denied)) }
    }

    func testTheMicrophoneIsReachedAfterInstall() {
        Platform.install(ClientServices.windows(shell: Shell(), displays: Displays(), microphone: SilentHost()))
        XCTAssertThrowsError(try Platform.current.captureDevices.startMicrophone(uniqueID: nil, on: .main) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .denied) }
    }

    func testLinksAndFilesOpenThroughTheShellAfterInstall() throws {
        let shell = Shell()
        Platform.install(ClientServices.windows(shell: shell, displays: Displays()))
        XCTAssertTrue(Platform.current.workspace.open(try url("https://telegram.org/faq")))
        XCTAssertTrue(Platform.current.workspace.open(try url("mailto:a@example.org")))
        XCTAssertFalse(Platform.current.workspace.open(try url("ms-settings:about")))
        Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: "C:\\Folder\\a.txt")])
        XCTAssertEqual(shell.opened, ["https://telegram.org/faq", "mailto:a@example.org", "C:\\Folder"])
    }

    func testTheSystemOpensTelegramLinksWithTheClient() {
        let registry = Registry()
        Platform.install(ClientServices.windows(shell: Shell(), displays: Displays(), links: WindowsLinkHandler(executable: "C:/Client folder/ClientApp.exe", registry: registry)))
        Platform.current.workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        XCTAssertEqual(registry.values[#"Software\Classes\tg\shell\open\command"#], #""C:\Client folder\ClientApp.exe" -- "%1""#)
        XCTAssertEqual(registry.changes, 1)
    }

    func testTheRegistryKeepsWhatIsWritten() {
        let registry = HostRegistry(), key = "Software\\TelegramPortable-" + UUID().uuidString, shell = key + "\\shell"
        let command = #""C:\Телеграм 1\ClientApp.exe" -- "%1""#, variable = Array(#"%TEMP%\a.exe"#.utf16) + [0]
        defer { XCTAssertEqual(RegDeleteTreeW(HKEY_CURRENT_USER, Array(key.utf16) + [0]), ERROR_SUCCESS) }
        XCTAssertNil(registry.string("", inUserKey: shell))
        for (name, value) in ["": command, "URL Protocol": "", "long": String(repeating: "a", count: 5000)] { XCTAssertTrue(registry.setString(value, for: name, inUserKey: shell), name) }
        XCTAssertEqual(["", "URL Protocol", "long", "other"].map { registry.string($0, inUserKey: shell) }, [command, "", "", nil])
        XCTAssertEqual(RegSetKeyValueW(HKEY_CURRENT_USER, Array(key.utf16) + [0], nil, DWORD(REG_EXPAND_SZ), variable, DWORD(variable.count * 2)), ERROR_SUCCESS)
        XCTAssertEqual(registry.string("", inUserKey: key), #"%TEMP%\a.exe"#)
        XCTAssertFalse(registry.hasPackageIdentity)
    }

    func testDisplayChangesReachObservers() {
        let displays = Displays()
        let services = ClientServices.windows(shell: Shell(), displays: displays)
        XCTAssertEqual(services.screens.all.count, 1)
        var changes = 0
        let observation = services.screens.observeParameters { changes += 1 }
        displays.connect()
        XCTAssertEqual(services.screens.all.count, 2)
        XCTAssertEqual(changes, 1)
        observation.cancel()
    }

    func testTheIdleTimeComesFromTheSession() {
        let idle = WindowsIdleTime(lastInput: { 1_000 }, ticks: { 5_200 })
        XCTAssertEqual(ClientServices.windows(shell: Shell(), displays: Displays(), idle: idle).input.idleTime, 4.2)
    }

    func testTheStateOfTheNetworkComesFromWindows() throws {
        let host = HostConnectivity()
        guard let state = host.currentNetworkState() else { throw XCTSkip("this Windows doesn't say how it is connected") }
        let told = PlatformNetworkPath(isConnected: !state.connectivity.isEmpty, isMetered: !state.cost.isEmpty, address: ClientServices.localAddress())
        let paths = Paths(ClientServices.windows(shell: Shell(), displays: Displays(), network: host).network)
        XCTAssertTrue(paths.wait(self) { $0 == told }, "\(String(describing: paths.last)) instead of \(told)")
    }
    #endif
}

#if os(Linux) || os(Windows)
private final class Paths {
    private let queue = DispatchQueue(label: "paths")
    private var path: PlatformNetworkPath?
    private var wanted: (matches: (PlatformNetworkPath) -> Bool, found: XCTestExpectation)?
    private var observation: PlatformObservation?

    init(_ network: PlatformNetwork = Platform.current.network) {
        observation = network.observePath(on: queue) { [weak self] in
            self?.path = $0
            self?.compare()
        }
    }

    var last: PlatformNetworkPath? { queue.sync { path } }

    private func compare() {
        guard let path, let wanted, wanted.matches(path) else { return }
        self.wanted = nil
        wanted.found.fulfill()
    }

    func wait(_ test: XCTestCase, _ matches: @escaping (PlatformNetworkPath) -> Bool) -> Bool {
        let found = test.expectation(description: "a path")
        queue.sync {
            wanted = (matches, found)
            compare()
        }
        return XCTWaiter.wait(for: [found], timeout: 10) == .completed
    }
}
#endif

#if os(Linux)
private final class SessionBus {
    static let idleTime = """
    from gi.repository import Gio, GLib
    name, path = "org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core"
    node = Gio.DBusNodeInfo.new_for_xml(f"<node><interface name='{name}'><method name='GetIdletime'><arg type='t' direction='out'/></method></interface></node>")
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    bus.register_object(path, node.interfaces[0], lambda *call: call[-1].return_value(GLib.Variant("(t)", (4200,))))
    Gio.bus_own_name_on_connection(bus, name, Gio.BusNameOwnerFlags.NONE, lambda *_: print("ready", flush=True), None)
    GLib.MainLoop().run()
    """
    static let network = """
    import sys
    from gi.repository import Gio, GLib
    name, path, monitor = "org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop", "org.freedesktop.portal.NetworkMonitor"
    node = Gio.DBusNodeInfo.new_for_xml(f"<node><interface name='{monitor}'><method name='GetStatus'><arg type='a{{sv}}' direction='out'/></method><signal name='changed'/></interface></node>")
    bus, loop, state = Gio.bus_get_sync(Gio.BusType.SESSION), GLib.MainLoop(), {"available": True}
    def answer(*call):
        values = {"available": GLib.Variant("b", state["available"]), "metered": GLib.Variant("b", False), "connectivity": GLib.Variant("u", 4)}
        call[-1].return_value(GLib.Variant("(a{sv})", (values,)))
    def change(*_):
        line = sys.stdin.readline().strip()
        if line in ("", "gone"):
            loop.quit()
            return False
        if line == "late": GLib.timeout_add(250, state.update, {"available": False})
        else: state["available"] = line == "on"
        bus.emit_signal(None, path, monitor, "changed", None)
        return True
    bus.register_object(path, node.interfaces[0], answer)
    GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, change)
    Gio.bus_own_name_on_connection(bus, name, Gio.BusNameOwnerFlags.NONE, lambda *_: print("ready", flush=True), None)
    loop.run()
    """
    private static let settings = """
    <busconfig>
      <type>session</type><listen>unix:tmpdir=/tmp</listen>
      <policy context="default"><allow send_destination="*"/><allow receive_sender="*"/><allow own="*"/></policy>
    </busconfig>
    """
    private(set) var address = ""
    private var running: [Process] = []
    private let input = Pipe()

    init(_ service: String) throws {
        let settings = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).conf")
        try Self.settings.write(to: settings, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: settings) }
        address = try start(["dbus-daemon", "--nofork", "--print-address", "--config-file=\(settings.path)"])
        _ = try start(["python3", "-c", service], input: input)
    }

    func send(_ line: String) throws { try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8)) }

    deinit {
        for process in running {
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func start(_ command: [String], input: Any = FileHandle.nullDevice) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.environment = ProcessInfo.processInfo.environment.merging(["DBUS_SESSION_BUS_ADDRESS": address]) { $1 }
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, FileHandle.nullDevice)
        try process.run()
        running.append(process)
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { throw XCTSkip("\(command[0]) or a module of it is missing") }
        return line
    }
}

private final class Portal: PortalBus, PortalWorkspaceBus, PortalCameraBus {
    let uniqueName = ":1.1"
    private(set) var opened: [String] = []
    private(set) var requests: [PortalFileChooserRequest.Method] = []
    private var response: ((PortalFileChooserResponse) -> Void)?
    private(set) var cameraResponse: ((UInt32) -> Void)?

    func accessCamera(token: String, reply: @escaping (String?) -> Void) {
        reply(PortalFileChooserRequest.handlePath(sender: uniqueName, token: token))
    }

    func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
        cameraResponse = handler
        return PlatformBlockObservation { [weak self] in self?.cameraResponse = nil }
    }

    func openURI(_ uri: String) -> Bool {
        opened.append(uri)
        return true
    }

    func openFile(_ path: String) -> Bool { false }
    func showItems(_ uris: [String]) -> Bool { false }
    func openDirectory(containing path: String) {}

    func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation {
        response = handler
        return PlatformBlockObservation({})
    }

    func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func close(handle: String) {}

    func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) {
        requests.append(request.method)
        reply("/request")
        response?(PortalFileChooserResponse(code: 0, uris: ["file:///tmp/a"]))
    }
}

private final class Daemon: DesktopNotificationBus {
    private let lock = NSLock()
    private var summaries: [String] = []
    var shown: [String] { lock.withLock { summaries } }

    func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func capabilities(_ reply: @escaping ([String]?) -> Void) { reply(["body"]) }
    func close(id: UInt32) {}

    func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void) {
        lock.withLock { summaries.append(call.summary) }
        reply(1)
    }
}
#elseif os(Windows)
final class Shell: WindowsShellBus {
    private(set) var opened: [String] = []

    private func open(_ target: String) -> Bool {
        opened.append(target)
        return true
    }

    func openURI(_ uri: String) -> Bool { open(uri) }
    func openFile(_ path: String) -> Bool { open(path) }
    func openFolder(_ folder: String) { _ = open(folder) }
    func revealItems(_ paths: [String], inFolder folder: String) -> Bool { false }
    func recycle(_ paths: [String], completion: @escaping (Result<[String: String], Error>) -> Void) { completion(.success([:])) }
}

private final class Registry: WindowsRegistryDriver {
    let hasPackageIdentity = false
    private(set) var values: [String: String] = [:]
    private(set) var changes = 0

    func string(_ name: String, inUserKey key: String) -> String? { name.isEmpty ? values[key] : nil }

    func setString(_ value: String, for name: String, inUserKey key: String) -> Bool {
        if name.isEmpty { values[key] = value }
        return true
    }

    func associationsDidChange() { changes += 1 }
}

final class Displays: WindowsDisplaySource {
    private var monitors = [Displays.monitor("a", 0)]
    private var changed: (() -> Void)?

    private static func monitor(_ path: String, _ left: Int) -> WindowsMonitor {
        let bounds = WindowsRect(left: left, top: 0, right: left + 1920, bottom: 1080)
        return WindowsMonitor(devicePath: path, bounds: bounds, workArea: bounds, dpi: 96, refreshRate: 60, isPrimary: left == 0)
    }

    func currentMonitors() -> [WindowsMonitor] { monitors }

    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        changed = handler
        return PlatformBlockObservation({})
    }

    func connect() {
        monitors.append(Self.monitor("b", 1920))
        changed?()
    }
}
#endif
