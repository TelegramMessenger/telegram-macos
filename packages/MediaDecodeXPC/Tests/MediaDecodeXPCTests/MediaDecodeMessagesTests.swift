import MediaDecodeValidation
import PlatformServices
import XCTest
@testable import MediaDecodeXPC

final class MediaDecodeMessagesTests: XCTestCase {
    private let commands: [MediaDecodeCommand] = [
        .warmUp, .open(stream: 1, size: 2, audio: true, hardware: false, ignoreEditList: true), .read(stream: .max, released: [1, 2]),
        .open(stream: 1, size: 2, audio: false, hardware: true, ignoreEditList: false, editPixels: 1920 * 1080),
        .open(stream: 1, size: 2, audio: true, hardware: false, ignoreEditList: true, editPixels: .max),
        .open(stream: 1, size: 2, audio: true, hardware: false, ignoreEditList: false, editPixels: 1),
        .supply(stream: 3, offset: 4, bytes: Data([5])), .supply(stream: 3, offset: 0, bytes: nil), .supply(stream: 3, offset: 0, bytes: Data()),
        .seek(stream: 1, value: 0, timescale: 600, released: []), .release(stream: 1, frames: Array(1 ... 16)), .close(stream: 9),
        .firstFrame(stream: 1, size: MediaDecodeLimits.maximumInputBytes, width: 2048, height: 1), .timing(fragment: true), .metadata(fileExtension: "mp4"), .artwork,
        .encode(stream: 1, .pictures(.init(width: 1920, height: 1080, thousandthsOfFrameRate: 29_970, keyFrameInterval: 60, timescale: 90_000, bitRate: 6_000_000, isBT601: false, isFullRange: true))),
        .write(stream: 1, time: 3003, bytes: Data([1, 2])), .finish(stream: 7),
    ]

    func testCommandsRoundTripAndTruncatedOrPaddedOnesAreRefused() {
        for command in commands {
            XCTAssertEqual(MediaDecodeCommand(command.kind, command.data), command)
            XCTAssertNil(MediaDecodeCommand(command.kind, command.data + Data([0])))
            for length in 0 ..< min(command.data.count, 64) { XCTAssertNil(MediaDecodeCommand(command.kind, command.data.prefix(length))) }
        }
        XCTAssertEqual(Set(commands.map(\.kind)).count, MediaDecodeCommand.Kind.allCases.count)
    }

    func testCommandsOutsideTheirBoundsAreRefused() {
        func pictures(_ width: Int32, _ height: Int32, bitRate: Int32 = 1) -> MediaEncodeFormat {
            .pictures(.init(width: width, height: height, thousandthsOfFrameRate: 30_000, keyFrameInterval: 1, timescale: 1, bitRate: bitRate, isBT601: false, isFullRange: false))
        }
        let hostile: [MediaDecodeCommand] = [
            .open(stream: 0, size: 1, audio: false, hardware: false, ignoreEditList: false), .open(stream: 1, size: 0, audio: false, hardware: false, ignoreEditList: false),
            .open(stream: 1, size: MediaDecodeLimits.maximumInputBytes + 1, audio: false, hardware: false, ignoreEditList: false),
            .open(stream: 1, size: 2, audio: false, hardware: false, ignoreEditList: false, editPixels: -1),
            .read(stream: -1, released: []), .read(stream: 1, released: [0]), .read(stream: 1, released: Array(1 ... 17)),
            .supply(stream: 1, offset: -1, bytes: nil), .supply(stream: 1, offset: 0, bytes: Data(count: MediaDecodeNeed.maximumBytes + 1)),
            .seek(stream: 1, value: -1, timescale: 1, released: []), .seek(stream: 1, value: 0, timescale: 0, released: []),
            .firstFrame(stream: 1, size: 1, width: 0, height: 1), .firstFrame(stream: 1, size: 1, width: 1, height: 2049), .metadata(fileExtension: String(repeating: "a", count: 17)),
            .encode(stream: 1, pictures(65, 48)), .encode(stream: 1, pictures(64, 14)), .encode(stream: 1, pictures(3842, 16)), .encode(stream: 1, pictures(2162, 2162)), .encode(stream: 1, pictures(64, 48, bitRate: 0)),
            .encode(stream: 1, .sounds(.init(inputRate: 0, inputChannels: 1, rate: 48_000, channels: 1, bitRate: 1))), .encode(stream: 1, .sounds(.init(inputRate: 48_000, inputChannels: 3, rate: 48_000, channels: 1, bitRate: 1))),
            .write(stream: 1, time: -1, bytes: Data()), .write(stream: 1, time: 0, bytes: Data(count: MediaEncodeFormat.maximumBytes + 1)), .finish(stream: 0),
        ]
        for command in hostile { XCTAssertNil(MediaDecodeCommand(command.kind, command.data), "\(command)") }
    }

    func testPacketsOfAnEncoderRoundTripAndDamagedOnesAreRefused() {
        for packets in [[], [MediaEncodePacket(data: Data([1, 2, 3]), time: 90_000, isKeyFrame: true), MediaEncodePacket(data: Data([4]), time: 93_003)]] {
            let reply = MediaDecodeReply(packets: packets)
            XCTAssertEqual(MediaDecodeReply(reply.data)?.packets, packets)
            for kind in [MediaDecodeCommand.Kind.encode, .write, .finish] { XCTAssertTrue(reply.answers(kind, surfaces: 0)) }
            XCTAssertFalse(reply.answers(.read, surfaces: 0))
            XCTAssertNil(MediaDecodeReply(.encoded, bytes: reply.bytes + Data([0])).packets)
            XCTAssertNil(MediaDecodeReply(.encoded, bytes: reply.bytes.dropLast()).packets)
        }
    }

    func testRepliesRoundTripAndMalformedBytesAreRefused() {
        let reply = MediaDecodeReply(.audio, need: MediaDecodeNeed(offset: 7, count: 8), values: [1, 0], bytes: Data([1, 2]))
        let decoded = MediaDecodeReply(reply.data)
        XCTAssertEqual(decoded?.need, reply.need); XCTAssertEqual(decoded?.values, reply.values); XCTAssertEqual(decoded?.bytes, reply.bytes); XCTAssertEqual(decoded?.status, .audio)
        for length in 0 ..< reply.data.count { XCTAssertNil(MediaDecodeReply(reply.data.prefix(length))) }
        XCTAssertNil(MediaDecodeReply(reply.data + Data([0])))
        XCTAssertNil(MediaDecodeReply(Data([200]) + reply.data.dropFirst()))
        for hostile in [MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: -1, count: 1)), MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 0, count: 0)),
                        MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 0, count: MediaDecodeNeed.maximumBytes + 1)), MediaDecodeReply(.facts, values: Array(repeating: 0, count: 17)),
                        MediaDecodeReply(.audio, values: [1, 0], bytes: Data(count: MediaDecodeLimits.audioCapacity + 1)), MediaDecodeReply(.artwork, bytes: Data(count: MediaDecodeLimits.maximumArtworkBytes + 1)),
                        MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9), title: String(repeating: "a", count: MediaDecodeLimits.maximumMetadataStringBytes + 1)),
                        MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9), performer: String(repeating: "b", count: MediaDecodeLimits.maximumMetadataStringBytes + 1))] {
            XCTAssertNil(MediaDecodeReply(hostile.data))
        }
        let tagged = MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9), title: "\u{feff}Track Title", performer: "Artist Name")
        let decodedTagged = MediaDecodeReply(tagged.data)
        XCTAssertEqual(decodedTagged?.status, .facts)
        XCTAssertEqual(decodedTagged?.values, tagged.values)
        XCTAssertEqual(decodedTagged?.title, tagged.title)
        XCTAssertEqual(decodedTagged?.performer, tagged.performer)
        for length in 0 ..< tagged.data.count { XCTAssertNil(MediaDecodeReply(tagged.data.prefix(length))) }
        XCTAssertNil(MediaDecodeReply(tagged.data + Data([0])))
        var invalidTitle = IsolatedWriter()
        invalidTitle.put(MediaDecodeReply.Status.facts.rawValue)
        invalidTitle.put(false)
        invalidTitle.put([Int64]()) { $0.put($1) }
        invalidTitle.put(Array(repeating: Int64(0), count: 9)) { $0.put($1) }
        invalidTitle.put(Data())
        invalidTitle.put(true)
        invalidTitle.put(Data([0xff, 0xfe]))
        invalidTitle.put(false)
        XCTAssertNil(MediaDecodeReply(invalidTitle.data))
    }

    func testEachOperationAcceptsOnlyItsOwnAnswers() {
        let info = Array(repeating: Int64(0), count: MediaDecodeReply.infoWords), frame = Array(repeating: Int64(0), count: MediaDecodeReply.frameWords), need = MediaDecodeNeed(offset: 0, count: 1)
        let accepted: [(MediaDecodeCommand.Kind, MediaDecodeReply, Int)] = [
            (.open, MediaDecodeReply(.opened, info: Array(info.prefix(16))), 0),
            (.warmUp, MediaDecodeReply(.done), 0), (.open, MediaDecodeReply(.opened, info: info), 0), (.open, MediaDecodeReply(.opened, info: info, values: frame), 1),
            (.open, MediaDecodeReply(.opened, info: info, values: [1, 0], bytes: Data([1])), 0), (.read, MediaDecodeReply(.frame, values: frame), 1), (.supply, MediaDecodeReply(.waiting, need: need), 0),
            (.read, MediaDecodeReply(.audio, need: need, values: [1, 0], bytes: Data([1])), 0), (.seek, MediaDecodeReply(.sought), 0), (.firstFrame, MediaDecodeReply(.picture, values: [0, 0, 0]), 1),
            (.timing, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 7)), 0), (.metadata, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9)), 0),
            (.read, MediaDecodeReply(.busy), 0), (.read, MediaDecodeReply(.busy, values: [1]), 0),
            (.metadata, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9), title: "Title", performer: "Artist"), 0), (.artwork, MediaDecodeReply(.artwork, bytes: Data(count: MediaDecodeLimits.audioCapacity + 1)), 0),
        ]
        for (kind, reply, surfaces) in accepted {
            XCTAssertTrue(reply.answers(kind, surfaces: surfaces), "\(kind) \(reply)")
            XCTAssertFalse(reply.answers(kind, surfaces: 1 - surfaces), "\(kind) \(reply)")
        }
        let oversized = String(repeating: "x", count: MediaDecodeLimits.maximumMetadataStringBytes + 1)
        let refused: [(MediaDecodeCommand.Kind, MediaDecodeReply, Int)] = [
            (.warmUp, MediaDecodeReply(.rejected), 0), (.open, MediaDecodeReply(.frame, values: frame), 1), (.open, MediaDecodeReply(.opened, info: [1]), 0), (.open, MediaDecodeReply(.unknownStream), 0),
            (.open, MediaDecodeReply(.opened, info: info, values: [1]), 0), (.read, MediaDecodeReply(.opened, info: info), 0), (.read, MediaDecodeReply(.waiting), 0), (.read, MediaDecodeReply(.ended, need: need), 0),
            (.read, MediaDecodeReply(.audio, values: [1, 0]), 0), (.read, MediaDecodeReply(.frame, values: frame, bytes: Data([1])), 1), (.supply, MediaDecodeReply(.done), 0),
            (.seek, MediaDecodeReply(.ended), 0), (.firstFrame, MediaDecodeReply(.frame, values: frame), 1), (.timing, MediaDecodeReply(.facts, values: frame), 0), (.close, MediaDecodeReply(.busy), 0),
            (.timing, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 7), title: "Title"), 0),
            (.timing, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 7), performer: "Artist"), 0),
            (.metadata, MediaDecodeReply(.rejected, title: "Title"), 0),
            (.metadata, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9), title: oversized), 0),
            (.metadata, MediaDecodeReply(.facts, values: Array(repeating: 0, count: 9), performer: oversized), 0),
            (.warmUp, MediaDecodeReply(.done, title: "Title"), 0), (.artwork, MediaDecodeReply(.artwork), 0), (.artwork, MediaDecodeReply(.facts, values: [1]), 0), (.metadata, MediaDecodeReply(.artwork, bytes: Data([1])), 0),
            (.read, MediaDecodeReply(.frame, values: frame, performer: "Artist"), 1), (.read, MediaDecodeReply(.busy, values: [2]), 0),
        ]
        for (kind, reply, surfaces) in refused { XCTAssertFalse(reply.answers(kind, surfaces: surfaces), "\(kind) \(reply)") }
    }

    func testRequestsOfTheOtherSystemsKeepTheirBounds() {
        func accepts(_ command: MediaDecodeCommand) -> Bool { MediaDecodePortableCommand(command.kind, command.data) != nil }
        let end = MediaDecodeLimits.maximumInputBytes
        for command in commands where !command.kind.takesFile { XCTAssertTrue(accepts(command), "\(command)") }
        for command in [MediaDecodeCommand.timing(fragment: true), .metadata(fileExtension: "mp4"), .artwork, .seek(stream: 1, value: .max, timescale: 1, released: []),
                        .supply(stream: 1, offset: end, bytes: Data([0]))] { XCTAssertFalse(accepts(command), "\(command)") }
        for (stream, size, isAccepted) in [(1, 1, true), (1, end, true), (0, 1, false), (1, 0, false), (1, end + 1, false)] as [(Int64, Int64, Bool)] {
            let probe = MediaDecodePortableCommand.probe(stream: stream, size: size, .timing(fragment: false))
            XCTAssertEqual(MediaDecodePortableCommand(probe.kind, probe.data) != nil, isAccepted)
        }
        for (offset, count, fits) in [(4, 2, true), (4, 3, false), (.max, 1, false), (0, .max, false), (0, 0, false)] as [(Int64, Int, Bool)] {
            XCTAssertEqual(MediaDecodeNeed(offset: offset, count: count).fits(6), fits)
        }
    }

    func testProbeWireFormatOnlyExtendsFragmentTiming() throws {
        let original = Data([0, 0, 0, 0, 0, 0, 0, 7, 0, 0, 0, 0, 0, 0, 1, 2])
        let fragment = original + Data([1])
        XCTAssertEqual(MediaDecodePortableCommand.probe(stream: 7, size: 258, .metadata(fileExtension: "mp3")).data, original)
        XCTAssertEqual(MediaDecodePortableCommand.probe(stream: 7, size: 258, .artwork).data, original)
        XCTAssertEqual(MediaDecodePortableCommand.probe(stream: 7, size: 258, .timing(fragment: false)).data, original)
        XCTAssertEqual(MediaDecodePortableCommand.probe(stream: 7, size: 258, .timing(fragment: true)).data, fragment)
        XCTAssertEqual(try XCTUnwrap(MediaDecodePortableCommand(.metadata, original)).data, original)
        XCTAssertEqual(try XCTUnwrap(MediaDecodePortableCommand(.timing, original)).data, original)
        XCTAssertEqual(try XCTUnwrap(MediaDecodePortableCommand(.timing, fragment)).data, fragment)
        XCTAssertNil(MediaDecodePortableCommand(.metadata, fragment))
        for extra in [Data([0]), Data([2]), Data([1, 0])] {
            XCTAssertNil(MediaDecodePortableCommand(.timing, original + extra))
            XCTAssertNil(MediaDecodePortableCommand(.metadata, original + extra))
        }
    }

    #if !canImport(MacVideoPixels)
    func testPicturesTravelBehindTheirReply() throws {
        let frame = MediaDecodeReply(.frame, values: Array(repeating: 1, count: MediaDecodeReply.frameWords))
        for (format, count) in [(.videoRange, 17), (.fullRange, 17), (.videoRangeAlpha, 26), (.bgra, 36)] as [(MediaPlaneBuffer.Format, Int)] {
            let surface = try XCTUnwrap(MediaPlaneBuffer(format: format, width: 3, height: 3, bytes: (0 ..< count).map(UInt8.init)))
            let message = MediaDecodeFrames.message(frame, surface), read = try XCTUnwrap(MediaDecodeFrames(message))
            XCTAssertEqual(read.surface?.bytes, surface.bytes)
            XCTAssertEqual(read.surface?.format, format)
            XCTAssertTrue(read.answers(.read, surfaces: 1))
            XCTAssertFalse(read.answers(.open, surfaces: 1))
            for length in 0 ..< message.data.count { XCTAssertNil(MediaDecodeFrames(IsolatedMessage(message.data.prefix(length)))?.surface) }
        }
        func picture(_ width: UInt32, _ height: UInt32, _ count: Int) -> MediaDecodeFrames? {
            var writer = IsolatedWriter()
            for value in [MediaPlaneBuffer.Format.videoRange.rawValue, width, height] { writer.put(value) }
            writer.put(Data(count: count))
            return MediaDecodeFrames(IsolatedInlineBulk.message(head: frame.data, bulk: writer.data))
        }
        XCTAssertNotNil(picture(3, 3, 17))
        for (width, height, count) in [(3, 3, 16), (3, 3, 18), (0, 3, 0), (.max, .max, 17), (8193, 1, 16387)] as [(UInt32, UInt32, Int)] { XCTAssertNil(picture(width, height, count)) }
    }

    func testTheAppRefusesAHelperThatSendsAWrongPicture() throws {
        let frame = MediaDecodeReply(.frame, values: Array(repeating: 1, count: MediaDecodeReply.frameWords)), read = MediaDecodeCommand.read(stream: 1, released: [])
        func answer(_ message: IsolatedMessage) -> Result<Data, Error> {
            let helpers = HeadlessIsolatedHelpers()
            helpers.handle(IsolatedHelper.mediaDecode.name) { $1(.uncheckedMessage(message)) }
            let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.mediaDecode)
            return Result { try service.submitAndWait(read.kind.id, payload: read.data, timeout: 10) }
        }
        func picture(_ format: UInt32 = MediaPlaneBuffer.Format.videoRange.rawValue, width: UInt32 = 3, height: UInt32 = 3, length: UInt32 = 17, count: Int = 17) -> IsolatedMessage {
            IsolatedInlineBulk.message(head: frame.data, bulkCount: 16 + count) { writer in
                for value in [format, width, height, length] { writer.put(value) }
                for _ in 0 ..< count { writer.put(UInt8(7)) }
            }
        }
        XCTAssertEqual(try answer(picture()).get(), picture().data)
        let side = UInt32(MediaDecodeLimits.maximumSide)
        for wrong in [picture(1), picture(width: 4), picture(height: 4), picture(length: 16), picture(length: 18), picture(count: 16), picture(count: 18), picture(length: .max),
                      picture(width: 0, length: 0, count: 0), picture(width: side + 1, height: 1), picture(width: .max, height: .max), MediaDecodeFrames.message(frame)] {
            XCTAssertThrowsError(try answer(wrong).get()) { XCTAssertEqual($0 as? IsolatedServiceError, .invalidReply) }
        }
    }

    func testProbesAreAnsweredInParts() throws {
        func answers(_ kind: MediaDecodeCommand.Kind, _ reply: MediaDecodeReply) throws -> Bool {
            try XCTUnwrap(MediaDecodeFrames(MediaDecodeFrames.message(reply))).answers(kind, surfaces: 0)
        }
        let waiting = MediaDecodeReply(.waiting, need: MediaDecodeNeed(offset: 0, count: 1))
        for kind in [MediaDecodeCommand.Kind.timing, .metadata] {
            XCTAssertTrue(try answers(kind, waiting))
            XCTAssertTrue(try answers(kind, MediaDecodeReply(.busy)))
            XCTAssertFalse(try answers(kind, MediaDecodeReply(.done)))
        }
        for (count, isAccepted) in [(7, true), (9, true), (8, false)] {
            XCTAssertEqual(try answers(.supply, MediaDecodeReply(.facts, values: Array(repeating: 0, count: count))), isAccepted)
        }
    }
    #endif
}
