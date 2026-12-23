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
        let bus = try SessionBus()
        setenv("DBUS_SESSION_BUS_ADDRESS", bus.address, 1)
        defer { unsetenv("DBUS_SESSION_BUS_ADDRESS") }
        ClientServices.install()
        XCTAssertEqual(Platform.current.input.idleTime, 4.2)
    }
    #elseif os(Windows)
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

    func testPicturesFilesAndTextOfOtherProgramsArePasted() throws {
        let other = Clipboard(NativeOwner()), png = try XCTUnwrap(PlatformPNG.encode(width: 2, height: 1, premultipliedRGBA: [255, 0, 0, 255, 0, 0, 0, 0]))
        let paths = ["C:\\Folder\\b 🎁.txt", "\\\\server\\share\\a привет.txt"], text = "Saturday\nПривет 🎁"
        expect(true) { other.copyPNG(png) }
        expect(png) { HostPasteboard().data(forType: .png) }
        XCTAssertEqual(HostPasteboard().availableType(from: [.string, .png]), .png)
        let mixed = WindowsPasteboard(other)
        mixed.declareTypes([.png, .string])
        expect(true) { mixed.setString(text, forType: .string) && mixed.setData(png, forType: .png) }
        XCTAssertEqual([[.string, .png], [.png, .string], [.fileNames, .string]].map(HostPasteboard().availableType), [.string, .png, .string])
        expect(true) { other.copyPaths(paths) }
        expect(paths) { HostPasteboard().filePaths }
        XCTAssertNil(HostPasteboard().availableType(from: [.png]))
        expect(true) { other.copy(text) }
        expect(text) { HostPasteboard().string(forType: .string) }
        let before = handles
        for _ in 0 ..< 100 { _ = (HostPasteboard().filePaths, HostPasteboard().string(forType: .string), HostPasteboard().data(forType: .png)) }
        XCTAssertLessThan(handles - before, 50)
    }

    private var handles: Int {
        var count: DWORD = 0
        XCTAssertTrue(GetProcessHandleCount(GetCurrentProcess(), &count))
        return Int(count + GetGuiResources(GetCurrentProcess(), DWORD(GR_USEROBJECTS)))
    }

    private func expect<T: Equatable>(_ value: T, line: UInt = #line, _ read: () -> T?) {
        var found = read()
        for _ in 0 ..< 200 where found != value {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            found = read()
        }
        XCTAssertEqual(found, value, line: line)
    }

    func testTheIdleTimeComesFromTheSession() {
        let idle = WindowsIdleTime(lastInput: { 1_000 }, ticks: { 5_200 })
        XCTAssertEqual(ClientServices.windows(shell: Shell(), displays: Displays(), idle: idle).input.idleTime, 4.2)
    }
    #endif
}

#if os(Linux)
private final class SessionBus {
    private static let monitor = """
    from gi.repository import Gio, GLib
    name, path = "org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core"
    node = Gio.DBusNodeInfo.new_for_xml(f"<node><interface name='{name}'><method name='GetIdletime'><arg type='t' direction='out'/></method></interface></node>")
    bus = Gio.bus_get_sync(Gio.BusType.SESSION)
    bus.register_object(path, node.interfaces[0], lambda *call: call[-1].return_value(GLib.Variant("(t)", (4200,))))
    Gio.bus_own_name_on_connection(bus, name, Gio.BusNameOwnerFlags.NONE, lambda *_: print("ready", flush=True), None)
    GLib.MainLoop().run()
    """
    private(set) var address = ""
    private var running: [Process] = []

    init() throws {
        address = try start(["dbus-daemon", "--session", "--nofork", "--print-address"])
        _ = try start(["python3", "-c", Self.monitor])
    }

    deinit {
        for process in running {
            process.terminate()
            process.waitUntilExit()
        }
    }

    private func start(_ command: [String]) throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = command
        process.environment = ProcessInfo.processInfo.environment.merging(["DBUS_SESSION_BUS_ADDRESS": address]) { $1 }
        (process.standardOutput, process.standardError) = (output, FileHandle.nullDevice)
        try process.run()
        running.append(process)
        let line = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { throw XCTSkip("\(command[0]) or a module of it is missing") }
        return line
    }
}

private final class Portal: PortalBus, PortalWorkspaceBus {
    let uniqueName = ":1.1"
    private(set) var opened: [String] = []
    private(set) var requests: [PortalFileChooserRequest.Method] = []
    private var response: ((PortalFileChooserResponse) -> Void)?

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
