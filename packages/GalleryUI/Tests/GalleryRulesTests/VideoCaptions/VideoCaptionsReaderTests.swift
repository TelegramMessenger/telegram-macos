import Foundation
import HLSPlayback
import SwiftSignalKit
import XCTest
@testable import GalleryRules

private final class AudioStream: VideoCaptionAudioStream {
    private var frames: [VideoCaptionAudioFrame]
    private(set) var seeks: [Double] = []
    private(set) var closed = false

    init(_ frames: [VideoCaptionAudioFrame]) {
        self.frames = frames
    }

    func seek(toSeconds seconds: Double, preferredTimescale: Int32, completion: @escaping (Bool) -> Void) {
        seeks.append(seconds)
        completion(true)
    }

    func readAudio(completion: @escaping (VideoCaptionAudioFrame?) -> Void) {
        completion(frames.isEmpty ? nil : frames.removeFirst())
    }

    func close() { closed = true }
}

final class VideoCaptionsReaderTests: XCTestCase {
    private func frame(at seconds: Double, count: Int = 1600, value: Int16 = 8192) -> VideoCaptionAudioFrame {
        var data = Data()
        for _ in 0 ..< count { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        return VideoCaptionAudioFrame(data: data, channels: 1, sampleCount: count, sampleRate: 16000, seconds: seconds)
    }

    private func file(_ bytes: Data, isLocal: Bool = true, fetched: @escaping (Range<Int64>) -> Void = { _ in }) -> VideoCaptionAudioFile {
        VideoCaptionAudioFile(size: Int64(bytes.count), isLocal: .single(isLocal), data: { range in
            .single(bytes.subdata(in: Int(range.lowerBound) ..< Int(range.upperBound)))
        }, fetch: { range in
            fetched(range)
            return .complete()
        })
    }

    private func samples(_ reader: VideoCaptionsReader, _ range: Range<Double>) -> [Float]? {
        let done = expectation(description: "samples")
        var result: [Float]?
        let disposable = reader.samples(range: range).start(next: { result = $0; done.fulfill() })
        wait(for: [done], timeout: 5)
        disposable.dispose()
        return result
    }

    private func playlist(_ ranges: [Range<Int64>]) throws -> HLSMediaPlaylist {
        let segments = ranges.map { "#EXTINF:1.0,\n#EXT-X-BYTERANGE:\($0.count)@\($0.lowerBound)\nmtproto:1\n" }
        return try HLSMediaPlaylist.parse("#EXTM3U\n#EXT-X-MAP:URI=\"mtproto:1\",BYTERANGE=\"2@0\"\n" + segments.joined() + "#EXT-X-ENDLIST\n")
    }

    func testLocalFileSeeksBeforeTheRangeAndPlacesFrames() throws {
        let stream = AudioStream([frame(at: 1.9), frame(at: 2.0), frame(at: 2.4)])
        var opened: [Int64] = []
        let reader = VideoCaptionsReader(file: file(Data(1 ... 9)), hls: nil) { size, read, completion in
            opened.append(size)
            XCTAssertEqual(read(2 ..< 4), Data([3, 4]))
            XCTAssertNil(read(0 ..< 10))
            XCTAssertNil(read(-1 ..< 2))
            XCTAssertNil(read(3 ..< 3))
            completion(stream)
        }
        let result = try XCTUnwrap(samples(reader, 2 ..< 2.5))
        XCTAssertEqual(opened, [9])
        XCTAssertEqual(stream.seeks.count, 1)
        XCTAssertEqual(stream.seeks[0], 1.8, accuracy: 1e-9)
        XCTAssertTrue(stream.closed)
        XCTAssertEqual(result.count, 8000)
        XCTAssertEqual(result[0], 0.25)
        XCTAssertEqual(result[1599], 0.25)
        XCTAssertEqual(result[1600], 0)
        XCTAssertEqual(result[6400], 0.25)
    }

    func testSegmentsAreReadWithTheirHeaderAndOnlyWhereNeeded() throws {
        let bytes = Data(0 ..< 20)
        var parts: [Data] = []
        var playlistLoads = 0
        let list = try playlist([2 ..< 5, 5 ..< 9, 9 ..< 14, 14 ..< 20])
        let hls = VideoCaptionsReader.HLS(file: file(bytes), playlistSize: 100, playlist: Signal { subscriber in
            playlistLoads += 1
            subscriber.putNext(list)
            return EmptyDisposable
        })
        let reader = VideoCaptionsReader(file: file(bytes, isLocal: false), hls: hls) { size, read, completion in
            let part = read(0 ..< size) ?? Data()
            parts.append(part)
            completion(AudioStream([self.frame(at: Double(part[2] < 5 ? 0 : part[2] < 9 ? 1 : 2), count: 16000)]))
        }
        let result = try XCTUnwrap(samples(reader, 0.5 ..< 1.5))
        XCTAssertEqual(parts, [Data([0, 1, 2, 3, 4]), Data([0, 1, 5, 6, 7, 8])])
        XCTAssertEqual(result.count, 16000)
        XCTAssertEqual(Set(result), [0.25])
        XCTAssertNotNil(samples(reader, 1.2 ..< 1.4))
        XCTAssertEqual(playlistLoads, 1)
    }

    func testRejectedAndOversizedPlaylistsGiveNothing() throws {
        let bytes = Data(0 ..< 20)
        var loads = 0
        func reader(size: Int64?, playlist: HLSMediaPlaylist?) -> VideoCaptionsReader {
            VideoCaptionsReader(file: file(bytes, isLocal: false), hls: .init(file: file(bytes), playlistSize: size, playlist: Signal { subscriber in
                loads += 1
                subscriber.putNext(playlist)
                return EmptyDisposable
            })) { _, _, completion in
                XCTFail("nothing to decode")
                completion(nil)
            }
        }
        for size in [nil, 0, 2_097_153] as [Int64?] {
            XCTAssertNil(samples(reader(size: size, playlist: try playlist([2 ..< 5])), 0 ..< 1))
        }
        XCTAssertEqual(loads, 0)
        XCTAssertNil(samples(reader(size: 2_097_152, playlist: nil), 0 ..< 1))
        XCTAssertNil(samples(reader(size: 100, playlist: try playlist([2 ..< 21])), 0 ..< 1))
        XCTAssertEqual(loads, 2)
    }

    func testMissingBytesAreFetchedOnceTheyAreNotOnDisk() throws {
        let arrived = ValuePromise<Data>(Data(), ignoreRepeated: false)
        var fetched: [Range<Int64>] = []
        let file = VideoCaptionAudioFile(size: 4, isLocal: .single(true), data: { _ in arrived.get() }, fetch: { range in
            fetched.append(range)
            arrived.set(Data([7, 8]))
            return .complete()
        })
        let reader = VideoCaptionsReader(file: file, hls: nil) { _, read, completion in
            XCTAssertEqual(read(1 ..< 3), Data([7, 8]))
            completion(AudioStream([self.frame(at: 0)]))
        }
        XCTAssertNotNil(samples(reader, 0 ..< 1))
        XCTAssertEqual(fetched, [1 ..< 3])
    }

    func testCancellingStopsAWaitingReadAndFreesTheQueue() {
        let opened = expectation(description: "opened")
        var pending: ((VideoCaptionAudioStream?) -> Void)?
        var isFirst = true
        let reader = VideoCaptionsReader(file: file(Data(0 ..< 4)), hls: nil) { _, _, completion in
            guard isFirst else { completion(AudioStream([self.frame(at: 0)])); return }
            isFirst = false
            pending = completion
            opened.fulfill()
        }
        let disposable = reader.samples(range: 0 ..< 1).start(next: { _ in XCTFail("cancelled") })
        wait(for: [opened], timeout: 5)
        disposable.dispose()
        XCTAssertNotNil(samples(reader, 0 ..< 1))
        withExtendedLifetime(pending) {}
    }
}
