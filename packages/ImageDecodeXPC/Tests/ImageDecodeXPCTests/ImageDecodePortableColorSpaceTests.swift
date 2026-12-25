#if !canImport(CoreGraphics)
import Foundation
import PlatformServices
import XCTest
@testable import ImageDecodeTransport

final class ImageDecodePortableColorSpaceTests: XCTestCase {
    func testOnlyTheTwoPortableProfilesAreAccepted() throws {
        let srgb = try XCTUnwrap(PlatformColorSpace.sRGB.portableProfile)
        let displayP3 = try XCTUnwrap(PlatformColorSpace.displayP3.portableProfile)
        XCTAssertTrue(ImageDecodeLimits.acceptsProfile(srgb))
        XCTAssertTrue(ImageDecodeLimits.acceptsProfile(displayP3))
        XCTAssertNotNil(ImageDecodeColorSpace(iccData: srgb))
        XCTAssertNotNil(ImageDecodeColorSpace(iccData: displayP3))
        var changedSRGB = srgb, changedP3 = displayP3
        changedSRGB[changedSRGB.startIndex + changedSRGB.count / 2] ^= 1
        changedP3[changedP3.startIndex + changedP3.count / 2] ^= 1
        for profile in [Data(), Data([1, 2, 3]), Data(repeating: 7, count: 128), changedSRGB, changedP3] {
            XCTAssertFalse(ImageDecodeLimits.acceptsProfile(profile))
            XCTAssertNil(ImageDecodeColorSpace(iccData: profile))
        }
    }

    func testProfilesMapToPortablePlatformSpaces() throws {
        let displayP3 = try XCTUnwrap(PlatformColorSpace.displayP3.portableProfile)
        let srgb = try XCTUnwrap(PlatformColorSpace.sRGB.portableProfile)
        XCTAssertEqual(ImageDecodeColorSpace.displayP3.profile, displayP3)
        XCTAssertEqual(ImageDecodeColorSpace.displayP3.space, PlatformColorSpace.displayP3)
        XCTAssertEqual(try XCTUnwrap(ImageDecodeColorSpace(iccData: srgb)).space, PlatformColorSpace.sRGB)
    }
}
#endif
