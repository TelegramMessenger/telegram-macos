#if os(Linux)
import Foundation
import MediaDecodeXPC
import PlatformServices
@testable import TelegramStart
import XCTest

final class StartMoviesTests: XCTestCase {
    func testTheEncodersOfTheProgramNameThePictureAndTheSoundOfTheHelper() throws {
        let encoders = StartServices.filmEncoders()
        let frame = try XCTUnwrap(PlatformVideoFrame(width: 2, height: 2, planes: [1, 2, 3, 4, 128, 128]))
        let time = try XCTUnwrap(PlatformVideoTime(seconds: 0.5, timescale: 600))
        let sample = try XCTUnwrap(encoders.sample(frame, time) as? MediaEncodeSample)
        XCTAssertEqual(sample.presentationTime, 0.5, accuracy: 0.0001)
        XCTAssertEqual(sample.frame.width, 2)
    }
}
#endif
