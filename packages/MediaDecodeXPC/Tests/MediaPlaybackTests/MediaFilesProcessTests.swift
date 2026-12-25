#if canImport(MediaPlaybackHelper)
import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import MediaPlayback
import PlatformServices
import XCTest

final class MediaFilesProcessTests: XCTestCase {
    #if os(Windows)
    private static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.mediaPlayback.name: IsolatedHelper.mediaPlayback.name])

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    private let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Playback/tests/media").standardized
    private lazy var files = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: MediaFilesProcessTests.programs)).mediaFiles

    private func read<Answer>(_ bytes: Data, _ question: (String) -> Answer) throws -> Answer {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try bytes.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        return question(file.path)
    }

    func testTheHelperReadsASongWithACoverOfSeveralParts() throws {
        func size(_ count: Int) -> Data { Data([21, 14, 7, 0].map { UInt8(truncatingIfNeeded: count >> $0) & 0x7F }) }
        func frame(_ name: String, _ body: Data) -> Data { Data(name.utf8) + size(body.count) + [0, 0] + body }
        let cover = Data((0 ..< 3 << 20).map { UInt8(truncatingIfNeeded: $0 >> 8 ^ $0) })
        let tags = frame("TIT2", Data("\u{3}Утро".utf8)) + frame("TPE1", Data("\u{3}Alex Ray".utf8)) + frame("APIC", Data("\u{3}image/jpeg\u{0}\u{3}\u{0}".utf8) + cover)
        let song = try Data("ID3".utf8) + [4, 0, 0] + size(tags.count) + tags + Data(contentsOf: samples.appendingPathComponent("tone.mp3"))
        let audio = try read(song, files.audio(path:))
        XCTAssertEqual([audio.title, audio.performer], ["Утро", "Alex Ray"])
        XCTAssertEqual(audio.duration, 1, accuracy: 0.03)
        XCTAssertEqual(try read(song, files.artwork(path:)), cover)
    }

    func testTheHelperReadsAVideoAndItsFirstFrame() throws {
        let movie = samples.appendingPathComponent("tone.mp4").path
        let video = try XCTUnwrap(files.video(path: movie)), frame = try XCTUnwrap(files.firstFrame(path: movie, maximumSize: CGSize(width: 160, height: 160)))
        XCTAssertEqual(video.duration, 4)
        XCTAssertEqual(video.size, CGSize(width: 320, height: 180))
        XCTAssertTrue(video.hasAudio)
        XCTAssertEqual([frame.width, frame.height], [160, 90])
        XCTAssertGreaterThan(Set(try XCTUnwrap(frame.pixels).premultipliedRGBA).count, 16)
    }

    func testADamagedFileGetsNoAnswerAndTheHelperGoesOn() throws {
        let movie = try Data(contentsOf: samples.appendingPathComponent("tone.mp4"))
        for damaged in [Data(repeating: 0xA5, count: 70_000), movie.dropLast()] {
            XCTAssertNil(try read(damaged, files.video(path:)))
            XCTAssertNil(try read(damaged) { files.firstFrame(path: $0, maximumSize: CGSize(width: 160, height: 160)) })
            XCTAssertNil(try read(damaged, files.artwork(path:)))
            XCTAssertNotNil(try read(movie, files.video(path:)))
        }
    }
}
#endif
