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
        Platform.install(Platform.headless())
    }

    override func tearDown() { previous.map(Platform.install) }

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
