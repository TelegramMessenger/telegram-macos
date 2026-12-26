import Foundation
import IsolatedProcess
import LinuxServices
import PlatformLinux
import PlatformServices
import XCTest
#if os(Linux)

final class LinuxServicesTests: XCTestCase {
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    private var previous: PlatformServicing?

    override func setUp() {
        previous = Platform.current
        Platform.installCodeSigning(nil)
    }
    override func tearDown() {
        Platform.installSystemProxy(nil)
        Platform.installCodeSigning(nil)
        previous.map(Platform.install)
    }

    private final class Sharing: DesktopShareTransport {
        var requests: [DesktopShareRequest] = []

        func showShareUI(_ request: DesktopShareRequest, for window: AnyObject, completion: @escaping (Bool) -> Void) {
            requests.append(request)
            completion(true)
        }
    }

    private final class Network: PlatformNetwork {
        func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class Passkeys: PlatformPasskeys {
        func assert(relyingParty: String, challenge: Data, anchor: PlatformWindow?, completion: @escaping (PlatformPasskeyAssertion?) -> Void) { completion(nil) }
    }

    private class Elsewhere: PlatformServicing {
        let base: PlatformServicing
        init(_ base: PlatformServicing = Platform.headless()) { self.base = base }
        var workspace: PlatformWorkspace { base.workspace }
        var accessibility: PlatformAccessibility { base.accessibility }
        var pasteboard: PlatformPasteboard { base.pasteboard }
        var screens: PlatformScreens { base.screens }
        var cursor: PlatformCursor { base.cursor }
        var haptics: PlatformHaptics { base.haptics }
        var sounds: PlatformSounds { base.sounds }
        var notifications: PlatformNotifications { base.notifications }
        var filePanels: PlatformFilePanels { base.filePanels }
        var sharing: PlatformSharing { base.sharing }
        var mediaControls: PlatformMediaControls { base.mediaControls }
        var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
        var location: PlatformLocation { base.location }
        var userVerification: PlatformUserVerification { base.userVerification }
        var application: PlatformApplication { base.application }
        var input: PlatformInput { base.input }
        var glass: PlatformGlassFactory { base.glass }
        var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
        var compositor: PlatformCompositor { base.compositor }
        func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
    }

    private final class PassingOn: Elsewhere {
        var audio: PlatformAudio { base.audio }
    }

    func testTheBaseCarriesTheLinuxFontsAndNoHostUnlessOneIsGiven() {
        let platform = LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers())
        XCTAssertTrue(platform.fonts is LinuxFonts)
        XCTAssertFalse(platform.sharing is DesktopSharing)
        XCTAssertFalse(platform.captureProtection is LinuxCaptureProtection)
    }

    func testHostsHandedToTheOptionsAreInstalled() {
        let sharing = Sharing(), input = Platform.headless().input
        var requests: [String] = []
        let options = LinuxServices.Options(sharing: sharing, hyprland: { requests.append($0); return "ok" }, input: input)
        let platform = LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers(), options: options)
        XCTAssertTrue(platform.input === input && platform.sharing is DesktopSharing)
        let shared = expectation(description: "shared")
        platform.sharing.showPicker(items: [.url(URL(string: "https://example.org/")!)], relativeTo: .zero, in: NSObject(), preferredEdge: .maxY) { isShared in
            XCTAssertTrue(isShared)
            shared.fulfill()
        }
        wait(for: [shared], timeout: 3)
        XCTAssertEqual(sharing.requests.count, 1)
        XCTAssertTrue(platform.captureProtection.setProtected(true, for: .window(0xab)))
        XCTAssertEqual(requests, ["/dispatch setprop address:0xab no_screen_share 1"])
    }

    func testTheNetworkPasskeysAndCaptureDevicesOfTheStartFileStayUnderPlatformCurrent() {
        let network = Network(), devices = HeadlessCaptureDevices(), passkeys = Passkeys(), codeSigning = UnsignedCode(verifySignature: { signature, message, algorithm, certificate in (signature, message, algorithm, certificate) == (Data([1]), Data([2]), .ecdsaSHA256, Data([3])) })
        let callSound = LinuxCallSound(native: LinuxNativeCallSound(served: { true }, open: { _ in 2 }, read: { _, _, _ in -1 }, close: { _ in }), microphone: nil)
        let platform = LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers(), options: LinuxServices.Options(network: network, passkeys: passkeys, captureDevices: devices, codeSigning: codeSigning, callSound: callSound))
        XCTAssertTrue(platform.network === network && platform.passkeys === passkeys && platform.captureDevices === devices && platform.codeSigning === codeSigning && platform.callSound === callSound)
        XCTAssertTrue(platform.codeSigning.verify(Data([1]), of: Data([2]), algorithm: .ecdsaSHA256, certificate: Data([3])) && platform.callSound.isSupported)
        let plain = LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers())
        XCTAssertNotNil(plain.network.session(.ephemeral, handlers: PlatformSessionHandlers()))
        XCTAssertFalse(plain.network === network || plain.codeSigning === codeSigning || plain.codeSigning.verify(Data([1]), of: Data([2]), algorithm: .ecdsaSHA256, certificate: Data([3])) || plain.callSound === callSound || plain.callSound.isSupported)
    }

    func testWithoutAHyprlandRequestNothingIsProtected() {
        let platform = LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers())
        XCTAssertFalse(platform.captureProtection.setProtected(true, for: .window(1)))
    }

    func testTheScreensAndWindowsAreListedInALocalX11SessionOnly() {
        let names = ["DISPLAY", "XDG_SESSION_TYPE", "WAYLAND_DISPLAY"], before = names.map { ProcessInfo.processInfo.environment[$0] }
        defer {
            for (name, value) in zip(names, before) {
                if let value { setenv(name, value, 1) } else { unsetenv(name) }
            }
        }
        names.forEach { unsetenv($0) }
        XCTAssertNil(LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers()).screenSharing)
        setenv("DISPLAY", ":0", 1)
        XCTAssertTrue(LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers()).screenSharing is LinuxX11ScreenSharing)
        let view = NSObject(), settings = PlatformSharePreviewSettings(maximumWidth: 270, maximumHeight: 180, framesPerSecond: 0.5, showsCursor: true)
        let shown = LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers(), options: LinuxServices.Options(shareSurface: { (view, Surface()) })).screenSharing
        XCTAssertTrue(shown?.preview(of: "desktop_capturer_screen_0", settings)?.content === view)
    }

    private final class ScreenCast: PortalScreenCastBus {
        var asked = 0
        func availableSourceTypes(reply: @escaping (UInt32?) -> Void) { asked += 1; reply(1) }
    }

    func testAWaylandSessionSharesThroughThePortalOnlyWhenTheHostGivesItsBus() {
        let names = ["DISPLAY", "XDG_SESSION_TYPE", "WAYLAND_DISPLAY"], before = names.map { ProcessInfo.processInfo.environment[$0] }
        defer {
            for (name, value) in zip(names, before) {
                if let value { setenv(name, value, 1) } else { unsetenv(name) }
            }
        }
        unsetenv("DISPLAY")
        setenv("XDG_SESSION_TYPE", "wayland", 1)
        setenv("WAYLAND_DISPLAY", "wayland-0", 1)
        let bus = ScreenCast()
        XCTAssertNil(LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers()).screenSharing)
        XCTAssertTrue(LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers(), options: LinuxServices.Options(screenCast: bus)).screenSharing is LinuxWaylandScreenSharing)
        XCTAssertEqual(bus.asked, 1)
        setenv("XDG_SESSION_TYPE", "x11", 1)
        unsetenv("WAYLAND_DISPLAY")
        XCTAssertNil(LinuxServices.base(isolatedHelpers: HeadlessIsolatedHelpers(), options: LinuxServices.Options(screenCast: bus)).screenSharing)
        XCTAssertEqual(bus.asked, 1)
    }

    func testTheServicesFitTheInstallOfTheBackendAndInstallItOnce() {
        var backends = 0
        let services = LinuxServices.services(LinuxServices.Options(followsTimeZone: false))
        ProcessIsolatedBackend.install(directory: Self.programs) { backend in
            backends += 1
            return services(backend)
        }
        XCTAssertEqual(backends, 1)
        XCTAssertTrue(Platform.current.fonts is LinuxFonts)
    }

    func testInstallLeavesAPlatformThatWasSetBeforeAlone() {
        let before = Elsewhere()
        Platform.install(before)
        XCTAssertFalse(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false)))
        XCTAssertTrue(Platform.current === before)
        Platform.install(Platform.headless())
        XCTAssertTrue(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false)))
        XCTAssertTrue(Platform.current.fonts is LinuxFonts)
        let first = Platform.current
        XCTAssertFalse(LinuxServices.install(directory: Self.programs))
        XCTAssertTrue(Platform.current === first)
    }

    func testInstallFollowsTheZoneOfTheSystemAndTheNextInstallStopsTheFirst() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["TZ"] != nil, "TZ names the zone")
        var watching = 0
        let bus = LinuxTimeZoneBus { _ in
            watching += 1
            return PlatformBlockObservation { watching -= 1 }
        }
        LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(timeZone: bus))
        XCTAssertEqual(watching, 1)
        Platform.install(Platform.headless())
        LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false))
        XCTAssertEqual(watching, 0)
    }

    func testTheSoundOutputStaysWhenAWindowPutsItsPlatformInFront() {
        let native = LinuxNativeSound(served: { false }, open: { _, _, _, _ in 2 }, need: { _ in 0 }, put: { _, _, _ in 0 }, run: { _, _ in }, flush: { _ in }, gain: { _, _ in }, speed: { _, _ in },
                                      state: { _ in 0 }, played: { _ in 0 }, close: { _ in }, watch: { _, _ in 2 }, unwatch: { _ in }, devices: { _ in 0 })
        defer { Platform.installAudio(nil) }
        for window in [{ Elsewhere($0) }, { PassingOn($0) }] as [(PlatformServicing) -> PlatformServicing] {
            Platform.installAudio(nil)
            Platform.install(Platform.headless())
            LinuxServices.install(directory: Self.programs)
            XCTAssertTrue(LinuxAudio.install(native))
            Platform.install(window(Platform.current))
            XCTAssertTrue(Platform.current.audio is LinuxAudio)
            Platform.installAudio(nil)
            XCTAssertFalse(Platform.current.audio is LinuxAudio)
            XCTAssertTrue(LinuxAudio.install(native))
            XCTAssertTrue(Platform.current.audio is LinuxAudio)
        }
    }

    func testTheSystemProxyStaysWhenAWindowPutsItsPlatformInFront() {
        defer { Platform.installSystemProxy(nil) }
        for window in [{ Elsewhere($0) }, { PassingOn($0) }] as [(PlatformServicing) -> PlatformServicing] {
            Platform.installSystemProxy(nil)
            Platform.install(Platform.headless())
            XCTAssertTrue(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false)))
            XCTAssertTrue(Platform.current.systemProxy is LinuxSystemProxy)
            Platform.install(window(Platform.current))
            XCTAssertTrue(Platform.current.systemProxy is LinuxSystemProxy)
            Platform.installSystemProxy(nil)
            XCTAssertFalse(Platform.current.systemProxy is LinuxSystemProxy)
        }
    }

    func testInstallUsesCustomSystemProxyAndResolvesThroughFollower() {
        defer { Platform.installSystemProxy(nil) }
        let proxy = LinuxSystemProxy(bus: nil, environment: { ["ALL_PROXY": "socks5://127.0.0.1:1080"] })
        Platform.install(Platform.headless())
        XCTAssertTrue(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false, systemProxy: proxy)))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === proxy)

        let replacement = LinuxSystemProxy(bus: nil)
        XCTAssertFalse(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false, systemProxy: replacement)))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === proxy)

        final class StaticNetwork: PlatformNetwork {
            func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
                queue.async { handler(PlatformNetworkPath(isConnected: true, isMetered: false, address: Data([10, 0, 0, 1]))) }
                return PlatformBlockObservation {}
            }
        }

        let resolved = expectation(description: "resolved")
        let settings = UserDefaults(suiteName: "linux-proxy-test-\(UUID().uuidString)")!
        let follower = SystemProxyFollower(service: Platform.current.systemProxy, network: StaticNetwork(), url: URL(string: "https://149.154.167.50:443/")!, settings: settings)
        let observation = follower.observe { status in
            if status.route == .socks5(SystemProxyEndpoint(host: "127.0.0.1", port: 1080)) {
                resolved.fulfill()
            }
        }
        withExtendedLifetime(observation) { wait(for: [resolved], timeout: 5) }
    }

    func testTheCodeSigningStaysWhenAWindowPutsItsPlatformInFront() {
        let custom = UnsignedCode(verifySignature: { signature, message, algorithm, certificate in
            (signature, message, algorithm, certificate) == (Data([1]), Data([2]), .ecdsaSHA256, Data([3]))
        })
        Platform.install(Platform.headless())
        XCTAssertTrue(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(codeSigning: custom, followsTimeZone: false)))
        XCTAssertTrue(Platform.current.codeSigning === custom)
        Platform.install(Elsewhere(Platform.current))
        XCTAssertTrue(Platform.current.codeSigning === custom)
        XCTAssertTrue(Platform.current.codeSigning.verify(Data([1]), of: Data([2]), algorithm: .ecdsaSHA256, certificate: Data([3])))
        XCTAssertFalse(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false)))
        XCTAssertTrue(Platform.current.codeSigning === custom)

        Platform.install(Platform.headless())
        XCTAssertTrue(LinuxServices.install(directory: Self.programs, options: LinuxServices.Options(followsTimeZone: false)))
        XCTAssertTrue(Platform.current.codeSigning is UnsignedCode)
        XCTAssertFalse(Platform.current.codeSigning === custom)
        Platform.install(Elsewhere(Platform.current))
        XCTAssertTrue(Platform.current.codeSigning is UnsignedCode)
        XCTAssertFalse(Platform.current.codeSigning === custom)
    }
}

private final class Surface: PlatformVideoSurface {
    func show(_ frame: PlatformVideoFrame) {}
    func clear() {}
}
#endif
