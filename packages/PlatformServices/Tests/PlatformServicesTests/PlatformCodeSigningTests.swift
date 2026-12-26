import Foundation
import PlatformServices
import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

final class PlatformCodeSigningTests: XCTestCase {
    private let codeSigning = Platform.headless().codeSigning

    func testCodeWithoutSignaturesMeetsNoRequirement() {
        let bundle = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        for text in ["anchor apple", "identifier \"org.telegram.agent-harness\"", ""] {
            XCTAssertEqual(codeSigning.check(bundleAt: bundle, requirement: text), .unsigned)
            XCTAssertNil(codeSigning.requirement(text))
        }
    }

    func testInstalledCodeSigningSurvivesOverlayAndRespectsPlatformOverride() {
        let previous = Platform.current
        let installed = UnsignedCode()
        let own = UnsignedCode()
        defer {
            Platform.installCodeSigning(nil)
            Platform.install(previous)
        }
        Platform.installCodeSigning(nil)
        Platform.install(Platform.headless())
        XCTAssertTrue(Platform.current.codeSigning is UnsignedCode)
        XCTAssertTrue(Platform.installCodeSigning(installed))
        XCTAssertTrue(Platform.current.codeSigning === installed)

        Platform.install(OverlayPlatform(base: Platform.current))
        XCTAssertTrue(Platform.current.codeSigning === installed)

        Platform.install(Platform.headless(codeSigning: own))
        XCTAssertTrue(Platform.current.codeSigning === own)
        XCTAssertFalse(Platform.installCodeSigning(installed))
        XCTAssertTrue(Platform.current.codeSigning === own)

        Platform.install(CustomCodeSigningOverlay(base: Platform.current, codeSigning: own))
        XCTAssertTrue(Platform.current.codeSigning === own)
        XCTAssertFalse(Platform.installCodeSigning(installed))

        XCTAssertTrue(Platform.installCodeSigning(nil))
        Platform.install(Platform.headless())
        XCTAssertTrue(Platform.current.codeSigning is UnsignedCode)
        XCTAssertFalse(Platform.current.codeSigning === installed)
        XCTAssertFalse(Platform.current.codeSigning === own)
    }

    private class OverlayPlatform: PlatformServicing {
        let base: PlatformServicing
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

    private final class CustomCodeSigningOverlay: PlatformServicing {
        private let base: PlatformServicing
        let codeSigning: PlatformCodeSigning
        init(base: PlatformServicing, codeSigning: PlatformCodeSigning) {
            self.base = base
            self.codeSigning = codeSigning
        }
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

    #if os(Linux)
    #if canImport(Glibc)
    private let stream = Int32(SOCK_STREAM.rawValue)
    #else
    private let stream = SOCK_STREAM
    #endif

    func testThePeerOfAUnixSocketIsTheProcessAtItsOtherEnd() throws {
        var pair: [Int32] = [-1, -1]
        XCTAssertEqual(socketpair(AF_UNIX, stream, 0, &pair), 0)
        let peer = try XCTUnwrap(codeSigning.peer(ofSocket: pair[0]))
        XCTAssertEqual(peer.processIdentifier, getpid())
        XCTAssertEqual(peer.processVersion, UInt32(truncatingIfNeeded: try XCTUnwrap(LinuxProcessStatus(getpid())).startTime))
        XCTAssertEqual(codeSigning.peer(ofSocket: pair[1]), peer)
        pair.forEach { close($0) }
        XCTAssertNil(codeSigning.peer(ofSocket: pair[0]))
    }

    func testOtherDescriptorsHaveNoPeer() {
        let network = socket(AF_INET, stream, 0), unconnected = socket(AF_UNIX, stream, 0), file = open("/dev/null", O_RDONLY)
        for descriptor in [network, unconnected, file, -1] {
            XCTAssertNil(codeSigning.peer(ofSocket: descriptor))
        }
        [network, unconnected, file].forEach { close($0) }
    }

    func testAProcessThatEndedHasNoStatus() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sleep")
        process.arguments = ["30"]
        try process.run()
        let status = try XCTUnwrap(LinuxProcessStatus(process.processIdentifier))
        XCTAssertGreaterThanOrEqual(status.startTime, try XCTUnwrap(LinuxProcessStatus(getpid())).startTime)
        process.terminate()
        process.waitUntilExit()
        XCTAssertNil(LinuxProcessStatus(process.processIdentifier))
        XCTAssertNil(LinuxProcessStatus(-1))
    }
    #endif
}
