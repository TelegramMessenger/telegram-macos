import AssetBytes
import AVFoundation
import XCTest

final class AssetFileTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("asset-file-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func fixture(_ path: String) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent(path)
    }

    private func video(_ name: String) -> URL {
        fixture("tools/tests/video-playback/fixtures/" + name)
    }

    private func rendered(_ image: CGImage) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return try XCTUnwrap(context.makeImage()?.dataProvider?.data as Data?)
    }

    func testFirstFrameMatchesADirectImageGeneratorRequest() throws {
        for name in ["h264.mp4", "h264-rotated.mp4", "hevc.mp4"] {
            let asset = AVAsset(url: video(name))
            let generator = AVAssetImageGenerator(asset: asset)
            generator.maximumSize = CGSize(width: 320, height: 320)
            generator.appliesPreferredTrackTransform = true
            let expected = try generator.copyCGImage(at: CMTime(seconds: 0, preferredTimescale: asset.duration.timescale), actualTime: nil)
            let frame = try XCTUnwrap(AssetFile(url: video(name)).thumbnails(composition: nil).firstFrame(size: CGSize(width: 320, height: 320)))
            XCTAssertEqual(frame.width, expected.width)
            XCTAssertEqual(frame.height, expected.height)
            XCTAssertEqual(try rendered(frame), try rendered(expected), name)
        }
    }

    func testVideoReportsItsRotatedSizeSoundAndDuration() throws {
        let plain = AssetFile(url: video("h264.mp4")), rotated = AssetFile(url: video("h264-rotated.mp4"))
        XCTAssertEqual(try XCTUnwrap(plain.video).size, CGSize(width: 128, height: 96))
        XCTAssertEqual(try XCTUnwrap(rotated.video).size, CGSize(width: 96, height: 128))
        XCTAssertTrue(try XCTUnwrap(rotated.video).hasAudio)
        XCTAssertEqual(rotated.duration, 3)
        var data = try Data(contentsOf: video("h264.mp4"))
        data.replaceSubrange(try XCTUnwrap(data.range(of: Data("trak".utf8), options: .backwards)), with: Data("free".utf8))
        let silent = directory.appendingPathComponent("silent.mp4")
        try data.write(to: silent)
        XCTAssertFalse(try XCTUnwrap(AssetFile(url: silent).video).hasAudio)
    }

    func testArtworkIsReadFromTheSongFile() throws {
        let cover = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(repeating: 7, count: 64)
        let source = fixture("packages/FoundationUtils/Tests/ObjcUtilsTests/Fixtures/artist-only.m4a"), covered = directory.appendingPathComponent("covered.m4a")
        XCTAssertNil(AssetFile(url: source).artwork)
        let export = try XCTUnwrap(AVAssetExportSession(asset: AVAsset(url: source), presetName: AVAssetExportPresetPassthrough))
        let item = AVMutableMetadataItem()
        item.identifier = .commonIdentifierArtwork
        item.dataType = kCMMetadataBaseDataType_JPEG as String
        item.value = cover as NSData
        export.metadata = [item]
        export.outputURL = covered
        export.outputFileType = .m4a
        let finished = expectation(description: "exported")
        export.exportAsynchronously { finished.fulfill() }
        wait(for: [finished], timeout: 10)
        XCTAssertEqual(export.status, .completed)
        XCTAssertEqual(AssetFile(url: covered).artwork, cover)
        XCTAssertEqual(AssetFile(url: covered).tags, ["performer": "", "title": ""])
        XCTAssertNil(AssetFile(url: covered).video)
    }

    func testDamagedFilesHaveNoMedia() throws {
        let damaged = directory.appendingPathComponent("damaged.mp4")
        for data in [Data(), Data(repeating: 0x5A, count: 4096)] {
            try data.write(to: damaged)
            let file = AssetFile(url: damaged)
            XCTAssertNil(file.video)
            XCTAssertNil(file.artwork)
            XCTAssertNil(file.thumbnails(composition: nil).firstFrame(size: CGSize(width: 320, height: 320)))
            XCTAssertEqual(file.duration, 0)
            XCTAssertEqual(file.tags, ["performer": "", "title": ""])
        }
    }
}
