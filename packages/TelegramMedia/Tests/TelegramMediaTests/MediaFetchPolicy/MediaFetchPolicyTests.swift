import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest
@testable import TelegramMedia

final class MediaFetchPolicyTests: XCTestCase {
    func testSavedCopyValidityAndMessageFetchCategory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bin")
        try Data(repeating: 1, count: 10).write(to: url); defer { try? FileManager.default.removeItem(at: url) }
        let ts = Int32((try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)).timeIntervalSince1970)
        let id = MediaId(namespace: 0, id: 7)
        func paths(size: Int64, mod: Int32, path: String = url.path) -> DownloadedFilesPaths {
            DownloadedFilesPaths(paths: [DownloadedPath(id: id, downloadedPath: path, size: size, lastModified: mod)])
        }
        XCTAssertEqual(validDownloadedPath(paths(size: 10, mod: ts), id), url.path)
        XCTAssertNil(validDownloadedPath(paths(size: 10, mod: ts), MediaId(namespace: 0, id: 8)))
        XCTAssertNil(validDownloadedPath(paths(size: 11, mod: ts), id))
        XCTAssertNil(validDownloadedPath(paths(size: 10, mod: ts - 1), id))
        XCTAssertNil(validDownloadedPath(paths(size: 10, mod: ts, path: url.path + ".missing"), id))

        let messageId = MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1)), namespace: 0, id: 10)
        let cases: [(TelegramMediaFile, MediaFetchCategory)] = [
            (makeTestFile(id: 1, namespace: Namespaces.Media.CloudFile, mimeType: "audio/ogg", attributes: [.Audio(isVoice: true, duration: 5, title: nil, performer: nil, waveform: nil)]), .voice),
            (makeTestFile(id: 2, namespace: Namespaces.Media.CloudFile, mimeType: "video/mp4", attributes: [.Video(duration: 5, size: PixelDimensions(width: 240, height: 240), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]), .voice),
            (makeTestFile(id: 3, namespace: Namespaces.Media.CloudFile, mimeType: "video/mp4", attributes: [.Animated, .Video(duration: 2, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]), .animation),
            (makeTestFile(id: 4, namespace: Namespaces.Media.CloudFile, mimeType: "application/pdf", attributes: [.FileName(fileName: "doc.pdf")]), .file),
        ]
        for (file, exp) in cases {
            var queried: [MediaFetchCategory] = []
            _ = resolveChatMessageFileStatus(messageId: messageId, file: file, useVideoThumb: false) { cat, _, _ in queried.append(cat); return .single(.Fetching(isActive: false, progress: 0.5)) }.start()
            XCTAssertEqual(queried, [exp])
        }
    }
}
