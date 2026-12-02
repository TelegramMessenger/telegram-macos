import Foundation
import LoomCore
import XCTest

final class ChatInputTrimWaveFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The waveform fills its part of the scrubber. It takes a new ordered array of peaks and new geometry when the recording or width changes, and draws no samples without a waveform",
        "The waveform receives the trim's lower and upper edges in points and separate colors for outside, inside unplayed, and inside played bars. Theme changes update all three colors",
        "The playhead updates independently of samples and trim. It can cross a bar and return to the trim start on seek or restart",
        "The clear waveform is decorative, non-focusable, and has no handlers of its own",
    ]

    private let hostOnlyBehaviors = [
        "The scrubber places the track 16 pt from both edges, spans the scrubber's height, hides the waveform when absent, and converts trim endpoints and playback position to points snapped down on backing pixels",
        "Legacy drawing rejects invalid or empty bounds and uses max(1, floor(width / 3)) peaks for a usable waveform, with a cap of 4,096. It draws 2 pt bars with a 1 pt gap and radius 1, centered vertically, with height clamped to 2...11 pt",
        "Bars whose centers fall in the half-open selection are inside. An empty range makes every bar outside. The played overlay clips from the lower trim bound to the playhead capped at the upper bound, and may split a bar",
        "The native seek area is labelled Playback Position and seeks on press or drag within the selected range. The native handles update and commit their respective trim edges, with clamping and a minimum length. Playback and drawing updates follow native seek, trim and preview-player ticks",
    ]

    private func update(_ flow: ChatInputDrawingFlow, size: CGSize, peaks: [Double], trim: Range<Double>, colors: (outside: String, unplayed: String, played: String) = ("#60708066", "#ffffff80", "#ffffffff")) {
        let record: Value = .record(LoomRecord([
            "peaks": .list(peaks.map(Value.double)),
            "width": .double(Double(size.width)), "height": .double(Double(size.height)),
            "lo": .double(trim.lowerBound), "hi": .double(trim.upperBound),
            "outside": .string(colors.outside), "unplayed": .string(colors.unplayed), "played": .string(colors.played),
        ]))
        flow.update(record, size: size)
        XCTAssertEqual(flow.runtime.value(of: "w"), record)
    }

    private func progress(_ value: Double, in flow: ChatInputDrawingFlow, size: CGSize) {
        XCTAssertTrue(flow.runtime.handle("progress", [.double(value)]), legacyBehaviors[2])
        flow.layout(size: size)
        XCTAssertEqual(flow.runtime.value(of: "progress"), .double(value), legacyBehaviors[2])
    }

    func testWaveformRecordAndResizeThenClearAndRestoreSamples() throws {
        let flow = try ChatInputDrawingFlow("trimwave")
        let size = CGSize(width: 18, height: 34)
        let peaks = [0.0, 0.125, 0.25, 0.5, 0.75, 1.0]
        update(flow, size: size, peaks: peaks, trim: 4..<13)
        let wave = try XCTUnwrap(flow.element("wave"))
        XCTAssertEqual(wave.kind, .waveform, legacyBehaviors[0])
        XCTAssertEqual(flow.frameInRoot(wave), CGRect(origin: .zero, size: size), legacyBehaviors[0])
        XCTAssertEqual(wave.style.peaks, .list(peaks.map(Value.double)), legacyBehaviors[0])
        XCTAssertEqual(wave.style.bars, .null, legacyBehaviors[0])
        XCTAssertEqual(wave.style.minValue, 4, legacyBehaviors[1])
        XCTAssertEqual(wave.style.maxValue, 13, legacyBehaviors[1])
        XCTAssertEqual(wave.style.offTint, .rgba(0x6070_8066), legacyBehaviors[1])
        XCTAssertEqual(wave.style.foreground, .rgba(0xffff_ff80), legacyBehaviors[1])
        XCTAssertEqual(wave.style.tint, .rgba(0xffff_ffff), legacyBehaviors[1])

        let resized = CGSize(width: 12.5, height: 30)
        let newPeaks = [1.0, 0.25, 0.75, 0.5]
        update(flow, size: resized, peaks: newPeaks, trim: 1..<10, colors: ("#b0c0d066", "#20304080", "#203040ff"))
        let updated = try XCTUnwrap(flow.element("wave"))
        XCTAssertEqual(flow.frameInRoot(updated), CGRect(origin: .zero, size: resized), legacyBehaviors[0])
        XCTAssertEqual(flow.root.style.width, 12.5, legacyBehaviors[0])
        XCTAssertEqual(flow.root.style.height, 30, legacyBehaviors[0])
        XCTAssertEqual(updated.style.peaks, .list(newPeaks.map(Value.double)), legacyBehaviors[0])
        XCTAssertEqual(updated.style.minValue, 1, legacyBehaviors[1])
        XCTAssertEqual(updated.style.maxValue, 10, legacyBehaviors[1])
        XCTAssertEqual(updated.style.offTint, .rgba(0xb0c0_d066), legacyBehaviors[1])
        XCTAssertEqual(updated.style.foreground, .rgba(0x2030_4080), legacyBehaviors[1])
        XCTAssertEqual(updated.style.tint, .rgba(0x2030_40ff), legacyBehaviors[1])

        update(flow, size: resized, peaks: [], trim: 0..<0)
        let cleared = try XCTUnwrap(flow.element("wave"))
        XCTAssertEqual(cleared.style.peaks, .list([]), legacyBehaviors[0])
        XCTAssertEqual(cleared.style.minValue, 0, legacyBehaviors[1])
        XCTAssertEqual(cleared.style.maxValue, 0, legacyBehaviors[1])
        update(flow, size: size, peaks: peaks, trim: 4..<13)
        XCTAssertEqual(try XCTUnwrap(flow.element("wave")).style.peaks, .list(peaks.map(Value.double)), legacyBehaviors[0])
        XCTAssertEqual(flow.root.style.accessibilityRole, "none", legacyBehaviors[3])
        flow.assertDrawingOnly(legacyBehaviors[3])
    }

    func testProgressMovesAcrossBarsAndResetsSeparatelyFromTrim() throws {
        let flow = try ChatInputDrawingFlow("trimwave")
        let size = CGSize(width: 18, height: 34)
        let peaks = [1.0, 0.5, 0.75, 0.25, 0.125, 0.0]
        update(flow, size: size, peaks: peaks, trim: 4..<13)
        XCTAssertEqual(try XCTUnwrap(flow.element("wave")).style.progress, 0, legacyBehaviors[2])

        let selection = flow.runtime.value(of: "w")
        for position in [4.0, 9.5, 13.0, 4.0] {
            progress(position, in: flow, size: size)
            let wave = try XCTUnwrap(flow.element("wave"))
            XCTAssertEqual(wave.style.progress, position, legacyBehaviors[2])
            XCTAssertEqual(wave.style.peaks, .list(peaks.map(Value.double)), legacyBehaviors[2])
            XCTAssertEqual(wave.style.minValue, 4, legacyBehaviors[2])
            XCTAssertEqual(wave.style.maxValue, 13, legacyBehaviors[2])
            XCTAssertEqual(flow.runtime.value(of: "w"), selection, legacyBehaviors[2])
        }

        update(flow, size: size, peaks: peaks, trim: 4..<10)
        let retrimmed = try XCTUnwrap(flow.element("wave"))
        XCTAssertEqual(retrimmed.style.progress, 4, legacyBehaviors[2])
        XCTAssertEqual(retrimmed.style.maxValue, 10, legacyBehaviors[1])
        progress(7, in: flow, size: size)
        let afterSeek = try XCTUnwrap(flow.element("wave"))
        XCTAssertEqual(afterSeek.style.progress, 7, legacyBehaviors[2])
        XCTAssertEqual(afterSeek.style.maxValue, 10, legacyBehaviors[1])
    }
}
