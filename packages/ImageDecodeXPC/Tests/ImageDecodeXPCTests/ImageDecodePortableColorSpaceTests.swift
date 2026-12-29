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

    func testReplyDecodeCoversLargeColorSpaceOverflowPropertiesAndDuplicateKeys() throws {
        var properties: [String: Any] = ["b": NSNumber(value: true), "d": NSNumber(value: 1.5), "n": ["k": ["a", NSNumber(value: 7)]]]
        for index in 0 ..< 16 { properties["k\(index)"] = NSNumber(value: index) }
        var reply = ImageDecodeReply(width: 64, height: 32, count: 2, orientation: 6, type: "public.png", properties: properties)
        reply.colorSpace = Data((0 ..< 5000).map { UInt8($0 & 255) })
        let decoded = try XCTUnwrap(ImageDecodeReply(IsolatedMessage((Data([1, 2, 3]) + reply.message.data).dropFirst(3))))
        XCTAssertEqual(decoded.type, "public.png")
        XCTAssertEqual(decoded.colorSpace, reply.colorSpace)
        XCTAssertEqual((decoded.properties["k15"] as? NSNumber)?.intValue, 15)
        XCTAssertEqual(((decoded.properties["n"] as? [String: Any])?["k"] as? [Any])?.first as? String, "a")
        var duplicate = ImageDecodeReply(width: 1, height: 1, properties: ["ka": NSNumber(value: 1), "kb": NSNumber(value: 2)]).message.data
        duplicate.replaceSubrange(try XCTUnwrap(duplicate.range(of: Data("kb".utf8))), with: Data("ka".utf8))
        XCTAssertNil(ImageDecodeReply(IsolatedMessage(duplicate)))
    }
}
