import Foundation
import IsolatedProcess
import PlatformServices
import PlatformWindows
import WindowsServices
import XCTest
#if os(Windows)

final class WindowsServicesTests: XCTestCase {
    private var previous: PlatformServicing?

    override func setUp() {
        previous = Platform.current
        Platform.installAudio(nil)
        Platform.installSystemProxy(nil)
        Platform.install(Platform.headless())
    }

    override func tearDown() {
        Platform.installAudio(nil)
        Platform.installSystemProxy(nil)
        previous.map(Platform.install)
    }

    func testInstallPutsTheFontsAndTheInputBehindPlatformCurrent() {
        let input = Platform.headless().input
        XCTAssertFalse(Platform.current.fonts is WindowsFonts)
        XCTAssertTrue(WindowsServices.install(options: WindowsServices.Options(input: input)))
        XCTAssertTrue(Platform.current.fonts is WindowsFonts)
        XCTAssertTrue(Platform.current.input === input)
    }

    func testTheServicesAreInstalledOnceAndLeaveAnotherPlatformAlone() {
        XCTAssertTrue(WindowsServices.install())
        let first = Platform.current
        XCTAssertFalse(WindowsServices.install())
        XCTAssertTrue(Platform.current === first)
        let other = WindowHost(base: first)
        Platform.install(other)
        XCTAssertFalse(WindowsServices.install())
        XCTAssertTrue(Platform.current === other)
    }

    func testTheWindowHostBuildsOnTheInstalledServices() {
        let input = Platform.headless().input
        WindowsServices.install(options: WindowsServices.Options(input: input))
        ProcessIsolatedBackend.install()
        Platform.install(WindowHost(base: Platform.current))
        XCTAssertTrue(Platform.current.fonts is WindowsFonts)
        XCTAssertTrue(Platform.current.input === input)
    }

    func testTheEmojiOfThisComputerAreKnownAfterTheInstall() throws {
        XCTAssertEqual(Platform.current.fonts.typeface(named: "AppleColorEmoji", size: 20).glyphCount, 0)
        WindowsServices.install()
        let emoji = Platform.current.fonts.typeface(named: "AppleColorEmoji", size: 20)
        guard emoji.glyphCount > 0 else { throw XCTSkip("no emoji font") }
        XCTAssertTrue(emoji.renders("😀🍕"))
        XCTAssertEqual(emoji.glyphCount(in: "👍🏽"), 1)
        XCTAssertEqual(emoji.glyphCount(in: "🍕🏻"), 2)
    }

    func testInstallWiresWindowsAudioAndKeepsItUnderWindowHost() {
        XCTAssertTrue(Platform.current.audio is UnavailableAudio)
        XCTAssertTrue(WindowsServices.install())
        XCTAssertTrue(Platform.current.audio is WindowsAudio)
        let installedAudio = Platform.current.audio
        Platform.install(WindowHost(base: Platform.current))
        XCTAssertTrue(Platform.current.audio is WindowsAudio)
        XCTAssertTrue(Platform.current.audio === installedAudio)
        Platform.installAudio(nil)
        XCTAssertTrue(Platform.current.audio is UnavailableAudio)
    }

    func testCustomAudioOptionIsInstalledAndKeptUnderWindowHost() {
        let custom = UnavailableAudio()
        XCTAssertTrue(WindowsServices.install(options: WindowsServices.Options(audio: custom)))
        XCTAssertTrue(Platform.current.audio === custom)
        Platform.install(WindowHost(base: Platform.current))
        XCTAssertTrue(Platform.current.audio === custom)
    }

    func testRejectedInstallLeavesInstalledAudioUntouched() {
        let replacement = UnavailableAudio()
        XCTAssertTrue(WindowsServices.install())
        let firstAudio = Platform.current.audio
        XCTAssertTrue(firstAudio is WindowsAudio)
        XCTAssertFalse(WindowsServices.install(options: WindowsServices.Options(audio: replacement)))
        XCTAssertTrue(Platform.current.audio === firstAudio)

        let existing = UnavailableAudio()
        Platform.installAudio(existing)
        Platform.install(WindowHost(base: Platform.current))
        XCTAssertFalse(WindowsServices.install())
        XCTAssertTrue(Platform.current.audio === existing)
    }

    func testLiveWindowsAudioAfterInstallAndWindowHost() throws {
        XCTAssertTrue(WindowsServices.install())
        Platform.install(WindowHost(base: Platform.current))
        let audio = Platform.current.audio
        XCTAssertTrue(audio is WindowsAudio)

        let clock = audio.makeHostClock()
        XCTAssertTrue(clock.setRate(1.0, anchoredAt: 0))
        let t0 = clock.seconds
        Thread.sleep(forTimeInterval: 0.03)
        let t1 = clock.seconds
        Thread.sleep(forTimeInterval: 0.03)
        let t2 = clock.seconds
        XCTAssertGreaterThan(t1, t0)
        XCTAssertGreaterThan(t2, t1)

        let observation = try XCTUnwrap(audio.observeDefaultOutput {})
        observation.cancel()

        let source = CountingSilentPCMSource()
        guard let output = audio.makeOutput(PlatformPCMFormat(sampleRate: 44_100, channels: 2), speed: 1, gain: 0, source: source) else {
            throw XCTSkip("no sound device")
        }
        defer { output.close() }
        XCTAssertTrue(output.start())
        XCTAssertTrue(output.isRunning)
        let deadline = Date(timeIntervalSinceNow: 1.0)
        while source.calls == 0 && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertGreaterThan(source.calls, 0)
        output.stop()
        XCTAssertFalse(output.isRunning)
        output.close()
    }

    func testInstallWiresWindowsSystemProxyAndSurvivesWindowHost() {
        XCTAssertTrue(Platform.current.systemProxy is NoopSystemProxy)
        XCTAssertTrue(WindowsServices.install())
        XCTAssertTrue(Platform.current.systemProxy is WindowsSystemProxy)
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === WindowsSystemProxy.system)

        Platform.install(WindowHost(base: Platform.current))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === WindowsSystemProxy.system)

        _ = Platform.current.systemProxy.currentSettings()
    }

    func testInstallUsesCustomSystemProxyAndDoesNotOverwriteWhenAlreadyInstalled() {
        final class FakeHost: WindowsSystemProxyHost, @unchecked Sendable {
            func currentUserProxyConfig() -> SystemProxySettings? {
                SystemProxySettings(proxy: "socks=127.0.0.1:1080")
            }
            func autoProxy(for url: String, autoDetect: Bool, autoConfigURL: String?) -> WindowsWinHTTPProxyResult? {
                nil
            }
        }

        let custom = WindowsSystemProxy(host: FakeHost())
        XCTAssertTrue(WindowsServices.install(options: WindowsServices.Options(systemProxy: custom)))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === custom)
        XCTAssertEqual(Platform.current.systemProxy.currentSettings().proxy, "socks=127.0.0.1:1080")

        let replacement = WindowsSystemProxy(host: FakeHost())
        XCTAssertFalse(WindowsServices.install(options: WindowsServices.Options(systemProxy: replacement)))
        XCTAssertTrue((Platform.current.systemProxy as AnyObject) === custom)
    }
}

private final class CountingSilentPCMSource: PlatformPCMSource {
    private let lock = NSLock()
    private var renderedCalls = 0

    var calls: Int { lock.withLock { renderedCalls } }

    func render(into bytes: inout [UInt8], count: Int) -> Int {
        let limit = min(count, bytes.count)
        for index in 0 ..< limit {
            bytes[index] = 0
        }
        lock.withLock { renderedCalls += 1 }
        return limit
    }
}

private final class WindowHost: PlatformServicing {
    private let base: PlatformServicing
    init(base: PlatformServicing) { self.base = base }
    var workspace: PlatformWorkspace { base.workspace }
    var accessibility: PlatformAccessibility { base.accessibility }
    var pasteboard: PlatformPasteboard { base.pasteboard }
    var screens: PlatformScreens { base.screens }
    var cursor: PlatformCursor { base.cursor }
    var haptics: PlatformHaptics { base.haptics }
    var sounds: PlatformSounds { base.sounds }
    var notifications: PlatformNotifications { base.notifications }
    var mapSnapshots: PlatformMapSnapshots { base.mapSnapshots }
    var filePanels: PlatformFilePanels { base.filePanels }
    var sharing: PlatformSharing { base.sharing }
    var mediaControls: PlatformMediaControls { base.mediaControls }
    var capturePermissions: PlatformCapturePermissions { base.capturePermissions }
    var location: PlatformLocation { base.location }
    var userVerification: PlatformUserVerification { base.userVerification }
    var application: PlatformApplication { base.application }
    var input: PlatformInput { base.input }
    var glass: PlatformGlassFactory { base.glass }
    var fonts: PlatformFonts { base.fonts }
    var formulaFonts: PlatformFormulaFonts { base.formulaFonts }
    var compositor: PlatformCompositor { base.compositor }
    func pasteboard(named name: String) -> PlatformPasteboard { base.pasteboard(named: name) }
}
#endif
