#if os(Linux) || os(Windows)
import AudioDecodeCore
import AudioDecodeHelperCore
import AudioDecodeXPC
import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import IsolatedServiceProbes
import LoomAudioPayload
import PlatformServices
import XCTest

final class AudioDecodeProcessTests: XCTestCase {
    private static let programs = Result { try IsolatedHelperFolder.make([IsolatedHelper.audioDecode.name: IsolatedHelper.audioDecode.name]) }

    override class func tearDown() {
        if case let .success(folder) = programs { IsolatedHelperFolder.remove(folder) }
    }

    private func client(in folder: URL) -> AudioDecodeClient {
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: folder)).isolatedService(.audioDecode)
        return AudioDecodeClient { service }
    }

    func testAMissingProgramIsUnavailable() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("audio-decode-" + UUID().uuidString, isDirectory: true)
        XCTAssertThrowsError(try client(in: folder).decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? IsolatedServiceError, .unavailable) }
    }

    func testTheProgramDecodesWAVAndAnswersAfterEveryRefusedFile() throws {
        let client = client(in: try Self.programs.get()), expected = try PortableAudioDecoder.decode(Fixtures.wav, fileExtension: "wav").encoded()
        XCTAssertEqual(try client.decodeSync(Fixtures.wav, fileExtension: "wav"), expected)
        let refused: [(Data, String, IsolatedFailureCode)] = [
            (Fixtures.wav.prefix(1000), "wav", .malformedInput),
            (Data([0, 0, 0, 0x18]) + Data("ftypM4A ".utf8) + Data(count: 200), "m4a", .malformedInput),
            (Data("caff".utf8) + Data([0, 1]) + Data(count: 64), "caf", .malformedInput),
            (Fixtures.wavHeader(dataBytes: 976_000) + Data(count: 976_000), "wav", .resourceLimit),
        ]
        for (data, ext, code) in refused {
            XCTAssertThrowsError(try client.decodeSync(data, fileExtension: ext)) { XCTAssertEqual($0 as? IsolatedServiceError, .rejected(code)) }
            XCTAssertEqual(try client.decodeSync(Fixtures.wav, fileExtension: "wav"), expected)
        }
    }

    func testTheProgramDecodesEveryFormatLikeLoomAndRefusesBrokenFiles() throws {
        let client = client(in: try Self.programs.get())
        let sounds: [(Data, String)] = [
            (CompressedFiles.aacStereoM4A, "m4a"), (CompressedFiles.alacMonoM4A, "M4A"), (CompressedFiles.monoADTS, "aac"),
            (CompressedFiles.pcmMonoCAF, "caf"), (CompressedFiles.alacStereoCAF, "caf"),
        ]
        for (data, ext) in sounds {
            XCTAssertEqual(try client.decodeSync(data, fileExtension: ext), try LoomAudioPayload.decodeFile(data, limits: .plugin).encoded(), ext)
            let refused: [(Data, String, IsolatedFailureCode)] = [
                (data.prefix(data.count / 2), ext, .malformedInput), (data.dropLast(), ext, .malformedInput),
                (data, ext == "caf" ? "m4a" : "caf", .unsupportedInput), (data, "wav", .unsupportedInput),
            ]
            for (broken, brokenExt, code) in refused {
                XCTAssertThrowsError(try client.decodeSync(broken, fileExtension: brokenExt), ext) { XCTAssertEqual($0 as? IsolatedServiceError, .rejected(code), ext) }
                XCTAssertEqual(try client.decodeSync(data, fileExtension: ext), try LoomAudioPayload.decodeFile(data, limits: .plugin).encoded(), ext)
            }
        }
        let long: [(Data, String)] = [
            (CompressedFiles.patched(CompressedFiles.aacStereoM4A, "stts", at: 16, [0x0f, 0xff, 0xff, 0xff]), "m4a"),
            (CompressedFiles.patched(CompressedFiles.alacStereoCAF, "pakt", at: 24, [0xff, 0xff, 0xff, 0xff]), "caf"),
            (CompressedFiles.longStream, "aac"),
        ]
        for (data, ext) in long {
            XCTAssertThrowsError(try client.decodeSync(data, fileExtension: ext), ext) { XCTAssertEqual($0 as? IsolatedServiceError, .rejected(.resourceLimit), ext) }
            XCTAssertNoThrow(try client.decodeSync(CompressedFiles.monoADTS, fileExtension: "aac"))
        }
    }

    func testTheProgramAnswersTheLargestFileInOneReply() throws {
        let frames = LoomAudioLimits.plugin.maxFileBytes - 44
        let largest = Fixtures.wavHeader(rate: 48000, bits: 8, dataBytes: UInt32(frames)) + Data(repeating: 0xc0, count: frames)
        let reply = try client(in: try Self.programs.get()).decodeSync(largest, fileExtension: "wav")
        XCTAssertEqual(try LoomAudioPayload.decode(reply, limits: .plugin), LoomAudioPayload(sampleRate: 48000, channels: 1, frames: frames, samples: [Float](repeating: 0.5, count: frames)))
    }

    func testAProgramThatDiesIsStartedAgain() throws {
        let client = client(in: try Self.programs.get()), name = IsolatedHelper.audioDecode.name
        let expected = try client.decodeSync(Fixtures.wav, fileExtension: "wav")
        for _ in 0 ..< 3 {
            XCTAssertEqual(isolated_probe_end_helper(name), 1)
            let replies = (0 ..< 2).map { _ in Result { try client.decodeSync(Fixtures.wav, fileExtension: "wav") } }
            if case let .failure(error) = replies[0] { XCTAssertEqual(error as? IsolatedServiceError, .connectionLost) }
            XCTAssertEqual(try replies[1].get(), expected)
        }
    }
}
#endif
