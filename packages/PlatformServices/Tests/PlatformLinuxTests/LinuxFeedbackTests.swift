import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxFeedbackTests: XCTestCase {
    private final class CursorHost: LinuxCursorHost {
        var applied: [LinuxCursorName] = []
        var visibility: [Bool] = []
        func applyCursor(_ cursor: LinuxCursorName) { applied.append(cursor) }
        func setCursorVisible(_ visible: Bool) { visibility.append(visible) }
    }

    private final class Playback: LinuxSoundPlayback {
        var volume: Float = 0.5
        func play() -> Bool { true }
        func stop() -> Bool { true }
    }

    private final class SoundHost: LinuxSoundHost {
        func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
        var bells = 0
        var systemURLs: [URL] = []
        var files: [(URL, Bool)] = []
        func bell() { bells += 1 }
        func playSystemSound(fileURL: URL) -> Bool { systemURLs.append(fileURL); return true }
        func makeSound(named name: String) -> LinuxSoundPlayback? { Playback() }
        func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback? { files.append((fileURL, byReference)); return Playback() }
        func makeSound(data: Data) -> LinuxSoundPlayback? { Playback() }
    }

    func testMapsEveryCursorShapeToFreedesktopNames() {
        XCTAssertEqual(LinuxCursorName(.arrow).rawValue, "default")
        XCTAssertEqual(LinuxCursorName(.pointingHand).rawValue, "pointer")
        XCTAssertEqual(LinuxCursorName(.iBeam).rawValue, "text")
        XCTAssertEqual(LinuxCursorName(.openHand).rawValue, "grab")
        XCTAssertEqual(LinuxCursorName(.closedHand).rawValue, "grabbing")
        XCTAssertEqual(LinuxCursorName(.crosshair).rawValue, "crosshair")
        XCTAssertEqual(LinuxCursorName(.resizeLeftRight).rawValue, "ew-resize")
        XCTAssertEqual(LinuxCursorName(.resizeUpDown).rawValue, "ns-resize")
        XCTAssertEqual(LinuxCursorName(.operationNotAllowed).rawValue, "not-allowed")
        XCTAssertEqual(LinuxCursorName(.dragCopy).rawValue, "copy")
        XCTAssertEqual(LinuxCursorName(.contextualMenu).rawValue, "context-menu")
        XCTAssertEqual(LinuxCursorName(.frameResize(.topLeft)).rawValue, "nwse-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.bottomRight)).rawValue, "nwse-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.topRight)).rawValue, "nesw-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.bottomLeft)).rawValue, "nesw-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.left)).rawValue, "ew-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.right)).rawValue, "ew-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.top)).rawValue, "ns-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.bottom)).rawValue, "ns-resize")
    }

    func testFileSoundsOnlyReachTheHostForLocalURLsAndValidNames() throws {
        let cursor = CursorHost()
        let host = SoundHost()
        let feedback = LinuxFeedback(cursorHost: cursor, soundHost: host)
        feedback.beep()
        XCTAssertEqual(host.bells, 1)
        feedback.set(.pointingHand)
        XCTAssertEqual(cursor.applied, [.pointer])
        for value in ["file://server/share/bell.oga", "file://user@localhost/tmp/bell.oga", "file:bell.oga", "file:///tmp/bell%00.oga"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(feedback.playSystemSound(contentsOf: url))
            XCTAssertNil(feedback.sound(contentsOf: url, byReference: true))
        }
        XCTAssertNil(feedback.sound(named: "../escape"))
        let local = try XCTUnwrap(URL(string: "file://LOCALHOST/tmp/my%20bell.oga"))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: local))
        XCTAssertNotNil(feedback.sound(contentsOf: local, byReference: false))
        XCTAssertEqual(host.systemURLs, [local])
        XCTAssertEqual(host.files.map { $0.0 }, [local])
    }
}
