import Foundation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeFilesTests: MediaDecodeHelperTestCase {
    private lazy var files = MediaDecodeFiles(client: client())

    private func path(_ bytes: Data, _ name: String = "song.mp3") throws -> String {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent(name)
        try bytes.write(to: file)
        return file.path
    }

    private func song(_ frames: [(String, Data)]) throws -> Data {
        func size(_ count: Int) -> Data { Data([21, 14, 7, 0].map { UInt8(truncatingIfNeeded: count >> $0) & 0x7F }) }
        let tags = frames.reduce(Data()) { $0 + Data($1.0.utf8) + size($1.1.count) + [0, 0] + $1.1 }
        return try Data("ID3".utf8) + [4, 0, 0] + size(tags.count) + tags + Self.film("tone.mp3")
    }

    func testASongHasItsTagsLengthAndCover() throws {
        let cover = Data((0 ..< 3 << 20).map { UInt8(truncatingIfNeeded: $0 >> 8 ^ $0) }), picture = Data("\u{3}image/jpeg\u{0}\u{3}\u{0}".utf8) + cover
        let song = try path(song([("TIT2", Data("\u{3}Утро".utf8)), ("TPE1", Data("\u{3}Alex Ray".utf8)), ("TPE2", Data("\u{3}Other".utf8)), ("APIC", picture)]))
        let audio = files.audio(path: song)
        XCTAssertEqual([audio.title, audio.performer], ["Утро", "Alex Ray"])
        XCTAssertEqual(audio.duration, 1, accuracy: 0.05)
        XCTAssertEqual(files.artwork(path: song), cover)
        let plain = try path(self.song([("TPE2", Data("\u{3}Album Artist".utf8))]))
        XCTAssertEqual(files.audio(path: plain).performer, "Album Artist")
        XCTAssertNil(files.artwork(path: plain))
        #if !os(Windows)
        let link = song + ".link"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: song)
        XCTAssertEqual(files.audio(path: link).title, "Утро")
        #endif
    }

    func testTheTagsOfAnOggFileAreFoundInItsTrack() throws {
        let audio = files.audio(path: try path(Self.film("vorbis.ogg"), "vorbis.ogg"))
        XCTAssertEqual([audio.title, audio.performer], ["Утро", "Alex Ray"])
        XCTAssertEqual(audio.duration, 0.5, accuracy: 0.01)
        XCTAssertEqual(files.audio(path: try path(Self.film("voice.ogg"), "voice.ogg")).duration, 3, accuracy: 0.05)
    }

    func testAVideoHasItsSizeSoundAndFirstFrame() throws {
        let movie = try path(Self.film("tone.mp4"), "tone.mp4"), video = try XCTUnwrap(files.video(path: movie))
        XCTAssertEqual(video.duration, 4)
        XCTAssertEqual(video.size, CGSize(width: 320, height: 180))
        XCTAssertTrue(video.hasAudio)
        let frame = try XCTUnwrap(files.firstFrame(path: movie, maximumSize: CGSize(width: 160.5, height: 160))), fitted = try XCTUnwrap(MediaDecodeFramePlan.fit(video.size, within: CGSize(width: 160, height: 160))).size
        XCTAssertEqual(CGSize(width: frame.width, height: frame.height), fitted)
        XCTAssertGreaterThan(Set(try XCTUnwrap(frame.pixels).premultipliedRGBA).count, 16)
        for size in [CGSize.zero, CGSize(width: -1, height: CGFloat.nan), CGSize(width: CGFloat.infinity, height: 5000)] {
            XCTAssertEqual(files.firstFrame(path: movie, maximumSize: size)?.width, 320)
        }
        XCTAssertNil(files.artwork(path: movie))
        XCTAssertNil(files.video(path: try path(Self.film("tone.mp3"))))
    }

    func testADamagedOrMissingFileGetsNoAnswerAndTheHelperGoesOn() throws {
        let movie = try path(Self.film("tone.mp4"), "tone.mp4"), noise = try path(Data(repeating: 0xA5, count: 70_000), "noise.mp4")
        for damaged in [noise, noise + ".gone", try path(Data(), "empty.mp4"), ""] {
            XCTAssertNil(files.video(path: damaged))
            XCTAssertNil(files.firstFrame(path: damaged, maximumSize: CGSize(width: 160, height: 160)))
            XCTAssertNil(files.artwork(path: damaged))
            XCTAssertEqual(files.audio(path: damaged), PlatformAudioFile())
            XCTAssertNotNil(files.video(path: movie))
        }
    }
}
