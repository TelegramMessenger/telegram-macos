import Foundation
import XCTest
@testable import PlatformServices

final class PlatformCallSoundTests: XCTestCase {
    func testWithoutAProviderNoCallIsHeardAndTheMicrophoneIsNotAskedFor() {
        let sound = Platform.headless().callSound
        XCTAssertFalse(sound.isSupported)
        XCTAssertThrowsError(try sound.makeTap(queue: DispatchQueue(label: "call"), includesMicrophone: { XCTFail("asked"); return true }, handler: { _ in XCTFail("heard") })) {
            XCTAssertEqual($0 as? PlatformCallSoundError, .unsupported)
        }
    }

    func testAStreamCountsWholeFramesOnly() {
        let samples: [Float] = [1, 2, 3, 4, 5]
        XCTAssertEqual([1, 2, 5, 6, 0, -1].map { PlatformCallStream(samples: samples, channels: $0, isRemote: true).frameCount }, [5, 2, 1, 0, 0, 0])
        XCTAssertEqual(PlatformCallStream(samples: [], channels: 2, isRemote: false).frameCount, 0)
    }

    func testAnErrorNamesTheStepAndItsNumber() {
        XCTAssertEqual(String(describing: PlatformCallSoundError.coreAudio("create the process tap", -50)), "coreAudio(\"create the process tap\", -50)")
    }
}
