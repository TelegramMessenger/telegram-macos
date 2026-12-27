import Postbox
import TelegramCore
import XCTest
@testable import TelegramMediaResources

final class MediaFileDescriptorsTests: XCTestCase {
    private func file(_ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: 1, attributes: attributes, alternativeRepresentations: [])
    }

    private func audio(_ title: String?, _ performer: String?) -> TelegramMediaFileAttribute {
        .Audio(isVoice: false, duration: 1, title: title, performer: performer, waveform: nil)
    }

    func testMusicTextFallsBackToTheFileName() {
        let name = TelegramMediaFileAttribute.FileName(fileName: "a.mp3")
        XCTAssertTrue(file([name, audio("Song", "Band")]).musicText == ("Song", "Band"))
        XCTAssertTrue(file([name, audio("", "Band")]).musicText == ("", "Band"))
        XCTAssertTrue(file([name, audio("", "")]).musicText == ("a.mp3", ""))
        XCTAssertTrue(file([name, audio("Song", nil)]).musicText == ("Song", ""))
        XCTAssertTrue(file([name, audio(nil, "Band")]).musicText == ("a.mp3", "Band"))
        XCTAssertTrue(file([name]).musicText == ("a.mp3", ""))
        XCTAssertTrue(file([]).musicText == ("", ""))
    }

    func testCustomEmojiTextIsItsAlternative() {
        XCTAssertEqual(file([.FileName(fileName: "a"), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "🙂", packReference: nil)]).customEmojiText, "🙂")
        XCTAssertNil(file([]).customEmojiText)
    }
}

final class PixelDimensionsSizeTests: XCTestCase {
    func testConversionKeepsWholePixelsWithoutASign() {
        XCTAssertEqual(PixelDimensions(640, 360).size, CGSize(width: 640, height: 360))
        XCTAssertEqual(PixelDimensions(CGSize(width: -10.9, height: 20.9)), PixelDimensions(width: 10, height: 20))
        XCTAssertEqual(CGSize(width: 3, height: 4).pixel, PixelDimensions(width: 3, height: 4))
    }
}
