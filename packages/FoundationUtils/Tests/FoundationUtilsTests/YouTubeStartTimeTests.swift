import FoundationUtils
import XCTest

final class YouTubeStartTimeTests: XCTestCase {
    func testTheStartComesFromTheLinkOfAnEmbeddedVideo() {
        let embed = "https://www.youtube.com/embed/dQw4w9WgXcQ"
        for (time, expected) in [("90", 90), ("1m30s", 90), ("1h2m3s", 3723), ("45s", 45), ("1h2m", 1), ("s", 0), ("5x7s", 7), ("12.5", 12.5), ("", 0), ("s30", 0)] as [(String, Double)] {
            XCTAssertEqual(youTubeStartTime(embedUrl: embed, originalUrl: "https://youtu.be/dQw4w9WgXcQ?t=\(time)"), expected, time)
        }
        XCTAssertEqual(youTubeStartTime(embedUrl: embed + "?autoplay=1", originalUrl: "https://youtu.be/x?a=1&t=5&t=7"), 7)
        XCTAssertEqual(youTubeStartTime(embedUrl: embed, originalUrl: "https://youtu.be/x?start=5"), 0)
        XCTAssertEqual(youTubeStartTime(embedUrl: embed + "/more", originalUrl: "https://youtu.be/x?t=5"), 0)
        XCTAssertEqual(youTubeStartTime(embedUrl: "https://player.vimeo.com/video/1", originalUrl: "https://youtu.be/x?t=5"), 0)
    }
}
