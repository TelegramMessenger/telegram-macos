import XCTest
@testable import GalleryRules

final class VideoCaptionTimingTests: XCTestCase {
    func testSeekSilenceAndRepeatedFrames() {
        let timing = VideoCaptionTiming(line: { text, _ in
            VideoCaptionLine(width: Double(text.utf16.count) * 10, offset: { Double($0) * 10 })
        })
        let first = expectation(description: "measured line")
        var updates: [VideoCaptionCue?] = []
        timing.display = { cue in
            updates.append(cue)
            if updates.count == 1 { first.fulfill() }
        }
        timing.setWords([
            CaptionWord(text: "Watch", start: 1, end: 1.3),
            CaptionWord(text: "closely.", start: 1.4, end: 1.8),
            CaptionWord(text: "Again.", start: 4, end: 4.6)
        ])
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            timing.render(at: 1.5, width: 640)
        }
        wait(for: [first], timeout: 3)
        timer.invalidate()
        XCTAssertEqual(updates.last??.text, "Watch closely.")
        XCTAssertEqual(updates.last??.x, 60)
        XCTAssertEqual(updates.last??.wordWidth, 70)
        XCTAssertEqual(updates.last??.width, 140)
        timing.render(at: 1.7, width: 640)
        XCTAssertEqual(updates.count, 1)
        timing.render(at: 4.1, width: 640)
        XCTAssertEqual(updates.last??.text, "Again.")
        timing.render(at: 2.2, width: 640)
        XCTAssertNil(updates.last ?? nil)
        timing.render(at: 1.1, width: 640)
        XCTAssertEqual(updates.last??.x, 0)
        timing.setWords([])
        XCTAssertNil(updates.last ?? nil)
    }
}
