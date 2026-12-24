@testable import TelegramMedia
import XCTest

final class VimeoStreamTests: XCTestCase {
    private func reply(_ files: String, thumbs: String = #"{"640": "https://i.vimeocdn.com/1.jpg"}"#) -> Data {
        Data(#"{"video": {"thumbs": \#(thumbs), "title": "A film"}, "request": {"files": {"progressive": [\#(files)]}}}"#.utf8)
    }

    func testFindsTheIdentifierAtTheEndOfTheLink() {
        XCTAssertEqual(VimeoStream.identifier(in: "https://vimeo.com/channels/staffpicks/76979871"), "76979871")
        for url in ["", "https://vimeo.com/", "https://vimeo.com/76979871?autoplay=1", "https://vimeo.com/about", "https://vimeo.com/٧٦"] { XCTAssertNil(VimeoStream.identifier(in: url), url) }
        let request = VimeoStream.request(for: "76979871")
        XCTAssertEqual(request?.url?.absoluteString, "https://player.vimeo.com/video/76979871/config")
        XCTAssertEqual(request?.value(forHTTPHeaderField: "Referer"), "https://vimeo.com/76979871")
    }

    func testTakesTheBestPlayableStream() {
        let files = [#"{"quality": "360p", "url": "https://v/360.mp4?s=1"}"#, #"{"quality": "720p", "url": "https://v/720.mp4"}"#, #"{"quality": "1080p", "url": "https://v/1080.webm"}"#, #"{"quality": 540, "url": "https://v/540.mp4"}"#]
        XCTAssertEqual(VimeoStream.best(in: reply(files.joined(separator: ","))), "https://v/720.mp4")
        XCTAssertEqual(VimeoStream.best(in: reply(files[0])), "https://v/360.mp4?s=1")
        XCTAssertEqual(VimeoStream.best(in: reply(files[3])), "https://v/540.mp4")
    }

    func testTakesOnlySecureStreams() {
        let good = #"{"quality": "360p", "url": "https://v/360.mp4"}"#
        for link in ["http://v/a.mp4", "file:///tmp/a.mp4", "ftp://v/a.mp4", "//v/a.mp4", "a.mp4", "https:///a.mp4", "data:video/mp4,a.mp4"] {
            XCTAssertNil(VimeoStream.best(in: reply(#"{"quality": "720p", "url": "\#(link)"}"#)), link)
            XCTAssertEqual(VimeoStream.best(in: reply(good + #", {"quality": "720p", "url": "\#(link)"}, {"quality": "360p", "url": "\#(link)"}"#)), "https://v/360.mp4", link)
        }
    }

    func testOneDamagedFileKeepsTheOthers() {
        let good = #"{"quality": "480p", "url": "https://v/480.mp4"}"#
        for item in ["null", "1", "[]", #""a.mp4""#, "{}", #"{"quality": "1080p"}"#, #"{"quality": "1080p", "url": 5}"#, #"{"quality": null, "url": "https://v/a.mp4"}"#, #"{"quality": {}, "url": "https://v/a.mp4"}"#] {
            XCTAssertEqual(VimeoStream.best(in: reply(item + "," + good + "," + item)), "https://v/480.mp4", item)
        }
    }

    func testRefusesPrivateAndDamagedReplies() {
        let file = #"{"quality": "720p", "url": "https://v/720.mp4"}"#
        XCTAssertNil(VimeoStream.best(in: reply(file, thumbs: "{}")))
        XCTAssertNil(VimeoStream.best(in: reply(file, thumbs: "[1]")))
        XCTAssertNil(VimeoStream.best(in: reply("")))
        XCTAssertNil(VimeoStream.best(in: reply(#"{"quality": "144p", "url": "https://v/144.mp4"}"#)))
        XCTAssertNil(VimeoStream.best(in: Data("not json".utf8)))
        XCTAssertNil(VimeoStream.best(in: Data(count: 5 << 20)))
    }
}
