import XCTest
@testable import GalleryUI

final class VideoCaptionHighlightTests: XCTestCase {
    func testSeekAcrossAnEmojiAndAQuotedRightToLeftWord() {
        let timing = VideoCaptionTiming { text, _ in
            let width = Double(text.utf16.count) * 10
            return .init(width: width + 0.25) { width - Double($0) * 10 }
        }
        timing.setWords([
            CaptionWord(text: "😀", start: 1, end: 1.3),
            CaptionWord(text: "«שלום!»", start: 1.4, end: 1.8),
            CaptionWord(text: "Next", start: 4, end: 4.6)
        ])
        let first = expectation(description: "measured caption")
        var updates: [VideoCaptionCue?] = []
        timing.display = { cue in
            updates.append(cue)
            if updates.count == 1 { first.fulfill() }
        }
        let timer = Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            timing.render(at: 1.5, width: 320)
        }
        wait(for: [first], timeout: 3)
        timer.invalidate()
        XCTAssertEqual(updates.last ?? nil, VideoCaptionCue(text: "😀 «שלום!»", width: 101, x: 20, wordWidth: 40, fontSize: 19))
        timing.render(at: 1.7, width: 320)
        XCTAssertEqual(updates.count, 1)
        timing.render(at: 2.2, width: 320)
        XCTAssertNil(updates.last ?? nil)
        timing.render(at: 1, width: 320)
        XCTAssertEqual(updates.last ?? nil, VideoCaptionCue(text: "😀 «שלום!»", width: 101, x: 80, wordWidth: 20, fontSize: 19))
        timing.setWords([])
        XCTAssertNil(updates.last ?? nil)
    }
}
