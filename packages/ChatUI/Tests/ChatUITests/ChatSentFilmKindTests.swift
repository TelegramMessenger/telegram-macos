import ChatHistoryModel
import ChatModeTypes
import ImageDecodeXPC
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaImages
import TelegramTheme
import XCTest

extension ChatHistoryMediaModeTests {
    private func useBundledMimeTypes() {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        setMimeTypesFileURL(root.appendingPathComponent("Resources/data/mime-types.txt"))
        addTeardownBlock { setMimeTypesFileURL(nil) }
    }

    private func sent(_ name: String, isFile: Bool = false, isCollage: Bool = false) throws -> Media {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent(name).path
        try Data("film".utf8).write(to: URL(fileURLWithPath: path))
        var sent: Media?
        let finished = expectation(description: name), account = try sharedCardAccount().account
        let sending = Sender.generateMedia(for: MediaSenderContainer(path: path, isFile: isFile), account: account, isSecretRelated: false, isCollage: isCollage).start(next: { sent = $0.0 }, completed: {
            if name == "a.webp" { XCTAssertEqual(takeSenderOptions(for: [URL(fileURLWithPath: path)]), [.media]) }
            finished.fulfill()
        })
        wait(for: [finished], timeout: 10)
        sending.dispose()
        return try XCTUnwrap(sent)
    }

    func testAFilmThatIsNotMpeg4IsNotSentAsMpeg4() throws {
        useBundledMimeTypes()
        for (name, type) in [("clip.webm", "video/webm"), ("clip.mkv", "video/mkv"), ("clip.avi", "video/x-msvideo")] {
            let file = try XCTUnwrap(sent(name) as? TelegramMediaFile)
            XCTAssertEqual(file.mimeType, type)
            XCTAssertEqual(file.fileName, name)
        }
        XCTAssertEqual((try sent("clip.mp4") as? TelegramMediaFile)?.mimeType, "video/mp4")
    }

    func testAWebPPictureIsAPhotoAndAloneAsAFileASticker() throws {
        useBundledMimeTypes()
        let helpers = HeadlessIsolatedHelpers(), service = IsolatedTransport(helper: .imageDecode, backend: helpers, limits: IsolatedHelper.imageDecodeLimits), previous = ImageDecodeClient.shared
        helpers.handle("ImageDecodeService") { request, answer in
            let reply = ImageDecodeReply.described(type: "org.webmproject.webp", width: 1600, height: 900), isProbe = ImageDecodeRequest(request.message)?.options.probeOnly == true
            answer(.message((isProbe ? reply : reply.withPixels(Data(count: 1280 * 720 * 4), width: 1280, height: 720)).message))
        }
        ImageDecodeClient.install(ImageDecodeClient { service })
        defer { ImageDecodeClient.install(previous) }
        XCTAssertEqual((try sent("a.webp") as? TelegramMediaImage)?.representations.first?.dimensions, PixelDimensions(width: 1280, height: 720))
        XCTAssertEqual((try sent("a.webp", isFile: true) as? TelegramMediaFile)?.isSticker, true)
        XCTAssertEqual((try sent("a.webp", isFile: true, isCollage: true) as? TelegramMediaFile)?.isSticker, false)
    }

    func testTheSendWindowOffersMediaForTheFilmsThatAreSentAsFilms() {
        useBundledMimeTypes()
        for ending in ["mp4", "mov", "qt", "m4v", "webm", "mkv", "avi"] {
            let expected: PreviewOptions = ["webm", "mkv", "avi"].contains(ending) ? .file : .media
            XCTAssertEqual(takeSenderOptions(for: [URL(fileURLWithPath: "/clip." + ending)]), [expected], ending)
        }
    }

    func testAReceivedQuickTimeOrAviFileIsAFilm() {
        for type in ["video/quicktime", "video/x-msvideo", "video/m4v", "video/mp4"] {
            let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
                                         previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: type, size: nil, attributes: [], alternativeRepresentations: [])
            XCTAssertTrue(file.isVideoFile, type)
        }
    }
}
