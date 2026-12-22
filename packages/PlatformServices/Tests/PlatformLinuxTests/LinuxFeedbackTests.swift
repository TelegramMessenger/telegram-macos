import Foundation
import PlatformLinux
import PlatformServices
import XCTest

final class LinuxFeedbackTests: XCTestCase {
    private final class CursorHost: LinuxCursorHost {
        var applied: [LinuxCursorName] = []
        var visibility: [Bool] = []

        func applyCursor(_ cursor: LinuxCursorName) {
            applied.append(cursor)
        }

        func setCursorVisible(_ visible: Bool) {
            visibility.append(visible)
        }
    }

    private final class HapticsHost: LinuxHapticsHost {
        var events: [(PlatformHapticPattern, PlatformHapticTime)] = []

        func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
            events.append((pattern, performanceTime))
        }
    }

    private final class Playback: LinuxSoundPlayback {
        var volume: Float
        var playCalls = 0
        var stopCalls = 0

        init(volume: Float = 0.5) {
            self.volume = volume
        }

        func play() -> Bool {
            playCalls += 1
            return true
        }

        func stop() -> Bool {
            stopCalls += 1
            return true
        }
    }

    private final class SoundHost: LinuxSoundHost {
        var audible: Set<PlatformSoundOutput> = [.system, .playback]
        func isAudible(_ output: PlatformSoundOutput) -> Bool { audible.contains(output) }
        var bells = 0
        var systemURLs: [URL] = []
        var names: [String] = []
        var files: [(URL, Bool)] = []
        var dataSizes: [Int] = []
        var nextPlayback = Playback()

        func bell() {
            bells += 1
        }

        func playSystemSound(fileURL: URL) -> Bool {
            systemURLs.append(fileURL)
            return true
        }

        func makeSound(named name: String) -> LinuxSoundPlayback? {
            names.append(name)
            return name == "missing" ? nil : nextPlayback
        }

        func makeSound(fileURL: URL, byReference: Bool) -> LinuxSoundPlayback? {
            files.append((fileURL, byReference))
            return nextPlayback
        }

        func makeSound(data: Data) -> LinuxSoundPlayback? {
            dataSizes.append(data.count)
            return nextPlayback
        }
    }

    func testEffectsFollowCurrentSystemRoute() {
        let host = SoundHost()
        let sounds: PlatformSounds = LinuxFeedback(cursorHost: CursorHost(), soundHost: host)
        let file = URL(fileURLWithPath: "/sent.mp3")
        host.audible = [.playback]
        sounds.playInterfaceBeep()
        sounds.playInterfaceEffect(contentsOf: file)
        XCTAssertEqual(host.bells, 0)
        XCTAssertTrue(host.systemURLs.isEmpty)
        XCTAssertEqual(host.nextPlayback.playCalls, 0)
        host.audible = [.system]
        sounds.playInterfaceBeep()
        sounds.playInterfaceEffect(contentsOf: file)
        XCTAssertEqual(host.bells, 1)
        XCTAssertEqual(host.systemURLs, [file])
        XCTAssertFalse(sounds.isAudible(.playback))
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

    func testReleasingHiddenCursorRestoresVisibilityOnce() {
        let host = CursorHost()
        var feedback: LinuxFeedback? = LinuxFeedback(cursorHost: host, soundHost: SoundHost())
        feedback?.hide()
        feedback?.hide()
        feedback = nil
        XCTAssertEqual(host.visibility, [false, true])
        feedback = LinuxFeedback(cursorHost: host, soundHost: SoundHost())
        feedback?.hide()
        feedback?.unhide()
        feedback = nil
        XCTAssertEqual(host.visibility, [false, true, false, true])
    }

    func testCursorStackVisibilityAndDeduplication() {
        let host = CursorHost()
        let feedback = LinuxFeedback(cursorHost: host, soundHost: SoundHost())

        feedback.pop()
        feedback.unhide()
        XCTAssertTrue(host.applied.isEmpty)
        XCTAssertTrue(host.visibility.isEmpty)

        feedback.set(.iBeam)
        feedback.set(.iBeam)
        feedback.push(.openHand)
        feedback.push(.closedHand)
        feedback.push(.closedHand)
        XCTAssertEqual(host.applied, [.text, .grab, .grabbing])
        XCTAssertEqual(feedback.cursorStackDepth, 3)

        feedback.pop()
        XCTAssertEqual(host.applied, [.text, .grab, .grabbing])
        feedback.pop()
        feedback.pop()
        XCTAssertEqual(host.applied, [.text, .grab, .grabbing, .grab, .text])
        XCTAssertEqual(feedback.cursorStackDepth, 0)

        feedback.hide()
        feedback.hide()
        XCTAssertEqual(host.visibility, [false])
        XCTAssertTrue(feedback.isCursorHidden)
        feedback.unhide()
        XCTAssertTrue(feedback.isCursorHidden)
        feedback.unhide()
        XCTAssertFalse(feedback.isCursorHidden)
        XCTAssertEqual(host.visibility, [false, true])
        feedback.unhide()
        XCTAssertEqual(host.visibility, [false, true])
    }

    func testFileSoundsOnlyReachTheHostForLocalURLs() throws {
        let host = SoundHost()
        let feedback = LinuxFeedback(cursorHost: CursorHost(), soundHost: host)
        for value in ["file://server/share/bell.oga", "file://user@localhost/tmp/bell.oga", "file:bell.oga"] {
            let url = try XCTUnwrap(URL(string: value))
            XCTAssertFalse(feedback.playSystemSound(contentsOf: url))
            XCTAssertNil(feedback.sound(contentsOf: url, byReference: true))
        }
        let local = try XCTUnwrap(URL(string: "file://LOCALHOST/tmp/my%20bell.oga"))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: local))
        XCTAssertNotNil(feedback.sound(contentsOf: local, byReference: false))
        XCTAssertEqual(host.systemURLs, [local])
        XCTAssertEqual(host.files.map { $0.0 }, [local])
    }

    func testHapticsAndSoundValidation() {
        let haptics = HapticsHost()
        let soundHost = SoundHost()
        let feedback = LinuxFeedback(cursorHost: CursorHost(), soundHost: soundHost, hapticsHost: haptics, maxSoundDataBytes: 4)

        feedback.perform(.levelChange, performanceTime: .now)
        XCTAssertEqual(haptics.events.count, 1)
        XCTAssertEqual(haptics.events[0].0, .levelChange)
        XCTAssertEqual(haptics.events[0].1, .now)

        let noHaptics = LinuxFeedback(cursorHost: CursorHost(), soundHost: soundHost)
        noHaptics.perform(.generic, performanceTime: .default)

        feedback.beep()
        XCTAssertEqual(soundHost.bells, 1)

        let remoteURL = URL(string: "https://example.com/bell.oga")!
        let nulURL = URL(string: "file:///tmp/bell%00.oga")!
        let localURL = URL(fileURLWithPath: "/usr/share/sounds/bell.oga")
        XCTAssertFalse(feedback.playSystemSound(contentsOf: remoteURL))
        XCTAssertFalse(feedback.playSystemSound(contentsOf: nulURL))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: localURL))
        XCTAssertEqual(soundHost.systemURLs, [localURL])

        XCTAssertNil(feedback.sound(named: ""))
        XCTAssertNil(feedback.sound(named: "bad\0name"))
        XCTAssertNil(feedback.sound(named: "../escape"))
        XCTAssertNil(feedback.sound(named: "missing"))
        XCTAssertNil(feedback.sound(contentsOf: remoteURL, byReference: false))
        XCTAssertNil(feedback.sound(contentsOf: nulURL, byReference: false))
        XCTAssertNil(feedback.sound(data: Data()))
        XCTAssertNil(feedback.sound(data: Data(repeating: 0, count: 5)))

        let playback = Playback(volume: 2.0)
        soundHost.nextPlayback = playback
        guard let sound = feedback.sound(data: Data([1, 2, 3, 4])) else {
            return XCTFail("Expected sound for bounded buffer")
        }
        XCTAssertEqual(sound.volume, 1)
        sound.volume = .infinity
        XCTAssertEqual(sound.volume, 0)
        sound.volume = -1
        XCTAssertEqual(sound.volume, 0)
        sound.volume = 0.4
        XCTAssertEqual(sound.volume, 0.4)
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.stop())
        XCTAssertEqual(playback.playCalls, 1)
        XCTAssertEqual(playback.stopCalls, 1)
        XCTAssertEqual(soundHost.dataSizes, [4])

        XCTAssertNotNil(feedback.sound(named: "message-new-instant"))
        XCTAssertNotNil(feedback.sound(contentsOf: localURL, byReference: true))
        XCTAssertEqual(soundHost.files.count, 1)
        XCTAssertTrue(soundHost.files[0].1)
    }
}
