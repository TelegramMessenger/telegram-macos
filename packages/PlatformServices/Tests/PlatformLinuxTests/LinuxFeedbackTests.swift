import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxFeedbackTests: XCTestCase {
    private final class Host: LinuxCursorHost, LinuxSoundHost {
        var applied: [LinuxCursorName] = [], systemURLs: [URL] = [], files: [URL] = [], names: [String] = []
        func applyCursor(_ cursor: LinuxCursorName) { applied.append(cursor) }
        func setCursorVisible(_ visible: Bool) {}
        func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
        func bell() {}
        func playSystemSound(fileURL: URL) -> Bool { systemURLs.append(fileURL); return true }
        func makeSound(named name: String) -> LinuxSoundPlayback? { names.append(name); return nil }
        func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback? { files.append(fileURL); return nil }
        func makeSound(data: Data) -> LinuxSoundPlayback? { nil }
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

    func testCursorStackStartsFromTheDefaultCursor() {
        let host = Host(), feedback = LinuxFeedback(cursorHost: host, soundHost: host)
        feedback.push(.openHand)
        feedback.push(.closedHand)
        for _ in 0 ..< 3 { feedback.pop() }
        XCTAssertEqual(host.applied, [.grab, .grabbing, .grab, .default])
    }

    func testSoundsOnlyReachTheHostForLocalFilesAndPlainNames() throws {
        let host = Host(), feedback = LinuxFeedback(cursorHost: host, soundHost: host)
        for value in ["file://server/share/bell.oga", "file://user@localhost/tmp/bell.oga", "file:bell.oga", "file:///tmp/bell%00.oga", "https://example.com/bell.oga"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(feedback.playSystemSound(contentsOf: url))
            XCTAssertNil(feedback.sound(contentsOf: url, byReference: true))
        }
        let local = try XCTUnwrap(URL(string: "file://LOCALHOST/tmp/my%20bell.oga"))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: local))
        _ = feedback.sound(contentsOf: local, byReference: false)
        XCTAssertEqual(host.systemURLs, [local])
        XCTAssertEqual(host.files, [local])
        for name in ["", "bad\0name", "../escape", "message-new-instant"] { _ = feedback.sound(named: name) }
        XCTAssertEqual(host.names, ["message-new-instant"])
    }
}
