import InlineResultRules
import Postbox
import TelegramCore
import XCTest

final class InlineResultItemTests: XCTestCase {
    private func kind(_ result: ChatContextResult) -> String {
        switch InlineResultItem(result) {
        case let .image(picture): return "image \(picture.dimensions.width)"
        case let .fallback(text): return "text \(text)"
        case let .gif(file): return file == nil ? "gif" : "gif file"
        case let .audio(audio): return ["audio", audio.title, audio.performer, audio.file.map { _ in "file" }].compactMap { $0 }.joined(separator: " ")
        case .none: return "none"
        }
    }

    func testALinkShowsItsPictureThenItsSite() {
        XCTAssertEqual(kind(testLink(title: "Cats", url: "https://telegram.org/cats", thumbnail: testWebFile("image/jpeg"))), "image 50")
        XCTAssertEqual(kind(testLink(title: "Cats", url: "https://telegram.org/cats")), "text telegram.org")
        XCTAssertEqual(kind(testLink(title: "Cats", url: "cats")), "text Cats")
        XCTAssertEqual(kind(testLink(title: "")), "none")
    }

    func testSoundAndVideoOfALink() {
        XCTAssertEqual(kind(testLink(title: "Song", content: testWebFile("audio/mpeg"), thumbnail: testWebFile("image/jpeg"))), "audio Song Author")
        XCTAssertEqual(kind(testLink(title: "Cats", content: testWebFile("video/mp4"), thumbnail: testWebFile("image/jpeg"))), "gif")
    }

    func testFilesOfTelegram() {
        let song = testFile(1, "audio/mpeg", [.Audio(isVoice: false, duration: 60, title: nil, performer: nil, waveform: nil)])
        let video = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 10, height: 10), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let preview = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 90), resource: EmptyMediaResource(), progressiveSizes: [], immediateThumbnailData: nil)
        XCTAssertEqual(kind(testResult("1", title: "Song", file: song)), "audio Song file")
        XCTAssertEqual(kind(testResult("1", file: testFile(1, "video/mp4", [video, .Animated]))), "gif file")
        XCTAssertEqual(kind(testResult("1", title: "Clip", file: testFile(1, "video/mp4", [video], preview: [preview]))), "image 90")
        XCTAssertEqual(kind(testResult("1", title: "Text", file: testFile(1, "text/plain"))), "text Text")
        XCTAssertEqual(kind(testResult("1")), "none")
    }
}
