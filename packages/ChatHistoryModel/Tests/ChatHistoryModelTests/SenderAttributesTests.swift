import ChatHistoryModel
import Foundation
import TelegramCore
import TelegramMediaImages
import XCTest

final class SenderAttributesTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("sender-attributes-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func attributes(_ mime: String, name: String, data: Data) throws -> [TelegramMediaFileAttribute] {
        let url = directory.appendingPathComponent(name)
        try data.write(to: url)
        return Sender.fileAttributes(for: mime, path: url.path, isMedia: true)
    }

    private func fixture(_ path: String, renaming atoms: [(String, String)] = []) throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        var data = try Data(contentsOf: root.appendingPathComponent(path))
        for (atom, name) in atoms {
            let range = try XCTUnwrap(data.range(of: try XCTUnwrap(atom.data(using: .isoLatin1)), options: .backwards))
            data.replaceSubrange(range, with: Data(name.utf8))
        }
        return data
    }

    private func song(_ atoms: [(String, String)] = []) throws -> Data {
        try fixture("packages/FoundationUtils/Tests/ObjcUtilsTests/Fixtures/artist-only.m4a", renaming: atoms)
    }

    private func video(_ name: String, _ atoms: [(String, String)] = []) throws -> Data {
        try fixture("tools/tests/video-playback/fixtures/" + name, renaming: atoms)
    }

    func testSongKeepsItsTagsAndDuration() throws {
        XCTAssertEqual(try attributes("audio/mp4", name: "Song-Artist.m4a", data: song()), [
            .Audio(isVoice: false, duration: 1, title: "Metadata Test", performer: "Test Artist", waveform: nil),
            .FileName(fileName: "Song-Artist.m4a")
        ])
    }

    func testMissingSongTagsStayEmptyInsteadOfUsingTheFileName() throws {
        XCTAssertEqual(try attributes("audio/mp4", name: "Song-Artist.m4a", data: song([("©ART", "xART")])), [
            .Audio(isVoice: false, duration: 1, title: "Metadata Test", performer: "", waveform: nil),
            .FileName(fileName: "Song-Artist.m4a")
        ])
        XCTAssertEqual(try attributes("audio/mp4", name: "Song-Artist.m4a", data: song([("©ART", "xART"), ("©nam", "xxxx")])), [
            .Audio(isVoice: false, duration: 1, title: "", performer: "", waveform: nil),
            .FileName(fileName: "Song-Artist.m4a")
        ])
    }

    func testVideoSizeFollowsTheTrackRotation() throws {
        for (name, size) in [("h264.mp4", PixelDimensions(width: 128, height: 96)), ("h264-rotated.mp4", PixelDimensions(width: 96, height: 128))] {
            XCTAssertEqual(try attributes("video/mp4", name: name, data: video(name)), [
                .Video(duration: 3, size: size, flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil),
                .FileName(fileName: name)
            ])
        }
    }

    func testVideoWithoutSoundIsAnimated() throws {
        XCTAssertEqual(try attributes("video/mp4", name: "silent.mp4", data: video("h264.mp4", [("trak", "free")])), [
            .Video(duration: 3, size: PixelDimensions(width: 128, height: 96), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil),
            .FileName(fileName: "silent.mp4"),
            .Animated
        ])
    }

    func testSilentVideoInAnAlbumOrFromAnEditedPhotoIsNotAnimated() throws {
        let url = directory.appendingPathComponent("silent.mp4")
        try video("h264.mp4", [("trak", "free")]).write(to: url)
        XCTAssertTrue(Sender.fileAttributes(for: "video/mp4", path: url.path, isMedia: true).contains(.Animated))
        XCTAssertFalse(Sender.fileAttributes(for: "video/mp4", path: url.path, isMedia: true, inCollage: true).contains(.Animated))
        EditedPhotoVideos.shared.add(path: url.path)
        XCTAssertFalse(Sender.fileAttributes(for: "video/mp4", path: url.path, isMedia: true).contains(.Animated))
    }

    func testVideoKeepsAFractionalDuration() throws {
        var data = try video("h264.mp4")
        let timescale = try XCTUnwrap(data.range(of: Data("mvhd".utf8))).upperBound + 12
        data.replaceSubrange(timescale ..< timescale + 4, with: [0, 0, 0x96, 0])
        XCTAssertEqual(try attributes("video/mp4", name: "long.mp4", data: data).first,
                       .Video(duration: 3.75, size: PixelDimensions(width: 128, height: 96), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil))
    }

    func testDamagedVideoIsSentAsAFile() throws {
        XCTAssertEqual(try attributes("video/mp4", name: "damaged.mp4", data: video("h264.mp4", [("moov", "xxxx")])), [.FileName(fileName: "damaged.mp4")])
        XCTAssertEqual(try attributes("video/mp4", name: "empty.mp4", data: Data()), [.FileName(fileName: "empty.mp4")])
    }
}
