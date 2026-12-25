import Foundation
import PlatformServices
import XCTest

final class DesktopFeedbackTests: XCTestCase {
    private enum TestCursor: DesktopCursor {
        case standard
        case text
        case hand
        case grab
        case grabbing

        init(_ shape: PlatformCursorShape) {
            switch shape {
            case .iBeam: self = .text
            case .pointingHand: self = .hand
            case .openHand: self = .grab
            case .closedHand: self = .grabbing
            default: self = .standard
            }
        }
    }

    private final class HapticsHost: DesktopHapticsHost {
        var events: [(PlatformHapticPattern, PlatformHapticTime)] = []

        func trigger(_ pattern: PlatformHapticPattern, performanceTime: PlatformHapticTime) {
            events.append((pattern, performanceTime))
        }
    }

    private final class Playback: PlatformSound {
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

    private final class Harness: DesktopSoundHost {
        var applied: [TestCursor] = []
        var visibility: [Bool] = []
        var audible: Set<PlatformSoundOutput> = [.system, .playback]
        var beeps = 0
        var systemURLs: [URL] = []
        var fileRequests: [(URL, Bool)] = []
        var dataSizes: [Int] = []
        var repeatRequests: [(url: URL, repeats: Int)] = []
        var nextPlayback = Playback()

        func makeFeedback(haptics: DesktopHapticsHost? = nil, localSoundsOnly: Bool = false, maxSoundDataBytes: Int = DesktopFeedback<TestCursor>.defaultMaxSoundDataBytes) -> DesktopFeedback<TestCursor> {
            DesktopFeedback(applyCursor: { self.applied.append($0) }, setCursorVisible: { self.visibility.append($0) }, soundHost: self, hapticsHost: haptics, localSoundsOnly: localSoundsOnly, maxSoundDataBytes: maxSoundDataBytes)
        }

        func isAudible(_ output: PlatformSoundOutput) -> Bool { audible.contains(output) }
        func beep() { beeps += 1 }
        func playSystemSound(fileURL: URL) -> Bool { systemURLs.append(fileURL); return true }
        func makeSound(named name: String) -> PlatformSound? { name == "missing" ? nil : nextPlayback }
        func makeSound(fileURL: URL, byReference: Bool) -> PlatformSound? { fileRequests.append((fileURL, byReference)); return nextPlayback }
        func makeSound(data: Data) -> PlatformSound? { dataSizes.append(data.count); return nextPlayback }
        func makeRepeatingSound(fileURL: URL, repeats: Int) -> PlatformSound? { repeatRequests.append((fileURL, repeats)); return nextPlayback }
    }

    private final class SilentHost: DesktopSoundHost {
        func isAudible(_ output: PlatformSoundOutput) -> Bool { false }
        func beep() {}
        func playSystemSound(fileURL: URL) -> Bool { false }
        func makeSound(named name: String) -> PlatformSound? { nil }
        func makeSound(fileURL: URL, byReference: Bool) -> PlatformSound? { nil }
        func makeSound(data: Data) -> PlatformSound? { nil }
    }

    func testEffectsFollowCurrentSystemRoute() {
        let harness = Harness()
        let sounds: PlatformSounds = harness.makeFeedback()
        let file = URL(fileURLWithPath: "/sent.mp3")
        harness.audible = [.playback]
        sounds.playInterfaceBeep()
        sounds.playInterfaceEffect(contentsOf: file)
        XCTAssertEqual(harness.beeps, 0)
        XCTAssertTrue(harness.systemURLs.isEmpty)
        XCTAssertEqual(harness.nextPlayback.playCalls, 0)
        harness.audible = [.system]
        sounds.playInterfaceBeep()
        sounds.playInterfaceEffect(contentsOf: file)
        XCTAssertEqual(harness.beeps, 1)
        XCTAssertEqual(harness.systemURLs, [file])
        XCTAssertFalse(sounds.isAudible(.playback))
    }

    func testReleasingHiddenCursorRestoresVisibilityOnce() {
        let harness = Harness()
        var feedback: DesktopFeedback<TestCursor>? = harness.makeFeedback()
        feedback?.hide()
        feedback?.hide()
        feedback = nil
        XCTAssertEqual(harness.visibility, [false, true])
        feedback = harness.makeFeedback()
        feedback?.hide()
        feedback?.unhide()
        feedback = nil
        XCTAssertEqual(harness.visibility, [false, true, false, true])
    }

    func testCursorStackVisibilityAndDeduplication() {
        let harness = Harness()
        let feedback = harness.makeFeedback()

        feedback.pop()
        feedback.unhide()
        XCTAssertTrue(harness.applied.isEmpty)
        XCTAssertTrue(harness.visibility.isEmpty)
        XCTAssertEqual(feedback.cursorStackDepth, 0)
        XCTAssertFalse(feedback.isCursorHidden)

        feedback.set(.iBeam)
        feedback.set(.iBeam)
        feedback.push(.openHand)
        feedback.push(.closedHand)
        feedback.push(.closedHand)
        XCTAssertEqual(harness.applied, [.text, .grab, .grabbing])
        XCTAssertEqual(feedback.cursorStackDepth, 3)

        feedback.pop()
        XCTAssertEqual(harness.applied, [.text, .grab, .grabbing])
        feedback.pop()
        feedback.pop()
        feedback.pop()
        XCTAssertEqual(harness.applied, [.text, .grab, .grabbing, .grab, .text])
        XCTAssertEqual(feedback.cursorStackDepth, 0)

        feedback.hide()
        feedback.hide()
        XCTAssertEqual(harness.visibility, [false])
        XCTAssertTrue(feedback.isCursorHidden)
        feedback.unhide()
        XCTAssertEqual(harness.visibility, [false])
        XCTAssertTrue(feedback.isCursorHidden)
        feedback.unhide()
        XCTAssertFalse(feedback.isCursorHidden)
        XCTAssertEqual(harness.visibility, [false, true])
        feedback.unhide()
        XCTAssertEqual(harness.visibility, [false, true])
    }

    func testHapticsForwardsWhenPresentAndIsSafeWhenNil() {
        let harness = Harness()
        let withoutHost = harness.makeFeedback()
        withoutHost.perform(.generic, performanceTime: .now)

        let haptics = HapticsHost()
        let withHost = harness.makeFeedback(haptics: haptics)
        withHost.perform(.alignment, performanceTime: .drawCompleted)
        withHost.perform(.levelChange, performanceTime: .default)
        XCTAssertEqual(haptics.events.count, 2)
        XCTAssertEqual(haptics.events[0].0, .alignment)
        XCTAssertEqual(haptics.events[0].1, .drawCompleted)
        XCTAssertEqual(haptics.events[1].0, .levelChange)
        XCTAssertEqual(haptics.events[1].1, .default)
    }

    func testSoundsValidateInputsAndClampVolume() {
        let harness = Harness()
        let feedback = harness.makeFeedback(maxSoundDataBytes: 4)
        XCTAssertEqual(feedback.outputLatency, 0)

        feedback.beep()
        XCTAssertEqual(harness.beeps, 1)

        let remoteURL = URL(string: "https://example.com/sound.wav")!
        let localURL = URL(fileURLWithPath: "/tmp/sound.wav")
        XCTAssertFalse(feedback.playSystemSound(contentsOf: remoteURL))
        XCTAssertTrue(feedback.playSystemSound(contentsOf: localURL))
        XCTAssertEqual(harness.systemURLs, [localURL])

        XCTAssertNil(feedback.sound(named: ""))
        XCTAssertNil(feedback.sound(named: "bad\0name"))
        XCTAssertNil(feedback.sound(named: "bell\0\u{0301}"))
        XCTAssertNil(feedback.sound(named: "missing"))
        XCTAssertNil(feedback.sound(contentsOf: remoteURL, byReference: true))
        XCTAssertNil(feedback.sound(data: Data()))
        XCTAssertNil(feedback.sound(data: Data(repeating: 1, count: 5)))

        let playback = Playback(volume: 2.0)
        harness.nextPlayback = playback
        guard let sound = feedback.sound(data: Data([1, 2, 3, 4])) else {
            return XCTFail("Expected sound for bounded buffer")
        }
        XCTAssertEqual(sound.volume, 1)
        sound.volume = .infinity
        XCTAssertEqual(sound.volume, 0)
        sound.volume = .nan
        XCTAssertEqual(sound.volume, 0)
        sound.volume = -0.5
        XCTAssertEqual(sound.volume, 0)
        sound.volume = 0.75
        XCTAssertEqual(sound.volume, 0.75)
        XCTAssertTrue(sound.play())
        XCTAssertTrue(sound.stop())
        XCTAssertEqual(playback.playCalls, 1)
        XCTAssertEqual(playback.stopCalls, 1)
        XCTAssertEqual(harness.dataSizes, [4])

        XCTAssertNotNil(feedback.sound(named: "message-new-instant"))
        XCTAssertNotNil(feedback.sound(contentsOf: localURL, byReference: true))
        XCTAssertEqual(harness.fileRequests.count, 1)
        XCTAssertEqual(harness.fileRequests[0].0, localURL)
        XCTAssertTrue(harness.fileRequests[0].1)
    }

    func testRepeatingSoundsReachTheHostAndStopWhenReleased() throws {
        let harness = Harness()
        let sounds: PlatformSounds = harness.makeFeedback()
        let ring = URL(fileURLWithPath: "/voip_ringback.caf")
        for repeats in [-1, 0, 3, .min, .max] { XCTAssertNotNil(sounds.repeatingSound(contentsOf: ring, repeats: repeats)) }
        XCTAssertEqual(harness.repeatRequests.map(\.repeats), [-1, 0, 3, -1, .max])
        XCTAssertEqual(Set(harness.repeatRequests.map(\.url)), [ring])

        let playback = Playback(volume: 2)
        harness.nextPlayback = playback
        var sound = sounds.repeatingSound(contentsOf: ring, repeats: -1)
        XCTAssertEqual(sound?.volume, 1)
        XCTAssertTrue(try XCTUnwrap(sound).play())
        XCTAssertEqual([playback.playCalls, playback.stopCalls], [1, 0])
        sound = nil
        XCTAssertEqual([playback.playCalls, playback.stopCalls], [1, 1])

        let effect = Playback()
        harness.nextPlayback = effect
        sounds.sound(contentsOf: ring, byReference: true)?.play()
        XCTAssertEqual([effect.playCalls, effect.stopCalls], [1, 0])
    }

    func testRepeatingSoundsAcceptOnlyFilesThatOtherSoundsAccept() throws {
        let harness = Harness()
        let remote = try XCTUnwrap(URL(string: "https://example.com/ring.caf"))
        let shared = try XCTUnwrap(URL(string: "file://server/ring.caf"))
        XCTAssertNil(harness.makeFeedback().repeatingSound(contentsOf: remote, repeats: -1))
        XCTAssertNil(harness.makeFeedback(localSoundsOnly: true).repeatingSound(contentsOf: shared, repeats: -1))
        XCTAssertTrue(harness.repeatRequests.isEmpty)
    }

    func testAHostWithoutRepeatingSoundsStaysSilent() {
        let sounds: PlatformSounds = DesktopFeedback<TestCursor>(applyCursor: { _ in }, setCursorVisible: { _ in }, soundHost: SilentHost(), hapticsHost: nil, localSoundsOnly: false, maxSoundDataBytes: 1)
        XCTAssertNil(sounds.repeatingSound(contentsOf: URL(fileURLWithPath: "/ring.caf"), repeats: -1))
    }
}
