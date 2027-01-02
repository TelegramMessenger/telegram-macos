import AudioDecodeCore
import AudioDecodeHelperCore
@testable import AudioDecodeServer
import AudioDecodeXPC
import PlatformServices
import XCTest

final class AudioDecodeXPCTests: XCTestCase {
    private func client(on helpers: HeadlessIsolatedHelpers = HeadlessIsolatedHelpers(), _ handler: HeadlessIsolatedHelpers.Handler?) -> AudioDecodeClient {
        helpers.handle(IsolatedHelper.audioDecode.name, handler)
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.audioDecode)
        return AudioDecodeClient { service }
    }

    private func answer(_ request: IsolatedHelperRequest, _ reply: @escaping (HeadlessIsolatedHelpers.Answer) -> Void) {
        switch AudioDecodeService.answer(request.payload) {
        case let .success(payload): reply(.reply(payload))
        case let .failure(code): reply(.failure(code))
        }
    }

    private func assertFailure(_ client: AudioDecodeClient, _ data: Data = Fixtures.wav, _ ext: String = "wav", timeout: TimeInterval = 5,
                               is expected: IsolatedServiceError, line: UInt = #line) {
        XCTAssertThrowsError(try client.decodeSync(data, fileExtension: ext, timeout: timeout), line: line) { XCTAssertEqual($0 as? IsolatedServiceError, expected, line: line) }
    }

    private func replyFrame(_ payload: Data) -> HeadlessIsolatedHelpers.Answer {
        let fields: [(UInt64, Int)] = [(UInt64(32 + payload.count), 4), (0x5447_4953, 4), (1, 2), (4, 1), (0, 1), (1, 8), (1, 8), (1, 4), (0, 4)]
        let header = fields.flatMap { value, count in (0 ..< count).reversed().map { UInt8(truncatingIfNeeded: value >> UInt64($0 * 8)) } }
        return .bytes(Data(header) + payload)
    }

    func testRealFilesRoundTripAndBadFilesAreRejected() throws {
        let helpers = HeadlessIsolatedHelpers(), client = client(on: helpers, answer)
        var files = [(Fixtures.wav, "WAV")]
        #if os(macOS)
        files += [(Fixtures.m4a, "m4a"), (Fixtures.alac, "caf")]
        #else
        files += [(CompressedFiles.aacStereoM4A, "m4a"), (CompressedFiles.monoADTS, "aac"), (CompressedFiles.pcmMonoCAF, "caf"), (CompressedFiles.alacStereoCAF, "CAF")]
        #endif
        for (data, ext) in files {
            XCTAssertEqual(try client.decodeSync(data, fileExtension: ext), try PortableAudioDecoder.decode(data, fileExtension: ext))
        }
        assertFailure(client, Fixtures.wav, "caf", is: .rejected(.unsupportedInput))
        assertFailure(client, Data([0, 0, 0, 0x18]) + Data("ftypM4A ".utf8) + Data(repeating: 0x41, count: 200), "m4a", is: .rejected(.malformedInput))
        assertFailure(client, Fixtures.wavHeader(dataBytes: 976_000) + Data(count: 976_000), is: .rejected(.resourceLimit))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.audioDecode.name), 1)
        assertFailure(client, Fixtures.wav, "mp3", is: .invalidRequest)
        assertFailure(client, Data(count: AudioDecodeRequest.maximumFileBytes + 1), is: .invalidRequest)
        XCTAssertEqual(helpers.receivedPayloads(of: IsolatedHelper.audioDecode.name).count, files.count + 3)
    }

    func testRepliesOfACompromisedHelperAreRefused() throws {
        let valid = SoundBytes.payload(rate: 48000, [Float](repeating: 0.1, count: 10))
        var nan = valid
        nan.replaceSubrange(16..<20, with: Data(bytes: [Float.nan.bitPattern], count: 4))
        let long = SoundBytes.payload(rate: 8000, [Float](repeating: 0, count: 8000 * 61))
        var replies = [Data([1, 2, 3]), nan, long, valid + [0], valid.dropLast(), Data()]
        for (offset, byte) in [(0, 0), (4, 2), (6, 0), (6, 2), (6, 3), (7, 1), (9, 0), (10, 1), (12, 0), (12, 9), (12, 11), (15, 255)] as [(Int, UInt8)] {
            var reply = valid
            reply[offset] = byte
            replies.append(reply)
        }
        for reply in replies { assertFailure(client { [self] in $1(replyFrame(reply)) }, is: .invalidReply) }
        XCTAssertEqual(try client { [self] in $1(replyFrame(valid)) }.decodeSync(Fixtures.wav, fileExtension: "wav"), valid)
    }

    func testAStallAndACrashFailOnceAndTheNextRequestSucceeds() throws {
        let helpers = HeadlessIsolatedHelpers(honorsCancellation: false), client = client(on: helpers) { _, _ in }
        assertFailure(client, timeout: 0.2, is: .deadlineExceeded)
        helpers.handle(IsolatedHelper.audioDecode.name) { $1(.crash) }
        assertFailure(client, is: .connectionLost)
        helpers.handle(IsolatedHelper.audioDecode.name, answer)
        XCTAssertNoThrow(try client.decodeSync(Fixtures.wav, fileExtension: "wav"))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.audioDecode.name), 3)
        assertFailure(self.client(nil), is: .unavailable)
    }
}
