@testable import ClientApp
import Foundation
import ImageDecodeIsolated
import LoomCore
import PlatformServices
import XCTest
#if os(Linux)
import HostInput
@testable import LinuxPortal
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
import WinSDK
#endif

final class ClientServicesTests: XCTestCase {
    private let copy = Screen.copy

    override func tearDown() {
        Platform.install(Platform.headless())
        Screen.copy = copy
    }

    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

    private let photo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../app/assets/sample/photo.jpg").standardized.path

    private func decoder(_ answer: @escaping (@escaping (HeadlessIsolatedHelpers.Answer) -> Void) -> Void) {
        let helpers = HeadlessIsolatedHelpers()
        helpers.handle(IsolatedHelper.imageDecode.name) { answer($1) }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
    }

    func testAPhotoDoesNotReplaceWhatIsCopiedMeanwhile() {
        let done = expectation(description: "the photo is decoded")
        decoder { answer in
            DispatchQueue.main.async {
                Platform.current.pasteboard.copy("Hello")
                answer(.failure(.unsupportedInput))
            }
        }
        ClientPictures.copy(photo) {
            XCTAssertTrue($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(Platform.current.pasteboard.string(forType: .string), "Hello")
    }

    func testAPhotoThatIsGoneIsReported() {
        let done = expectation(description: "the photo is missing")
        ClientPictures.copy(photo + ".missing") {
            XCTAssertFalse($0)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
    }

    #if os(Linux)
    private func install(_ platform: @escaping @autoclosure () -> LinuxPlatform) { ClientServices.install(answers: { true }) { Platform.install(platform()) } }

    func testEveryServiceIsTheOneOfLinux() {
        install(linux(portal: Portal(), monitors: Monitors(), media: HostMediaBus(), sounds: HostSounds(), previewer: Previewer(), clipboard: Board()))
        let services = Platform.current
        XCTAssertTrue(services.screens is LinuxScreens)
        XCTAssertTrue(services.pasteboard is DesktopPasteboard)
        XCTAssertTrue(services.cursor is HostCursor)
        XCTAssertTrue(services.sounds is LinuxFeedback)
        XCTAssertTrue(services.accessibility is LinuxAccessibility)
        XCTAssertTrue(services.mediaControls is MprisMediaControls)
        XCTAssertTrue(services.location is PortalLocation)
        XCTAssertTrue(services.capturePermissions is PortalCapturePermissions)
        XCTAssertTrue(services.memoryPressure is HostMemoryPressure)
        XCTAssertTrue(services.power is LinuxPower)
        XCTAssertTrue(services.network is PortalNetwork)
        XCTAssertTrue(services.processUsage is LinuxProcessUsage)
        XCTAssertTrue(services.filePreviews is LinuxFilePreviews)
        XCTAssertTrue(services.passkeys is LinuxPasskeys)
    }

    func testAMonitorThatIsPluggedInIsAScreen() {
        let monitors = Monitors()
        install(linux(monitors: monitors))
        let screens = Platform.current.screens
        XCTAssertEqual(screens.all.map(\.backingScaleFactor), [1])
        var changes = 0
        let observation = screens.observeParameters { changes += 1 }
        monitors.connect()
        XCTAssertEqual(screens.all.map(\.backingScaleFactor), [1, 2])
        XCTAssertEqual(screens.all.map(\.frame.minX), [0, 1920])
        XCTAssertEqual(changes, 1)
        observation.cancel()
    }

    func testACopiedPhotoIsOfferedToOtherProgramsAsPNGAndAsAFile() throws {
        let board = Board(), offered = expectation(description: "the photo is offered")
        let picture = try ImageDecodeReply.encode(XCTUnwrap(DecodedImage(width: 2, height: 1, pixels: [255, 0, 0, 255, 0, 0, 128, 128])))
        board.offered = { offered.fulfill() }
        decoder { $0(.reply(picture)) }
        Platform.install(linux(clipboard: board))
        ClientPictures.copy(photo) { XCTAssertTrue($0) }
        wait(for: [offered], timeout: 10)
        XCTAssertEqual(try XCTUnwrap(board.contents["image/png"]).prefix(24), Data([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 1]))
        XCTAssertEqual(board.contents["text/uri-list"].map { String(decoding: $0, as: UTF8.self).contains("photo.jpg") }, true)
    }

    func testTextGoesThroughTheSameClipboardAsPictures() {
        install(linux(clipboard: Board()))
        XCTAssertTrue(Screen.copy("Hello"))
        XCTAssertEqual(Platform.current.pasteboard.string(forType: .string), "Hello")
    }

    func testReducedMotionFollowsThePortal() {
        let portal = Portal(), changed = expectation(description: "the setting changed")
        install(linux(portal: portal))
        XCTAssertFalse(LoomStandardLibrary.reduceMotion)
        let stop = LoomStandardLibrary.reduceMotionSource?.observe { changed.fulfill() }
        portal.settings = PortalAppearanceSnapshot(enableAnimations: false)
        wait(for: [changed], timeout: 5)
        XCTAssertTrue(LoomStandardLibrary.reduceMotion)
        stop?()
    }

    func testTheOtherServicesAskTheirBus() {
        let portal = Portal(), previewer = Previewer(), file = URL(fileURLWithPath: #filePath)
        install(linux(portal: portal, previewer: previewer))
        let services = Platform.current, answers = expectation(description: "a place, the camera, the memory and the preview")
        answers.expectedFulfillmentCount = 4
        let place = services.location.requestFix(accuracy: .street) {
            XCTAssertEqual((try? $0.get()).map { [$0.latitude, $0.longitude] }, [50.45, 30.52])
            answers.fulfill()
        }
        services.capturePermissions.request(.video) {
            XCTAssertTrue($0)
            answers.fulfill()
        }
        let memory = services.memoryPressure.observe(on: .main) {
            XCTAssertEqual($0, .critical)
            answers.fulfill()
        }
        portal.warn?(255)
        previewer.shown = {
            XCTAssertEqual($0, file.absoluteString)
            answers.fulfill()
        }
        services.filePreviews?.show { PlatformFilePreview(file: file, title: "") }
        wait(for: [answers], timeout: 5)
        XCTAssertEqual(services.capturePermissions.status(of: .video), .granted)
        [place, memory].forEach { $0.cancel() }
    }

    func testTheUsageOfTheClientComesFromTheKernel() throws {
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/proc/self/stat"))
        install(linux())
        XCTAssertGreaterThan(try XCTUnwrap(Platform.current.processUsage.memoryBytes), 1 << 20)
    }

    func testTheServicesComeWhenTheBusAnswersLate() {
        let bus = DispatchSemaphore(value: 0), arrived = expectation(description: "the services are there"), changed = expectation(description: "the settings are read again")
        ClientServices.arrived = { arrived.fulfill() }
        defer { ClientServices.arrived = {} }
        ClientServices.install(answers: { bus.wait(); return true }) { Platform.install(linux(portal: Portal(), idle: 4_200)) }
        XCTAssertFalse(Platform.current is LinuxPlatform)
        let stop = LoomStandardLibrary.reduceMotionSource?.observe { changed.fulfill() }
        bus.signal()
        wait(for: [changed, arrived], timeout: 10)
        XCTAssertEqual(Platform.current.input.idleTime, 4.2)
        stop?()
    }

    func testABusThatFailsLateIsNotAskedAgain() {
        let bus = DispatchSemaphore(value: 0), arrived = expectation(description: "the bus is gone")
        ClientServices.arrived = { arrived.fulfill() }
        defer { ClientServices.arrived = {} }
        ClientServices.install(answers: { bus.wait(); return false }) { XCTFail("there is no bus") }
        bus.signal()
        wait(for: [arrived], timeout: 10)
    }

    private final class SilentBus: LinuxMicrophoneBus {
        func record(device: UInt32?, _ handler: @escaping (PlatformMicrophoneEvent) -> Void) throws -> PlatformObservation { throw PlatformMicrophoneError.denied }
    }

    func testTheMicrophoneIsReachedAfterInstall() {
        LinuxCaptureDevices.hostMicrophone = SilentBus()
        defer { LinuxCaptureDevices.hostMicrophone = nil }
        install(linux())
        XCTAssertThrowsError(try Platform.current.captureDevices.startMicrophone(uniqueID: nil, on: .main) { _ in }) { XCTAssertEqual($0 as? PlatformMicrophoneError, .denied) }
    }

    func testLinksOpenThroughThePortalAfterInstall() throws {
        let portal = Portal()
        install(linux(portal: portal))
        XCTAssertTrue(Platform.current.workspace.open(try url("https://telegram.org/faq")))
        XCTAssertTrue(Platform.current.workspace.open(try url("mailto:a@example.org")))
        XCTAssertFalse(Platform.current.workspace.open(try url("javascript:alert(1)")))
        XCTAssertEqual(portal.opened, ["https://telegram.org/faq", "mailto:a@example.org"])
    }

    func testFilePanelsAskThePortal() {
        let portal = Portal()
        let services = linux(portal: portal)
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
        let services = linux(notifications: daemon)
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
        install(linux(portal: Portal()))
        let workspace = try XCTUnwrap(Platform.current.workspace as? PortalWorkspace)
        XCTAssertNotNil(workspace.linkHandler)
        workspace.linkHandler = ClientServices.links(launcher)
        workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        let entry = folder.appendingPathComponent("applications/org.telegram.LinkHandler.tg.desktop")
        let hidden = try String(contentsOf: entry, encoding: .utf8)
        XCTAssertTrue(hidden.contains("\nExec=\(launcher) %u\n") && hidden.contains("\nNoDisplay=true\n"), hidden)
        let icon = folder.appendingPathComponent("app/icon.png")
        try files.createDirectory(at: icon.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: icon)
        workspace.linkHandler = ClientServices.links(launcher)
        workspace.becomeDefaultApplication(toOpenURLsWithScheme: "tg")
        let shown = try String(contentsOf: entry, encoding: .utf8)
        XCTAssertTrue(shown.contains("\nIcon=\(icon.path)\n") && !shown.contains("NoDisplay"), shown)
        let list = try String(contentsOf: folder.appendingPathComponent("mimeapps.list"), encoding: .utf8)
        XCTAssertTrue(list.hasPrefix("[Default Applications]\nx-scheme-handler/tg=org.telegram.LinkHandler.tg.desktop;\n"), list)
    }

    func testTheIdleTimeOfGNOMEComesOverTheSessionBus() throws {
        let bus = try SessionBus(SessionBus.idleTime)
        setenv("DBUS_SESSION_BUS_ADDRESS", bus.address, 1)
        defer { unsetenv("DBUS_SESSION_BUS_ADDRESS") }
        ClientServices.install()
        XCTAssertEqual(Platform.current.input.idleTime, 4.2)
    }

    func testInputInTheWindowCountsWhereNothingTellsTheIdleTime() {
        var now = 10.0
        let idle = LinuxIdleTime(isWaylandSession: true, mutter: { nil }, screenSaver: { nil }, clock: { now })
        LinuxPlatform.idle = idle
        defer { LinuxPlatform.idle = nil }
        now = 40
        XCTAssertEqual(idle.current, 30)
        ClientServices.inputReceived()
        XCTAssertEqual(idle.current, 0)
    }

    func testTheNetworkStaysTheOneOfTheClient() {
        let network = PortalNetwork(bus: Portal())
        Platform.install(Platform.headless(network: network))
        XCTAssertTrue(linux(portal: Portal()).network === network)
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

    func testFilePanelsAskTheDialogs() {
        let dialogs = Dialogs()
        let services = ClientServices.windows(shell: Shell(), displays: Displays(), dialogs: dialogs)
        let chosen = expectation(description: "a file is chosen")
        services.filePanels.open(PlatformOpenPanelRequest(), host: .floating) { result in
            XCTAssertEqual(result.value?.map(\.lastPathComponent), ["a.txt"])
            chosen.fulfill()
        }
        XCTAssertEqual(dialogs.requests.map(\.mode), [.open])
        wait(for: [chosen], timeout: 5)
    }

    func testADialogNeedsAWindowOfTheClient() {
        let request = WindowsFileDialogRequest(open: PlatformOpenPanelRequest(), host: .sheet(window: Stranger())), answered = expectation(description: "the dialog answers")
        let session = HostFileDialogs().present(request) {
            XCTAssertEqual($0, .failed)
            answered.fulfill()
        }
        XCTAssertNotNil(session)
        wait(for: [answered], timeout: 60)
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

func linux(portal: Portal? = nil, notifications: DesktopNotificationBus? = nil, monitors: LinuxDisplaySource? = nil, idle: UInt64? = nil, media: HostMediaBus? = nil, sounds: HostSounds? = nil,
           previewer: LinuxPreviewerBus? = nil, clipboard: DesktopClipboardBus? = nil) -> LinuxPlatform {
    LinuxPlatform(portal: portal, notifications: notifications, monitors: monitors, idle: LinuxIdleTime(isWaylandSession: true, mutter: { idle }, screenSaver: { nil }), media: media, sounds: sounds,
                  previewer: previewer, clipboard: clipboard)
}

final class Portal: PortalBus, PortalWorkspaceBus, PortalLocationBus, PortalInhibitBus, PortalCameraBus, PortalAppearanceBus, PortalMemoryBus, PortalNetworkBus {
    let uniqueName = ":1.1"
    var settings = PortalAppearanceSnapshot() { didSet { changed?(.changed) } }
    private(set) var warn: ((UInt8) -> Void)?
    private(set) var opened: [String] = []
    private(set) var requests: [PortalFileChooserRequest.Method] = []
    private var response: ((PortalFileChooserResponse) -> Void)?
    private var answered: ((UInt32) -> Void)?
    private var changed: ((PortalAppearanceSignal) -> Void)?
    private var located: ((PortalLocationUpdate) -> Void)?

    func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(settings) }

    func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
        changed = handler
        return PlatformBlockObservation({})
    }

    func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) { reply(nil) }
    func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }

    func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation {
        warn = handler
        return PlatformBlockObservation({})
    }

    func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
        answered = handler
        return PlatformBlockObservation({})
    }

    func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation {
        located = handler
        return PlatformBlockObservation({})
    }

    func createSession(token: String, accuracy: UInt32, reply: @escaping (String?) -> Void) { reply("/session") }

    func start(session: String, token: String, reply: @escaping (String?) -> Void) {
        reply("/request")
        answered?(0)
        located?(PortalLocationUpdate(latitude: 50.45, longitude: 30.52, accuracy: 10))
    }

    func accessCamera(token: String, reply: @escaping (String?) -> Void) {
        reply("/request")
        answered?(0)
    }

    func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) { reply(nil) }
    func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func close(session: String) {}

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

private final class Monitors: LinuxDisplaySource {
    private var monitors = [LinuxMonitor(name: "a", geometry: LinuxRect(x: 0, y: 0, width: 1920, height: 1080), isPrimary: true)]
    private var changed: (() -> Void)?

    func currentMonitors() -> [LinuxMonitor] { monitors }

    func observeDisplayChanges(_ handler: @escaping () -> Void) -> PlatformObservation {
        changed = handler
        return PlatformBlockObservation({})
    }

    func connect() {
        monitors.append(LinuxMonitor(name: "b", geometry: LinuxRect(x: 1920, y: 0, width: 1280, height: 720), scale: 2))
        changed?()
    }
}

private final class Previewer: LinuxPreviewerBus {
    var shown: ((String) -> Void)?

    func showPreview(uri: String, reply: @escaping (Bool) -> Void) {
        shown?(uri)
        reply(true)
    }

    func hidePreview() {}

    func observePreviewer(_ isVisible: @escaping (Bool) -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
}

private final class Board: DesktopClipboardBus {
    let formats: [String] = []
    var offered: (() -> Void)?
    private(set) var contents: [String: Data] = [:]

    func observeOtherOwners(_ handler: @escaping ([String]) -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
    func read(_ format: String, limit: Int) -> Data? { nil }
    func release() {}

    func offer(_ contents: [DesktopClipboardContent]) -> Bool {
        self.contents = Dictionary(contents.map { ($0.format, $0.data) }) { $1 }
        offered?()
        offered = nil
        return true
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

private final class Stranger: WindowsParentWindow {
    let windowHandle: UInt64 = 1
    func observeClose(_ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation({}) }
}

private final class Dialogs: WindowsFileDialogDriver {
    private final class Session: WindowsFileDialogSession {
        func cancel() {}
    }

    private(set) var requests: [WindowsFileDialogRequest] = []

    func present(_ request: WindowsFileDialogRequest, completion: @escaping (WindowsFileDialogResponse) -> Void) -> WindowsFileDialogSession? {
        requests.append(request)
        completion(.chosen(["C:\\Folder\\a.txt"]))
        return Session()
    }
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
