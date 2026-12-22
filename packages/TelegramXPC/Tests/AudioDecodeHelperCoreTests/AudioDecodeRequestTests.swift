import AudioDecodeCore
import Foundation
import LoomAudioPayload
import XCTest

final class AudioDecodeRequestTests: XCTestCase {
    func testRequestsRoundTripAndEveryDeviationIsRefused() throws {
        let request = try XCTUnwrap(AudioDecodeRequest(Data([1, 2, 3]), fileExtension: "WAV"))
        XCTAssertEqual(request.payload, Data([3, 0x77, 0x61, 0x76, 1, 2, 3]))
        let decoded = try XCTUnwrap(AudioDecodeRequest(payload: (Data([9]) + request.payload).dropFirst()))
        XCTAssertEqual(decoded.data, Data([1, 2, 3]))
        XCTAssertEqual(decoded.fileExtension, "wav")
        func file(_ name: String, count: UInt8 = 3, _ body: [UInt8] = [1]) -> Data { Data([count]) + Data(name.utf8) + Data(body) }
        XCTAssertNotNil(AudioDecodeRequest(payload: file("wav")))
        let refused = [Data(), Data([0]), Data([3]), file("wav", []), file("wavwavwav", count: 9), file("WAV"), file("mp3"), file("wav", count: 255), Data([3, 0xff, 0xff, 0xff, 1])]
        for payload in refused { XCTAssertNil(AudioDecodeRequest(payload: payload)) }
        let largest = Data(count: LoomAudioLimits.plugin.maxFileBytes)
        XCTAssertNotNil(AudioDecodeRequest(largest, fileExtension: "caf").flatMap { AudioDecodeRequest(payload: $0.payload) })
        XCTAssertNil(AudioDecodeRequest(payload: file("wav", []) + largest + [0]))
        XCTAssertNil(AudioDecodeRequest(largest + [0], fileExtension: "wav"))
        XCTAssertNil(AudioDecodeRequest(Data(), fileExtension: "wav"))
    }
}
