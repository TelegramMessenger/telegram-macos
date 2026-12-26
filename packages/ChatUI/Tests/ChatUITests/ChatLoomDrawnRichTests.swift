import Foundation
import XCTest
import LoomCore
import LoomUI; import PlatformServices; import LoomSignalBridge; import Colors; import FoundationUtils
import Postbox
import TelegramCore
@testable import ChatCompactRows
@testable import ChatUI

final class ChatLoomDrawnRichTests: XCTestCase {
    private func fields(_ value: Value) throws -> [String: Value] {
        guard case let .record(record) = value else {
            XCTFail("not a record")
            return [:]
        }
        return record.dictionary
    }

    private func file(_ mime: String, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 7_772_000), partialReference: nil, resource: LocalFileMediaResource(fileId: 7_772_000),
                          previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: nil,
                          attributes: attributes, alternativeRepresentations: [])
    }

    func testElementEncodingValidationImageOrderAndBoundedGeneratedCache() throws {
        let uniform = try fields(ChatLoomDrawnElement.rect("mk0_0", CGRect(x: 10, y: 20, width: 98, height: 34), color: PlatformColor(0xff0000), radius: .cornerRadius).value(imageName: nil, key: 7))
        XCTAssertEqual(uniform["k"], .string("r"))
        XCTAssertEqual(uniform["u"], .bool(false))
        XCTAssertEqual(uniform["cv"], .bool(true))
        XCTAssertEqual(uniform["r"], .double(5))
        XCTAssertNil(uniform["tl"])

        var uneven = ChatLoomDrawnElement.rect("mk1_0", CGRect(x: 0, y: 0, width: 50, height: 34), color: PlatformColor(white: 0.5, alpha: 1), radius: 5)
        uneven.corners = .init(5, 5, 12, 5)
        uneven.material = PlatformColor.black.withAlphaComponent(0.25)
        let unevenFields = try fields(uneven.value(imageName: nil, key: 1))
        XCTAssertEqual(unevenFields["u"], .bool(true))
        XCTAssertEqual(unevenFields["cv"], .bool(false))
        XCTAssertEqual(unevenFields["bl"], .double(12))
        XCTAssertNotEqual(unevenFields["t"], .null)

        var invalid = ChatLoomDrawnElement.rect("x", CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1), color: PlatformColor(0xff0000))
        XCTAssertFalse(invalid.valid)
        invalid.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertTrue(invalid.valid)
        XCTAssertFalse(ChatLoomDrawnElement(kind: .media, id: "m", frame: .zero).valid)
        XCTAssertFalse(ChatLoomDrawnElement(kind: .image, id: "i", frame: .zero).valid)

        let size = CGSize(width: 4, height: 4)
        let picture = try makeChatTestImage(size)
        let other = try makeChatTestImage(size, gray: 0.5)
        let elements: [ChatLoomDrawnElement] = [
            ChatLoomDrawnElement(kind: .image, id: "a", frame: CGRect(origin: .zero, size: size), image: picture),
            .source("avatar", "chatrichavatar:x", CGRect(x: 0, y: 0, width: 40, height: 40)),
            .media("video", kind: "wp", argument: "v1", CGRect(x: 0, y: 0, width: 100, height: 60)),
            ChatLoomDrawnElement(kind: .image, id: "b", frame: CGRect(origin: .zero, size: size), image: other),
            ChatLoomDrawnElement(kind: .image, id: "c", frame: CGRect(origin: .zero, size: size), image: picture)
        ]
        XCTAssertTrue(elements.flatMap(\.images).elementsEqual([picture, other, picture], by: { $0 === $1 }))
        guard case let .list(values) = ChatLoomDrawnElement.values(elements, names: ["n0", "n1", "img-a", "img-b", "img-c"][2...], key: 42) else {
            return XCTFail("not a list")
        }
        XCTAssertEqual(try values.map { try fields($0)["n"] }, [.string("img-a"), .string("chatrichavatar:x"), .string("chatrich:42:wp:v1"), .string("img-b"), .string("img-c")])

        let name = ChatLoomDrawnGeneratedImages.name(picture)
        XCTAssertNotEqual(name, ChatLoomDrawnGeneratedImages.name(other))
        XCTAssertTrue(ChatLoomDrawnGeneratedImages.handles(name) && ChatLoomDrawnGeneratedImages.name(picture) == name && ChatLoomDrawnGeneratedImages.image(name) === picture)
        for _ in 0 ... ChatLoomDrawnGeneratedImages.limit { _ = ChatLoomDrawnGeneratedImages.name(try makeChatTestImage(size)) }
        XCTAssertNil(ChatLoomDrawnGeneratedImages.image(name))
        let generated = ChatLoomDrawnGeneratedImages.element("g", picture, CGRect(x: 0, y: 0, width: 4, height: 4))
        XCTAssertTrue(generated.images.isEmpty && generated.name != nil)
    }

    func testRichDocumentMediaAndStickerRouting() {
        XCTAssertEqual(ChatLoomDrawnRichTextContent.videoArgument(3, square: false, round: false), "video.3.0")
        XCTAssertEqual(ChatLoomDrawnRichTextContent.videoArgument(3, square: true, round: false), "video.3.1")
        XCTAssertEqual(ChatLoomDrawnRichTextContent.videoArgument(3, square: true, round: true), "video.3.2")
        XCTAssertTrue(ChatLoomDrawnRich.hostsLayer("chatrich:3:rt:sticker.2"))
        XCTAssertTrue(ChatLoomDrawnRich.hostsLayer("chatrich:5:rt:video.3.2"))
        XCTAssertFalse(ChatLoomDrawnRich.hostsLayer("chatrich:5:rt:m.3.0.0.0."))
        XCTAssertFalse(ChatLoomDrawnRich.hostsLayer("chatrich:3:rt:model.2"))

        let video: [TelegramMediaFileAttribute] = [.Video(duration: 5, size: PixelDimensions(width: 640, height: 360), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        let round: [TelegramMediaFileAttribute] = [.Video(duration: 5, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
        let music: [TelegramMediaFileAttribute] = [.Audio(isVoice: false, duration: 120, title: "Song", performer: "Band", waveform: nil)]
        let voice: [TelegramMediaFileAttribute] = [.Audio(isVoice: true, duration: 4, title: nil, performer: nil, waveform: nil)]
        let stickerAttr: [TelegramMediaFileAttribute] = [.FileName(fileName: "sticker.tgs"), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .Sticker(displayText: "😀", packReference: nil, maskData: nil)]
        XCTAssertTrue(ChatLoomDrawnRichTextContent.isDocument(file("application/pdf", [.FileName(fileName: "paper.pdf")])))
        XCTAssertTrue(ChatLoomDrawnRichTextContent.isDocument(file("application/zip", [.FileName(fileName: "data.zip")])))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.isDocument(file("video/mp4", video)))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.isDocument(file("video/mp4", round)))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.isDocument(file("audio/mpeg", music)))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.isDocument(file("audio/ogg", voice)))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.isDocument(file("application/x-tgsticker", stickerAttr)))

        XCTAssertTrue(ChatLoomDrawnRichTextContent.hostsSticker(file("application/x-tgsticker", stickerAttr)))
        XCTAssertTrue(ChatLoomDrawnRichTextContent.hostsSticker(file("video/webm", [.FileName(fileName: "s.webm"), .ImageSize(size: PixelDimensions(width: 512, height: 512)), .Sticker(displayText: "😀", packReference: nil, maskData: nil)])))
        XCTAssertTrue(ChatLoomDrawnRichTextContent.hostsSticker(file("image/webp", [.FileName(fileName: "large.webp"), .ImageSize(size: PixelDimensions(width: 512, height: 512))])))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.hostsSticker(file("video/mp4", [.FileName(fileName: "clip.mp4")])))
        XCTAssertFalse(ChatLoomDrawnRichTextContent.hostsSticker(file("application/pdf", [.FileName(fileName: "paper.pdf")])))
    }

    func testSecretVideosNeverAutoplayOverTheirBlur() {
        XCTAssertFalse(ChatLoomVisualBubble.allowsAutoplay(secret: true, timeout: viewOnceTimeout))
        XCTAssertFalse(ChatLoomVisualBubble.allowsAutoplay(secret: true, timeout: 120))
        XCTAssertFalse(ChatLoomVisualBubble.allowsAutoplay(secret: false, timeout: 10))
        XCTAssertTrue(ChatLoomVisualBubble.allowsAutoplay(secret: false, timeout: nil))
        XCTAssertTrue(ChatLoomVisualBubble.allowsAutoplay(secret: false, timeout: 120))
    }
}
