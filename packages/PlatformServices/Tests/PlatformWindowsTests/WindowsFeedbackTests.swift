import Foundation
import PlatformServices
import PlatformWindows
import XCTest

final class WindowsFeedbackTests: XCTestCase {
    private final class CursorHost: WindowsCursorHost {
        var applied: [WindowsCursorResource] = []
        var visibility: [Bool] = []

        func applyCursor(_ resource: WindowsCursorResource) {
            applied.append(resource)
        }

        func setCursorVisible(_ visible: Bool) {
            visibility.append(visible)
        }
    }

    private final class HapticsHost: WindowsHapticsHost {
        var events: [(PlatformHapticPattern, PlatformHapticTime)] = []

        func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
            events.append((pattern, performanceTime))
        }
    }

    private final class Playback: WindowsSoundPlayback {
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

    private final class SoundHost: WindowsSoundHost {
        var audible: Set<PlatformSoundOutput> = [.system, .playback]
        func isAudible(_ output: PlatformSoundOutput) -> Bool { audible.contains(output) }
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

        func makeSound(named name: String) -> WindowsSoundPlayback? {
            names.append(name)
            return name == "missing" ? nil : nextPlayback
        }

        func makeSound(fileURL: URL, byReference: Bool) -> WindowsSoundPlayback? {
            fileRequests.append((fileURL, byReference))
            return nextPlayback
        }

        func makeSound(data: Data) -> WindowsSoundPlayback? {
            dataSizes.append(data.count)
            return nextPlayback
        }
    }

    func testEffectsFollowCurrentSystemRoute() {
        let host = SoundHost()
        let sounds: PlatformSounds = WindowsFeedback(cursorHost: CursorHost(), soundHost: host)
        let file = URL(fileURLWithPath: "/sent.mp3")
        host.audible = [.playback]
        sounds.playInterfaceBeep()
        sounds.playInterfaceEffect(contentsOf: file)
        XCTAssertEqual(host.beeps, 0)
        XCTAssertTrue(host.systemURLs.isEmpty)
        XCTAssertEqual(host.nextPlayback.playCalls, 0)
        host.audible = [.system]
        sounds.playInterfaceBeep()
        sounds.playInterfaceEffect(contentsOf: file)
        XCTAssertEqual(host.beeps, 1)
        XCTAssertEqual(host.systemURLs, [file])
        XCTAssertFalse(sounds.isAudible(.playback))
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

    func testReleasingHiddenCursorRestoresVisibilityOnce() {
        let host = CursorHost()
        var feedback: WindowsFeedback? = WindowsFeedback(cursorHost: host, soundHost: SoundHost())
        feedback?.hide()
        feedback?.hide()
        feedback = nil
        XCTAssertEqual(host.visibility, [false, true])
        feedback = WindowsFeedback(cursorHost: host, soundHost: SoundHost())
        feedback?.hide()
        feedback?.unhide()
        feedback = nil
        XCTAssertEqual(host.visibility, [false, true, false, true])
    }

    func testCursorStackAndDeduplication() {
        let cursorHost = CursorHost()
        let feedback = WindowsFeedback(cursorHost: cursorHost, soundHost: SoundHost())

        feedback.pop()
        XCTAssertTrue(cursorHost.applied.isEmpty)
        XCTAssertEqual(feedback.cursorStackDepth, 0)

        feedback.set(.iBeam)
        feedback.set(.iBeam)
        XCTAssertEqual(cursorHost.applied, [.iBeam])

        feedback.push(.pointingHand)
        feedback.push(.pointingHand)
        XCTAssertEqual(cursorHost.applied, [.iBeam, .hand])
        XCTAssertEqual(feedback.cursorStackDepth, 2)

        feedback.pop()
        XCTAssertEqual(cursorHost.applied, [.iBeam, .hand])
        feedback.pop()
        XCTAssertEqual(cursorHost.applied, [.iBeam, .hand, .iBeam])
        feedback.pop()
        XCTAssertEqual(cursorHost.applied, [.iBeam, .hand, .iBeam])
        XCTAssertEqual(feedback.cursorStackDepth, 0)
    }

    func testCursorHideUnhideIsReferenceCountedAndClamped() {
        let cursorHost = CursorHost()
        let feedback = WindowsFeedback(cursorHost: cursorHost, soundHost: SoundHost())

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
        let withoutHost = WindowsFeedback(cursorHost: CursorHost(), soundHost: SoundHost())
        withoutHost.perform(.generic, performanceTime: .now)

        let haptics = HapticsHost()
        let withHost = WindowsFeedback(cursorHost: CursorHost(), soundHost: SoundHost(), hapticsHost: haptics)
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
        let feedback = WindowsFeedback(cursorHost: CursorHost(), soundHost: soundHost, maxSoundDataBytes: 4)
        XCTAssertEqual(feedback.outputLatency, 0)

        feedback.beep()
        XCTAssertEqual(soundHost.beeps, 1)

        let remoteURL = URL(string: "https://example.com/sound.wav")!
        let localURL = URL(fileURLWithPath: "/tmp/sound.wav")
        XCTAssertFalse(feedback.playSystemSound(contentsOf: remoteURL))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: localURL))
        XCTAssertEqual(soundHost.systemURLs, [localURL])

        XCTAssertNil(feedback.sound(named: ""))
        XCTAssertNil(feedback.sound(named: "bad\0name"))
        XCTAssertNil(feedback.sound(named: "missing"))
        XCTAssertNil(feedback.sound(contentsOf: remoteURL, byReference: true))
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
    }
}
