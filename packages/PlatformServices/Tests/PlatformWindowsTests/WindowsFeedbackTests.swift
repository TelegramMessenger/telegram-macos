import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFeedbackTests: XCTestCase {
    private final class CursorHost: WindowsCursorHost {
        var applied: [WindowsCursorResource] = []
        var visibility: [Bool] = []
        func applyCursor(_ resource: WindowsCursorResource) { applied.append(resource) }
        func setCursorVisible(_ visible: Bool) { visibility.append(visible) }
    }

    private final class Playback: WindowsSoundPlayback {
        var volume: Float = 0.5
        func play() -> Bool { true }
        func stop() -> Bool { true }
    }

    private final class SoundHost: WindowsSoundHost {
        func isAudible(_ output: PlatformSoundOutput) -> Bool { true }
        var beeps = 0
        var systemURLs: [URL] = []
        func beep() { beeps += 1 }
        func playSystemSound(fileURL: URL) -> Bool { systemURLs.append(fileURL); return true }
        func makeSound(named name: String) -> WindowsSoundPlayback? { Playback() }
        func makeSound(fileURL: URL, byReference: Bool) -> WindowsSoundPlayback? { Playback() }
        func makeSound(data: Data) -> WindowsSoundPlayback? { Playback() }
    }

    func testCursorResourceMappingCoversAllShapes() {
        XCTAssertEqual(WindowsCursorResource(.arrow), .arrow)
        XCTAssertEqual(WindowsCursorResource(.contextualMenu), .arrow)
        XCTAssertEqual(WindowsCursorResource(.iBeam), .iBeam)
        XCTAssertEqual(WindowsCursorResource(.crosshair), .crosshair)
        XCTAssertEqual(WindowsCursorResource(.pointingHand), .hand)
        XCTAssertEqual(WindowsCursorResource(.openHand), .hand)
        XCTAssertEqual(WindowsCursorResource(.closedHand), .hand)
        XCTAssertEqual(WindowsCursorResource(.dragCopy), .hand)
        XCTAssertEqual(WindowsCursorResource(.resizeLeftRight), .sizeWE)
        XCTAssertEqual(WindowsCursorResource(.resizeUpDown), .sizeNS)
        XCTAssertEqual(WindowsCursorResource(.operationNotAllowed), .no)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.topLeft)), .sizeNWSE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.bottomRight)), .sizeNWSE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.topRight)), .sizeNESW)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.bottomLeft)), .sizeNESW)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.left)), .sizeWE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.right)), .sizeWE)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.top)), .sizeNS)
        XCTAssertEqual(WindowsCursorResource(.frameResize(.bottom)), .sizeNS)
    }

    func testWindowsHostWiringRoutesCursorAndBeep() {
        let cursor = CursorHost()
        let sound = SoundHost()
        let feedback = WindowsFeedback(cursorHost: cursor, soundHost: sound)
        feedback.set(.pointingHand)
        feedback.beep()
        let localURL = URL(fileURLWithPath: "/tmp/sound.wav")
        XCTAssertTrue(feedback.playSystemSound(contentsOf: localURL))
        XCTAssertEqual(cursor.applied, [.hand])
        XCTAssertEqual(sound.beeps, 1)
        XCTAssertEqual(sound.systemURLs, [localURL])
    }
}
