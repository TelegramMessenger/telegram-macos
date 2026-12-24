#if os(Linux)
import AudioDecodeCore
import AudioDecodeHelperCore
import AudioDecodeXPC
import Foundation
import IsolatedProcess
import LoomAudioPayload
import PlatformServices
import XCTest

final class AudioDecodeProcessTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("audio-decode-" + UUID().uuidString, isDirectory: true)

    override func setUpWithError() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: directory) }

    private func client() -> AudioDecodeClient {
        let service = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: directory)).isolatedService(.audioDecode)
        return AudioDecodeClient { service }
    }

    func testTheProgramDecodesWAVAndAnswersAfterEveryRefusedFile() throws {
        XCTAssertThrowsError(try client().decodeSync(Fixtures.wav, fileExtension: "wav")) { XCTAssertEqual($0 as? IsolatedServiceError, .unavailable) }
        let program = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("AudioDecodeServiceRunner")
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent(IsolatedHelper.audioDecode.name), withDestinationURL: program)
        let client = client(), expected = try PortableAudioDecoder.decode(Fixtures.wav, fileExtension: "wav").encoded()
        XCTAssertEqual(try client.decodeSync(Fixtures.wav, fileExtension: "wav"), expected)
        let refused: [(Data, String, IsolatedFailureCode)] = [
            (Fixtures.wav.prefix(1000), "wav", .malformedInput),
            (Data([0, 0, 0, 0x18]) + Data("ftypM4A ".utf8) + Data(count: 200), "m4a", .unsupportedInput),
            (Data("caff".utf8) + Data([0, 1]) + Data(count: 64), "caf", .unsupportedInput),
            (Fixtures.wavHeader(dataBytes: 976_000) + Data(count: 976_000), "wav", .resourceLimit),
        ]
        for (data, ext, code) in refused {
            XCTAssertThrowsError(try client.decodeSync(data, fileExtension: ext)) { XCTAssertEqual($0 as? IsolatedServiceError, .rejected(code)) }
            XCTAssertEqual(try client.decodeSync(Fixtures.wav, fileExtension: "wav"), expected)
        }
    }

    func testTheProgramAnswersTheLargestFileInOneReply() throws {
        let program = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("AudioDecodeServiceRunner")
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent(IsolatedHelper.audioDecode.name), withDestinationURL: program)
        let frames = LoomAudioLimits.plugin.maxFileBytes - 44
        let largest = Fixtures.wavHeader(rate: 48000, bits: 8, dataBytes: UInt32(frames)) + Data(repeating: 0xc0, count: frames)
        let reply = try client().decodeSync(largest, fileExtension: "wav")
        XCTAssertEqual(try LoomAudioPayload.decode(reply, limits: .plugin), LoomAudioPayload(sampleRate: 48000, channels: 1, frames: frames, samples: [Float](repeating: 0.5, count: frames)))
    }
}
#endif
