import XCTest
import TGUIKit
import LoomCore
import TelegramMedia
@testable import ChatUI

final class ChatInputLoomMotionTests: XCTestCase {
    func testRecordAndValueMotionMatchEveryTransitionCurve() {
        let spring = ContainedViewLayoutTransition.animated(duration: 0.25, curve: .spring)
        let expectedSpring: Value = .record(LoomRecord([
            "mass": .double(3),
            "stiffness": .double(1000),
            "damping": .double(500),
            "springDuration": .double(0.5),
            "duration": .double(0.25),
        ]))
        let linear = ContainedViewLayoutTransition.animated(duration: 0.15, curve: .linear)
        let expectedLinear: Value = .record(LoomRecord(["duration": .double(0.15), "curve": .string("linear")]))
        let easeOut = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeOut)
        let expectedEaseOut: Value = .record(LoomRecord(["duration": .double(0.2), "curve": .string("easeOut")]))
        let easeInOut = ContainedViewLayoutTransition.animated(duration: 0.3, curve: .easeInOut)
        let legacy = ContainedViewLayoutTransition.animated(duration: 0.3, curve: .legacy)
        let expectedEaseInOut: Value = .record(LoomRecord(["duration": .double(0.3), "curve": .string("easeInOut")]))

        let recordCases: [(ContainedViewLayoutTransition, Value)] = [
            (.immediate, .record(LoomRecord(["duration": .double(0)]))),
            (spring, expectedSpring),
            (linear, expectedLinear),
            (easeOut, expectedEaseOut),
            (easeInOut, expectedEaseInOut),
            (legacy, expectedEaseInOut),
        ]
        for (transition, expected) in recordCases {
            XCTAssertEqual(ChatInputButtonsLoomMotion.record(transition), expected)
            XCTAssertEqual(ChatInputSelectionLoomHost.motion(transition), expected)
        }

        let valueCases: [(ContainedViewLayoutTransition, Value)] = [
            (.immediate, .double(0)),
            (spring, expectedSpring),
            (linear, expectedLinear),
            (easeOut, expectedEaseOut),
            (easeInOut, expectedEaseInOut),
            (legacy, expectedEaseInOut),
        ]
        for (transition, expected) in valueCases {
            XCTAssertEqual(ChatInputButtonsLoomMotion.value(transition), expected)
            XCTAssertEqual(ChatInputRecordingControlsLoom.motion(transition), expected)
            XCTAssertEqual(ChatInputKeyboardLoomHost.motion(transition), expected)
        }
        XCTAssertEqual(ChatInputButtonsLoomMotion.spring(duration: 0.25), expectedSpring)
    }

    func testWaveformPeaksCacheHandlesBoundsAndCaching() {
        var cache = ChatInputWaveformPeaksCache()
        let first = AudioWaveform(samples: Data([10, 0, 20, 0, 40, 0, 20, 0]), peak: 40)
        let second = AudioWaveform(samples: Data([40, 0, 10, 0, 10, 0, 40, 0]), peak: 40)

        XCTAssertEqual(cache.peaks(for: nil, width: 12), .list([]))
        XCTAssertEqual(cache.peaks(for: first, width: 0), .list([]))
        XCTAssertEqual(cache.peaks(for: first, width: -9), .list([]))
        XCTAssertEqual(cache.peaks(for: first, width: .nan), .list([]))
        XCTAssertEqual(cache.peaks(for: first, width: .infinity), .list([]))
        XCTAssertEqual(cache.peaks(for: first, width: 4097 * 3), .list([]))

        let oneBar = cache.peaks(for: first, width: 2)
        XCTAssertEqual(oneBar, .list([.double(1.0)]))

        let fourBars = cache.peaks(for: first, width: 12)
        XCTAssertEqual(fourBars, .list([.double(0.25), .double(0.5), .double(1.0), .double(0.5)]))
        XCTAssertEqual(cache.peaks(for: first, width: 14), fourBars)

        let secondBars = cache.peaks(for: second, width: 12)
        XCTAssertEqual(secondBars, .list([.double(1.0), .double(0.25), .double(0.25), .double(1.0)]))
        XCTAssertNotEqual(secondBars, fourBars)
    }
}
