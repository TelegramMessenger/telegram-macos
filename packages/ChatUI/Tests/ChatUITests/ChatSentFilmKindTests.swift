import ChatHistoryModel
import ChatModeTypes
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

    private func sentFile(_ name: String) throws -> TelegramMediaFile {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent(name).path
        try Data("film".utf8).write(to: URL(fileURLWithPath: path))
        var sent: Media?
        let finished = expectation(description: name), account = try sharedCardAccount().account
        let sending = Sender.generateMedia(for: MediaSenderContainer(path: path), account: account, isSecretRelated: false).start(next: { sent = $0.0 }, completed: { finished.fulfill() })
        wait(for: [finished], timeout: 10)
        sending.dispose()
        return try XCTUnwrap(sent as? TelegramMediaFile)
    }

    func testAFilmThatIsNotMpeg4IsNotSentAsMpeg4() throws {
        useBundledMimeTypes()
        for (name, type) in [("clip.webm", "video/webm"), ("clip.mkv", "video/mkv"), ("clip.avi", "video/x-msvideo")] {
            let file = try sentFile(name)
            XCTAssertEqual(file.mimeType, type)
            XCTAssertEqual(file.fileName, name)
        }
        XCTAssertEqual(try sentFile("clip.mp4").mimeType, "video/mp4")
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
