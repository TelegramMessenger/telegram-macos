import Foundation
import PlatformServices
import XCTest

final class DesktopFeedbackTests: XCTestCase {
    private enum TestCursor: Equatable {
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

    private final class Harness {
        var applied: [TestCursor] = []
        var visibility: [Bool] = []
        var audible: Set<PlatformSoundOutput> = [.system, .playback]
        var beeps = 0
        var systemURLs: [URL] = []
        var names: [String] = []
        var fileRequests: [(URL, Bool)] = []
        var dataSizes: [Int] = []
        var nextPlayback = Playback()

        func makeFeedback(
            haptics: DesktopHapticsHost? = nil,
            maxSoundDataBytes: Int = DesktopFeedback<TestCursor>.defaultMaxSoundDataBytes
        ) -> DesktopFeedback<TestCursor> {
            DesktopFeedback(
                defaultCursor: .standard,
                mapCursor: TestCursor.init,
                applyCursor: { self.applied.append($0) },
                setCursorVisible: { self.visibility.append($0) },
                hapticsHost: haptics,
                isAudible: { self.audible.contains($0) },
                beep: { self.beeps += 1 },
                playSystemSound: { url in
                    self.systemURLs.append(url)
                    return true
                },
                makeNamedSound: { name in
                    self.names.append(name)
                    return name == "missing" ? nil : self.nextPlayback
                },
                makeFileSound: { url, byReference in
                    self.fileRequests.append((url, byReference))
                    return self.nextPlayback
                },
                makeDataSound: { data in
                    self.dataSizes.append(data.count)
                    return self.nextPlayback
                },
                maxSoundDataBytes: maxSoundDataBytes
            )
        }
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
}
