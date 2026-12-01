import XCTest
@testable import HarnessCore

final class MediaLinesTests: XCTestCase {
    func testMediaLinesAreRemovedAndTheirPathsKept() {
        let reply = "Первый снимок чёрной дыры M87*.\n\nMEDIA:/home/hermes/.hermes/cache/scratch/black-hole.jpg"
        let parsed = AgentLink.mediaLines(reply)
        XCTAssertEqual(parsed.text, "Первый снимок чёрной дыры M87*.")
        XCTAssertEqual(parsed.paths, ["/home/hermes/.hermes/cache/scratch/black-hole.jpg"])
    }

    func testSeveralAndQuotedMediaLines() {
        let parsed = AgentLink.mediaLines("Here:\n`MEDIA: ~/images/a.png`\n  MEDIA:/tmp/b.pdf\nDone")
        XCTAssertEqual(parsed.paths, ["~/images/a.png", "/tmp/b.pdf"])
        XCTAssertEqual(parsed.text, "Here:\nDone")
    }

    func testTextWithoutMediaPathsIsUntouched() {
        let reply = "Use MEDIA: lines? No.\nMEDIA: is a Hermes tag"
        let parsed = AgentLink.mediaLines(reply)
        XCTAssertEqual(parsed.text, reply)
        XCTAssertTrue(parsed.paths.isEmpty)
    }

    func testAReplyThatWasOnlyMediaBecomesEmpty() {
        let parsed = AgentLink.mediaLines("MEDIA:/tmp/x.jpg")
        XCTAssertEqual(parsed.text, "")
        XCTAssertEqual(parsed.paths, ["/tmp/x.jpg"])
    }
}
