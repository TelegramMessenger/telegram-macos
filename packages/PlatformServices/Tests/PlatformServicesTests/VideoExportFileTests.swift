import Foundation
@testable import PlatformServices
import XCTest

final class VideoExportFileTests: XCTestCase {
    private typealias Packet = (stream: VideoExportFile.Stream, shown: Int64, decoded: Int64, duration: Int64, isKeyframe: Bool, size: Int)

    private static let videoConfiguration = Data([1, 0x64, 0, 0x1f, 0xff, 0xe1, 0, 4, 0x67, 0x64, 0, 1, 0xac, 0xb2, 1, 0, 4, 0x68, 0xeb, 0xec, 0xb2])
    private static let reserved: Int64 = 65536

    private var path = ""

    override func setUp() {
        path = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString).mp4").path
    }

    override func tearDown() {
        try? FileManager.default.removeItem(atPath: path)
    }

    private func makeFile(reserved: Int64 = reserved, hasAudio: Bool = false, allowsHeaderAtEnd: Bool = false, at path: String? = nil) -> VideoExportFile? {
        guard let video = VideoExportTrackFormat.h264(width: 640, height: 360, timescale: 90000, configuration: Self.videoConfiguration) else { return nil }
        let audio = VideoExportTrackFormat.aac(sampleRate: 44100, channels: 2, bitRate: 64000, configuration: Data([0x12, 0x10]))
        return VideoExportFile(path: path ?? self.path, reservedHeaderSize: reserved, video: video, audio: hasAudio ? audio : nil, allowsHeaderAtEnd: allowsHeaderAtEnd)
    }

    private func content(_ packet: Packet) -> [UInt8] {
        (0 ..< packet.size).map { UInt8(truncatingIfNeeded: Int(packet.decoded) &+ $0) }
    }

    private func write(_ packet: Packet, to file: VideoExportFile) -> Bool {
        file.write(VideoExportPacket(data: Data(content(packet)), presentationTime: packet.shown, decodeTime: packet.decoded, duration: packet.duration, isKeyframe: packet.isKeyframe), to: packet.stream)
    }

    private func export(_ packets: [Packet], reserved: Int64 = reserved) throws -> [UInt8] {
        let file = try XCTUnwrap(makeFile(reserved: reserved, hasAudio: packets.contains { $0.stream == .audio }))
        for packet in packets { XCTAssertTrue(write(packet, to: file)) }
        XCTAssertTrue(file.finish())
        return [UInt8](try Data(contentsOf: URL(fileURLWithPath: path)))
    }

    private func picture(_ frame: Int, decodedAt slot: Int, duration: Int = 3000, isKeyframe: Bool, size: Int) -> Packet {
        (.video, Int64(frame * duration), Int64(slot * duration), Int64(duration), isKeyframe, size)
    }

    private func sound(_ index: Int, duration: Int64 = 1024, size: Int) -> Packet {
        let time = Int64(index * 1024 - 2112)
        return (.audio, time, time, duration, true, size)
    }

    private var reorderedExport: [Packet] {
        let order = [0, 3, 1, 2, 6, 4, 5, 7, 8, 11, 9, 10]
        let pictures = order.enumerated().map { picture($1, decodedAt: $0 - 1, isKeyframe: $1 % 7 == 0, size: 900 + $1 * 10) }
        return pictures + (0 ..< 19).map { sound($0, duration: $0 < 18 ? 1024 : 320, size: 180 + $0 % 4) }
    }

    private func assertHeader(_ expected: String, _ packets: [Packet], file: StaticString = #filePath, line: UInt = #line) throws {
        let bytes = try export(packets)
        let movie = [UInt8](try XCTUnwrap(Data(base64Encoded: expected, options: .ignoreUnknownCharacters)))
        XCTAssertEqual(Array(bytes[32 ..< 32 + movie.count]), movie, file: file, line: line)
        XCTAssertEqual(Boxes(bytes).names, ["ftyp", "moov", "free", "free", "mdat"], file: file, line: line)
    }

    func testReorderedPicturesAndPrimedSoundGetTheHeaderOfFFmpeg() throws {
        try assertHeader("""
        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
        """, reorderedExport)
    }

    func testPicturesThatStartLateGetTheHeaderOfFFmpeg() throws {
        try assertHeader("""
        AAACvG1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAACWAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAIAAAJIdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAACWAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA
        AAABaAAAAAAAMGVkdHMAAAAoZWxzdAAAAAAAAAACAAAAQv////8AAQAAAAAAVAAAAAAAAQAAAAABtG1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAAB1MVcQAAAAAAC1oZGxyAAAA
        AAAAAAB2aWRlAAAAAAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAV9taW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAEfc3Ri
        bAAAAJdzdHNkAAAAAAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAA
        AB1hdmNDAWQAH//hAARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAAAA4QAAAOEAAAAAoc3R0cwAAAAAAAAADAAAAAQAADBwAAAABAAALVAAAAAEAAAXcAAAAFHN0c3MAAAAAAAAAAQAA
        AAEAAAAcc3RzYwAAAAAAAAABAAAAAQAAAAMAAAABAAAAFHN0c3oAAAAAAAAAMgAAAAMAAAAUc3RjbwAAAAAAAAABAAEAMA==
        """, [(.video, 6000, 6000, 3000, true, 50), (.video, 9100, 9100, 3000, false, 50), (.video, 12000, 12000, 1500, false, 50)])
    }

    func testChunksOfOneMegabyteGetTheHeaderOfFFmpeg() throws {
        try assertHeader("""
        AAACtG1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAACGAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAIAAAJAdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAACGAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA
        AAABaAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAAhgAAAAAAAQAAAAABuG1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAAC7gVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAA
        AAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAWNtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAEjc3RibAAAAJdzdHNkAAAA
        AAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAAAB1hdmNDAWQAH//h
        AARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAA8ABpAPAAaQAAAAYc3R0cwAAAAAAAAABAAAABAAAC7gAAAAUc3RzcwAAAAAAAAABAAAAAQAAABxzdHNjAAAAAAAAAAEAAAABAAAAAgAA
        AAEAAAAkc3RzegAAAAAAAAAAAAAABAAJJ8AABtg/AAAAAQAAAAcAAAAYc3RjbwAAAAAAAAACAAEAMAARAC8=
        """, [(.video, 0, 0, 3000, true, 600_000), (.video, 3000, 3000, 3000, false, 448_575), (.video, 6000, 6000, 3000, false, 1), (.video, 9000, 9000, 3000, false, 7)])
    }

    func testDeeplyReorderedPicturesGetTheHeaderOfFFmpeg() throws {
        try assertHeader("""
        AAAC2G1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAAADIAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAIAAAJkdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAAADIAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA
        AAABaAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAAyAAAF3AAAQAAAAAB3G1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAAFIIVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAA
        AAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAYdtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAFHc3RibAAAAJdzdHNkAAAA
        AAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAAAB1hdmNDAWQAH//h
        AARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAAABBoAAAQaAAAAAYc3R0cwAAAAAAAAABAAAABgAAC7gAAAAUc3RzcwAAAAAAAAABAAAAAQAAADhjdHRzAAAAAAAAAAUAAAABAAAXcAAA
        AAEAAEZQAAAAAQAAC7gAAAABAAAjKAAAAAIAAAAAAAAAHHN0c2MAAAAAAAAAAQAAAAEAAAAGAAAAAQAAABRzdHN6AAAAAAAAAEYAAAAGAAAAFHN0Y28AAAAAAAAAAQABADA=
        """, [0, 5, 1, 4, 2, 3].enumerated().map { picture($1, decodedAt: $0 - 2, isKeyframe: $0 == 0, size: 70) })
    }

    func testDeeplyReorderedPicturesThatStartLateLastUntilTheEnd() throws {
        let bytes = try export([1, 6, 2, 5, 3, 4].enumerated().map { picture($1, decodedAt: $0 - 2, isKeyframe: $0 == 0, size: 70) })
        XCTAssertEqual(try XCTUnwrap(Boxes(bytes).tracks.first).table("stts", width: 2), [[5, 3000], [1, 6000]])
    }

    func testSoundThatArrivesAfterThePicturesGetsTheHeaderOfFFmpeg() throws {
        let pictures = (0 ..< 26).map { picture($0, decodedAt: $0, duration: 45000, isKeyframe: true, size: 40) }
        try assertHeader("""
        AAAFam1vb3YAAABsbXZoZAAAAAAAAAAAAAAAAAAAA+gAADLIAAEAAAEAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAA
        AAAAAAAAAAAAAAMAAAJwdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAQAAAAAAADLIAAAAAAAAAAAAAAAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAKA
        AAABaAAAAAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAyyAAAAAAAAQAAAAAB6G1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAABX5AAEdpQVcQAAAAAAC1oZGxyAAAAAAAAAAB2aWRlAAAA
        AAAAAAAAAAAAVmlkZW9IYW5kbGVyAAAAAZNtaW5mAAAAFHZtaGQAAAABAAAAAAAAAAAAAAAkZGluZgAAABxkcmVmAAAAAAAAAAEAAAAMdXJsIAAAAAEAAAFTc3RibAAAAJdzdHNkAAAA
        AAAAAAEAAACHYXZjMQAAAAAAAAABAAAAAAAAAAAAAAAAAAAAAAKAAWgASAAAAEgAAAAAAAAAAQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAABj//wAAAB1hdmNDAWQAH//h
        AARnZAABrLIBAARo6+yyAAAAFGJ0cnQAAAAAAAACgAAAAoAAAAAYc3R0cwAAAAAAAAABAAAAGgAAr8gAAAAoc3RzYwAAAAAAAAACAAAAAQAAAAcAAAABAAAAAgAAAAEAAAABAAAAFHN0
        c3oAAAAAAAAAKAAAABoAAABgc3RjbwAAAAAAAAAUAAEAMAABAawAAQI4AAECxAABA1AAAQPcAAEEaAABBPQAAQWAAAEGDAABBpgAAQckAAEHsAABCDwAAQjIAAEJVAABCeAAAQpsAAEK
        +AABC4QAAAKGdHJhawAAAFx0a2hkAAAAAwAAAAAAAAAAAAAAAgAAAAAAADKzAAAAAAAAAAAAAAABAQAAAAABAAAAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAAAAAQAAAAAAAAAAAAAAA
        AAAAJGVkdHMAAAAcZWxzdAAAAAAAAAABAAAyswAACEAAAQAAAAAB/m1kaWEAAAAgbWRoZAAAAAAAAAAAAAAAAAAArEQACMQAVcQAAAAAAC1oZGxyAAAAAAAAAABzb3VuAAAAAAAAAAAA
        AAAAU291bmRIYW5kbGVyAAAAAaltaW5mAAAAEHNtaGQAAAAAAAAAAAAAACRkaW5mAAAAHGRyZWYAAAAAAAAAAQAAAAx1cmwgAAAAAQAAAW1zdGJsAAAAe3N0c2QAAAAAAAAAAQAAAGtt
        cDRhAAAAAAAAAAEAAAAAAAAAAAACABAAAAAArEQAAAAAADNlc2RzAAAAAAOAgIAiAAIABICAgBRAFQAAAAAA+gAAAIaVBYCAgAISEAaAgIABAgAAABRidHJ0AAAAAAAA+gAAAIaVAAAA
        GHN0dHMAAAAAAAAAAQAAAjEAAAQAAAAAKHN0c2MAAAAAAAAAAgAAAAEAAAABAAAAAQAAABQAAAIeAAAAAQAAABRzdHN6AAAAAAAAAGQAAAIxAAAAYHN0Y28AAAAAAAAAFAABAUgAAQHU
        AAECYAABAuwAAQN4AAEEBAABBJAAAQUcAAEFqAABBjQAAQbAAAEHTAABB9gAAQhkAAEI8AABCXwAAQoIAAEKlAABCyAAAQusAAAAGnNncGQBAAAAcm9sbAAAAAIAAAAB//8AAAAcc2Jn
        cAAAAAByb2xsAAAAAQAAAjEAAAAB
        """, pictures + (0 ..< 561).map { sound($0, size: 100) })
    }

    func testEverySampleIsFoundThroughTheTables() throws {
        let bytes = try export(reorderedExport)
        let tracks = Boxes(bytes).tracks
        for (track, stream) in zip(tracks, [VideoExportFile.Stream.video, .audio]) {
            let packets = reorderedExport.filter { $0.stream == stream }
            let samples = try track.samples()
            XCTAssertEqual(samples.map(\.size), packets.map(\.size))
            XCTAssertEqual(samples.map(\.decoded), packets.map { $0.decoded - packets[0].decoded })
            XCTAssertEqual(samples.map(\.delay), packets.map { $0.shown - $0.decoded })
            for (sample, packet) in zip(samples, packets) {
                XCTAssertEqual(Array(bytes[sample.position ..< sample.position + sample.size]), content(packet))
            }
        }
        XCTAssertEqual(tracks.count, 2)
    }

    func testAHeaderThatDoesNotFitFails() throws {
        let size = Int64(try Boxes(export(reorderedExport)).size("moov"))
        for (reserved, fits) in [(size + 8, true), (size + 7, false), (size, false), (0, false)] {
            let file = try XCTUnwrap(makeFile(reserved: reserved, hasAudio: true))
            for packet in reorderedExport { XCTAssertTrue(write(packet, to: file)) }
            XCTAssertEqual(file.finish(), fits, "\(reserved - size)")
        }
        XCTAssertNil(makeFile(reserved: -1))
    }

    func testAHeaderThatDoesNotFitGoesToTheEndWhenThatIsAllowed() throws {
        for (reserved, names) in [(65536, ["ftyp", "moov", "free", "free", "mdat"]), (64, ["ftyp", "free", "free", "mdat", "moov"]), (8, ["ftyp", "free", "free", "mdat", "moov"])] {
            let file = try XCTUnwrap(makeFile(reserved: Int64(reserved), allowsHeaderAtEnd: true))
            let packets = reorderedExport.filter { $0.stream == .video }
            for packet in packets { XCTAssertTrue(write(packet, to: file)) }
            XCTAssertTrue(file.finish())
            let boxes = Boxes([UInt8](try Data(contentsOf: URL(fileURLWithPath: path))))
            XCTAssertEqual(boxes.names, names)
            for (sample, packet) in zip(try XCTUnwrap(boxes.tracks.first).samples(), packets) {
                XCTAssertEqual(Array(boxes.bytes[sample.position ..< sample.position + sample.size]), content(packet))
            }
        }
    }

    func testTimesThatNoPlayerCanFollowFail() throws {
        let first = Packet(.video, 3000, 3000, 3000, true, 10)
        let refused: [Packet] = [
            (.video, 3000, 3000, 3000, false, 10), (.video, 2999, 2999, 3000, false, 10), (.video, 5999, 6000, 3000, false, 10),
            (.video, 3000 + 1 << 31, 3000 + 1 << 31, 3000, false, 10), (.video, 6000 + 1 << 31, 6000, 3000, false, 10),
            (.video, .max, .max, 3000, false, 10), (.video, .max, .min, 3000, false, 10), (.video, 6000, 6000, .max, false, 10),
        ]
        for packet in refused {
            let file = try XCTUnwrap(makeFile())
            XCTAssertTrue(write(first, to: file))
            XCTAssertFalse(write(packet, to: file), "\(packet)")
            XCTAssertFalse(write((.video, 9000, 9000, 3000, false, 10), to: file))
            XCTAssertFalse(file.finish())
        }
    }

    func testATrackThatEndsBeforeTheStartFails() throws {
        let file = try XCTUnwrap(makeFile(hasAudio: true))
        XCTAssertTrue(write((.video, 0, 0, 3000, true, 10), to: file))
        XCTAssertTrue(write((.audio, -2112, -2112, 1024, true, 10), to: file))
        XCTAssertFalse(file.finish())
    }

    func testSoundWithoutItsTrackFails() throws {
        XCTAssertFalse(write((.audio, 0, 0, 1024, true, 10), to: try XCTUnwrap(makeFile())))
    }

    func testEmptyTracksAreLeftOut() throws {
        let tracks = try Boxes(export([(.video, 0, 0, 3000, true, 0), (.audio, 0, 0, 1024, true, 10)])).tracks
        XCTAssertEqual(tracks.map { $0.size("vmhd") }, [0])
    }

    func testFormatsOutsideTheContainerAreRefused() {
        func video(_ width: Int, _ height: Int, _ timescale: Int, _ configuration: Data = Self.videoConfiguration) -> Bool {
            VideoExportTrackFormat.h264(width: width, height: height, timescale: timescale, configuration: configuration) != nil
        }
        XCTAssertTrue(video(65535, 1, 90000))
        for (width, height, timescale) in [(65536, 1, 90000), (640, 0, 90000), (640, 360, 0)] { XCTAssertFalse(video(width, height, timescale)) }
        for configuration in [Data([0, 0, 0, 1, 0x67]), Data()] { XCTAssertFalse(video(640, 360, 90000, configuration)) }
        for (rate, channels, configuration) in [(0, 2, Data([0x12, 0x10])), (44100, 3, Data([0x12, 0x10])), (44100, 2, Data())] {
            XCTAssertNil(VideoExportTrackFormat.aac(sampleRate: rate, channels: channels, bitRate: 64000, configuration: configuration))
        }
    }

    func testReportedBytesAreWrittenAndNeverChange() throws {
        let file = try XCTUnwrap(makeFile())
        let url = URL(fileURLWithPath: path), start = Int(file.headerSize)
        let packets = (0 ..< 200).map { picture($0, decodedAt: $0, isKeyframe: $0 == 0, size: 5000 + $0) }
        var reported: [[UInt8]] = []
        file.onGrowth = { size in
            let bytes = (try? Data(contentsOf: url)) ?? Data()
            XCTAssertEqual(Int64(bytes.count), size)
            reported.append([UInt8](bytes.dropFirst(start)))
        }
        for packet in packets { XCTAssertTrue(write(packet, to: file)) }
        XCTAssertGreaterThan(reported.count, 5)
        XCTAssertTrue(file.finish())
        let media = [UInt8](try Data(contentsOf: url).dropFirst(start))
        XCTAssertEqual(media, packets.flatMap(content))
        XCTAssertEqual(reported.last?.count, media.count)
        for bytes in reported { XCTAssertTrue(media.starts(with: bytes)) }
        XCTAssertEqual(file.headerSize, 32 + Self.reserved + 16)
    }

    #if !os(Windows)
    func testAFailedWriteIsNeverReportedAsSuccess() throws {
        XCTAssertNil(makeFile(at: "/nowhere/export.mp4"))
        let full = try export(reorderedExport).count
        let previous = signal(SIGXFSZ, SIG_IGN)
        defer { signal(SIGXFSZ, previous) }
        for limit in [0, 40, 65583, 65584, 66000, full - 1, full] {
            XCTAssertEqual(try succeeds(underLimit: limit), limit == full, "\(limit) of \(full)")
        }
    }

    private func succeeds(underLimit limit: Int) throws -> Bool {
        var original = rlimit()
        #if canImport(Glibc)
        let resource = __rlimit_resource_t(RLIMIT_FSIZE.rawValue)
        #else
        let resource = RLIMIT_FSIZE
        #endif
        XCTAssertEqual(getrlimit(resource, &original), 0)
        var limited = original
        limited.rlim_cur = rlim_t(limit)
        XCTAssertEqual(setrlimit(resource, &limited), 0)
        defer { XCTAssertEqual(setrlimit(resource, &original), 0) }
        guard let file = makeFile(hasAudio: true) else { return false }
        return reorderedExport.allSatisfy { write($0, to: file) } && file.finish()
    }
    #endif

    #if os(Linux)
    func testOutputDescriptorSetsCloseOnExec() throws {
        try withExtendedLifetime(try XCTUnwrap(makeFile())) {
            let open = try FileManager.default.contentsOfDirectory(atPath: "/proc/self/fd").compactMap(Int32.init)
                .filter { (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/fd/\($0)")) == path }
            XCTAssertEqual(open.count, 1)
            XCTAssertNotEqual(fcntl(try XCTUnwrap(open.first), F_GETFD) & FD_CLOEXEC, 0)
        }
    }
    #endif

    func testTheLargestPacketsGetTheirOwnChunks() throws {
        var track = VideoExportTrack(format: try XCTUnwrap(.h264(width: 1, height: 1, timescale: 90000, configuration: Self.videoConfiguration)))
        for index in 0 ..< 3 {
            track.add(VideoExportTrack.Sample(decodeTime: Int64(index), displayDelay: 0, size: .max, position: Int64(index) * Int64(Int32.max), isKeyframe: true), duration: 1)
        }
        XCTAssertEqual(track.chunks.map(\.sampleCount), [1, 1, 1])
    }

    func testLargeFilesAndLongVideosUseWideFields() {
        let limit = Int64(UInt32.max) - 8
        XCTAssertEqual(VideoExportBoxes.mediaPrefix(byteCount: limit), [0, 0, 0, 8] + Array("free".utf8) + [255, 255, 255, 255] + Array("mdat".utf8))
        XCTAssertEqual(VideoExportBoxes.mediaPrefix(byteCount: limit + 1), [0, 0, 0, 1] + Array("mdat".utf8) + [0, 0, 0, 1, 0, 0, 0, 8])

        func boxes(position: Int64, duration: Int64) throws -> Boxes {
            var track = VideoExportTrack(format: try XCTUnwrap(.h264(width: 1, height: 1, timescale: 90000, configuration: Self.videoConfiguration)))
            track.add(VideoExportTrack.Sample(decodeTime: 0, displayDelay: 0, size: 5, position: position, isKeyframe: true), duration: duration)
            return Boxes(VideoExportBoxes.movie(tracks: [track]))
        }
        XCTAssertEqual(try boxes(position: Int64(UInt32.max), duration: 1).tracks[0].body("stco"), [0, 0, 0, 0, 0, 0, 0, 1, 255, 255, 255, 255])
        XCTAssertEqual(try boxes(position: Int64(UInt32.max) + 1, duration: 1).tracks[0].body("co64"), [0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0])
        XCTAssertEqual(try boxes(position: 0, duration: Int64(Int32.max)).tracks[0].size("mdhd"), 32)
        XCTAssertEqual(try boxes(position: 0, duration: Int64(Int32.max) + 1).tracks[0].size("mdhd"), 44)
    }
}

struct Boxes {
    private static let containers: Set<String> = ["trak", "mdia", "minf", "stbl", "edts"]
    let bytes: [UInt8]
    private(set) var entries: [(name: String, range: Range<Int>)] = []

    init(_ bytes: [UInt8], in range: Range<Int>? = nil) {
        self.bytes = bytes
        read(range ?? 0 ..< bytes.count, deep: range != nil)
    }

    private mutating func read(_ range: Range<Int>, deep: Bool) {
        var start = range.lowerBound
        while start + 8 <= range.upperBound {
            let size = number(start)
            guard size >= 8, start + size <= range.upperBound else { return }
            let name = String(decoding: bytes[start + 4 ..< start + 8], as: UTF8.self)
            entries.append((name, start + 8 ..< start + size))
            if deep, Self.containers.contains(name) { read(start + 8 ..< start + size, deep: true) }
            start += size
        }
    }

    var names: [String] { entries.map(\.name) }
    var tracks: [Boxes] {
        guard let movie = range("moov") else { return [] }
        return Boxes(bytes, in: movie).entries.filter { $0.name == "trak" }.map { Boxes(bytes, in: $0.range) }
    }

    func number(_ start: Int) -> Int { bytes[start ..< start + 4].reduce(0) { $0 << 8 | Int($1) } }
    func range(_ name: String) -> Range<Int>? { entries.first { $0.name == name }?.range }
    func size(_ name: String) -> Int { range(name).map { $0.count + 8 } ?? 0 }
    func body(_ name: String) -> [UInt8] { range(name).map { Array(bytes[$0]) } ?? [] }
    func table(_ name: String, width: Int, headerSize: Int = 8) -> [[Int]] {
        guard let range = range(name) else { return [] }
        return stride(from: range.lowerBound + headerSize, to: range.upperBound, by: width * 4).map { row in (0 ..< width).map { number(row + $0 * 4) } }
    }

    func samples() throws -> [(position: Int, size: Int, decoded: Int64, delay: Int64)] {
        let sizes = table("stsz", width: 1, headerSize: 12).map { $0[0] }
        let durations = table("stts", width: 2).flatMap { Array(repeating: Int64($0[1]), count: $0[0]) }
        let delays = table("ctts", width: 2).flatMap { Array(repeating: Int64($0[1]), count: $0[0]) }
        let offsets = table("stco", width: 1).map { $0[0] }
        let groups = table("stsc", width: 3)
        var samples: [(position: Int, size: Int, decoded: Int64, delay: Int64)] = []
        var decoded: Int64 = 0
        for (chunk, offset) in offsets.enumerated() {
            var position = offset
            for _ in 0 ..< (try XCTUnwrap(groups.last { $0[0] <= chunk + 1 }))[1] {
                let index = samples.count
                samples.append((position, sizes[index], decoded, delays.isEmpty ? 0 : delays[index]))
                position += sizes[index]
                decoded += durations[index]
            }
        }
        XCTAssertEqual(samples.count, sizes.count)
        return samples
    }
}
