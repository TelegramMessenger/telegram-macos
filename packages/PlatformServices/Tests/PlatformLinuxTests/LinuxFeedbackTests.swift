import Foundation
import PlatformServices
import PlatformLinux
import XCTest

final class LinuxFeedbackTests: XCTestCase {
    private final class CursorHost: LinuxCursorHost {
        var applied: [LinuxCursorName] = []
        var visibility: [Bool] = []

        func applyCursor(_ name: LinuxCursorName) {
            applied.append(name)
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
        var playResult = true
        var stopResult = true

        init(volume: Float = 0.5) {
            self.volume = volume
        }

        func play() -> Bool {
            playCalls += 1
            return playResult
        }

        func stop() -> Bool {
            stopCalls += 1
            return stopResult
        }
    }

    private final class SoundHost: LinuxSoundHost {
        var beeps = 0
        var systemURLs: [URL] = []
        var names: [String] = []
        var fileRequests: [(URL, Bool)] = []
        var dataSizes: [Int] = []
        var nextPlayback = Playback()

        func beep() {
            beeps += 1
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
            fileRequests.append((fileURL, byReference))
            return nextPlayback
        }

        func makeSound(data: Data) -> LinuxSoundPlayback? {
            dataSizes.append(data.count)
            return nextPlayback
        }
    }

    func testCursorNameMappingCoversAllShapesWithFreedesktopNames() {
        XCTAssertEqual(LinuxCursorName(.arrow).rawValue, "default")
        XCTAssertEqual(LinuxCursorName(.contextualMenu).rawValue, "context-menu")
        XCTAssertEqual(LinuxCursorName(.iBeam).rawValue, "text")
        XCTAssertEqual(LinuxCursorName(.crosshair).rawValue, "crosshair")
        XCTAssertEqual(LinuxCursorName(.pointingHand).rawValue, "pointer")
        XCTAssertEqual(LinuxCursorName(.openHand).rawValue, "grab")
        XCTAssertEqual(LinuxCursorName(.closedHand).rawValue, "grabbing")
        XCTAssertEqual(LinuxCursorName(.dragCopy).rawValue, "copy")
        XCTAssertEqual(LinuxCursorName(.resizeLeftRight).rawValue, "ew-resize")
        XCTAssertEqual(LinuxCursorName(.resizeUpDown).rawValue, "ns-resize")
        XCTAssertEqual(LinuxCursorName(.operationNotAllowed).rawValue, "not-allowed")
        XCTAssertEqual(LinuxCursorName(.frameResize(.topLeft)).rawValue, "nwse-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.bottomRight)).rawValue, "nwse-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.topRight)).rawValue, "nesw-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.bottomLeft)).rawValue, "nesw-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.left)).rawValue, "ew-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.right)).rawValue, "ew-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.top)).rawValue, "ns-resize")
        XCTAssertEqual(LinuxCursorName(.frameResize(.bottom)).rawValue, "ns-resize")
    }

    func testCursorStackAndDeduplication() {
        let cursorHost = CursorHost()
        let feedback = LinuxFeedback(cursorHost: cursorHost, soundHost: SoundHost())

        feedback.pop()
        XCTAssertTrue(cursorHost.applied.isEmpty)
        XCTAssertEqual(feedback.cursorStackDepth, 0)

        feedback.set(.iBeam)
        feedback.set(.iBeam)
        XCTAssertEqual(cursorHost.applied, [.text])

        feedback.push(.pointingHand)
        feedback.push(.pointingHand)
        XCTAssertEqual(cursorHost.applied, [.text, .pointer])
        XCTAssertEqual(feedback.cursorStackDepth, 2)

        feedback.pop()
        XCTAssertEqual(cursorHost.applied, [.text, .pointer])
        feedback.pop()
        XCTAssertEqual(cursorHost.applied, [.text, .pointer, .text])
        feedback.pop()
        XCTAssertEqual(cursorHost.applied, [.text, .pointer, .text])
        XCTAssertEqual(feedback.cursorStackDepth, 0)
    }

    func testCursorHideUnhideIsReferenceCountedAndClamped() {
        let cursorHost = CursorHost()
        let feedback = LinuxFeedback(cursorHost: cursorHost, soundHost: SoundHost())

        feedback.unhide()
        XCTAssertTrue(cursorHost.visibility.isEmpty)
        XCTAssertFalse(feedback.isCursorHidden)

        feedback.hide()
        feedback.hide()
        XCTAssertEqual(cursorHost.visibility, [false])
        XCTAssertTrue(feedback.isCursorHidden)

        feedback.unhide()
        XCTAssertEqual(cursorHost.visibility, [false])
        XCTAssertTrue(feedback.isCursorHidden)

        feedback.unhide()
        XCTAssertEqual(cursorHost.visibility, [false, true])
        XCTAssertFalse(feedback.isCursorHidden)

        feedback.unhide()
        XCTAssertEqual(cursorHost.visibility, [false, true])
    }

    func testHapticsForwardsWhenPresentAndIsSafeWhenNil() {
        let withoutHost = LinuxFeedback(cursorHost: CursorHost(), soundHost: SoundHost())
        withoutHost.perform(.generic, performanceTime: .now)

        let haptics = HapticsHost()
        let withHost = LinuxFeedback(cursorHost: CursorHost(), soundHost: SoundHost(), hapticsHost: haptics)
        withHost.perform(.alignment, performanceTime: .drawCompleted)
        withHost.perform(.levelChange, performanceTime: .default)
        XCTAssertEqual(haptics.events.count, 2)
        XCTAssertEqual(haptics.events[0].0, .alignment)
        XCTAssertEqual(haptics.events[0].1, .drawCompleted)
        XCTAssertEqual(haptics.events[1].0, .levelChange)
        XCTAssertEqual(haptics.events[1].1, .default)
    }

    func testSoundsValidateInputsAndClampVolume() {
        let soundHost = SoundHost()
        let feedback = LinuxFeedback(cursorHost: CursorHost(), soundHost: soundHost, maxSoundDataBytes: 4)

        feedback.beep()
        XCTAssertEqual(soundHost.beeps, 1)

        let remoteURL = URL(string: "https://example.com/sound.wav")!
        let nullEncodedURL = URL(string: "file:///tmp/sound%00.wav")!
        let localURL = URL(fileURLWithPath: "/tmp/sound.wav")
        XCTAssertFalse(feedback.playSystemSound(contentsOf: remoteURL))
        XCTAssertFalse(feedback.playSystemSound(contentsOf: nullEncodedURL))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: localURL))
        XCTAssertEqual(soundHost.systemURLs, [localURL])

        XCTAssertNil(feedback.sound(named: ""))
        XCTAssertNil(feedback.sound(named: "bad\0name"))
        XCTAssertNil(feedback.sound(named: "nested/name"))
        XCTAssertNil(feedback.sound(named: "bad%00name"))
        XCTAssertNil(feedback.sound(named: "missing"))
        XCTAssertNil(feedback.sound(contentsOf: remoteURL, byReference: true))
        XCTAssertNil(feedback.sound(contentsOf: nullEncodedURL, byReference: false))
        XCTAssertNil(feedback.sound(data: Data()))
        XCTAssertNil(feedback.sound(data: Data(repeating: 1, count: 5)))

        let playback = Playback(volume: 1.8)
        soundHost.nextPlayback = playback
        guard let sound = feedback.sound(data: Data([1, 2, 3, 4])) else {
            return XCTFail("Expected bounded data sound")
        }
        XCTAssertEqual(sound.volume, 1)
        sound.volume = -0.5
        XCTAssertEqual(sound.volume, 0)
        sound.volume = .nan
        XCTAssertEqual(sound.volume, 0)
        sound.volume = 0.75
        XCTAssertEqual(sound.volume, 0.75)
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.stop())
        XCTAssertEqual(playback.playCalls, 1)
        XCTAssertEqual(playback.stopCalls, 1)
        XCTAssertEqual(soundHost.dataSizes, [4])

        XCTAssertNotNil(feedback.sound(contentsOf: localURL, byReference: true))
        XCTAssertEqual(soundHost.fileRequests.count, 1)
        XCTAssertEqual(soundHost.fileRequests[0].0, localURL)
        XCTAssertTrue(soundHost.fileRequests[0].1)

        XCTAssertNotNil(feedback.sound(named: "bell"))
        XCTAssertEqual(soundHost.names.last, "bell")
    }

    func testDefaultSoundDataCapIsSixteenMegabytes() {
        XCTAssertEqual(LinuxFeedback.defaultMaxSoundDataBytes, 16 * 1024 * 1024)
        let soundHost = SoundHost()
        let feedback = LinuxFeedback(cursorHost: CursorHost(), soundHost: soundHost)
        XCTAssertNil(feedback.sound(data: Data(repeating: 1, count: 16 * 1024 * 1024 + 1)))
        XCTAssertNotNil(feedback.sound(data: Data(repeating: 1, count: 16 * 1024 * 1024)))
    }
}
