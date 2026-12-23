import Foundation
import PlatformServices
import XCTest

final class DesktopDisplayColorTests: XCTestCase {
    private func profile(size: Int = 200, colorSpace: String = "RGB ", signature: String = "acsp", count: Int = 200) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        for index in 0..<4 { bytes[index] = UInt8(size >> (8 * (3 - index)) & 0xff) }
        bytes.replaceSubrange(16..<20, with: colorSpace.utf8)
        bytes.replaceSubrange(36..<40, with: signature.utf8)
        return Data(bytes)
    }

    func testStandardScreenKeepsItsProfile() {
        let data = profile()
        let color = DesktopDisplayColor.standard(profile: data)
        XCTAssertEqual(color.space, .profile(data))
        XCTAssertEqual(color.headroom, 1)
        XCTAssertEqual(DesktopDisplayColor.standard(profile: Data([1, 2]) + data).space, nil)
        XCTAssertEqual(DesktopDisplayColor.standard(profile: (Data([1, 2]) + data).dropFirst(2)).space, .profile(data))
    }

    func testBrokenProfilesAreIgnored() {
        for data in [nil, Data(), Data(count: 200), profile(size: 201), profile(size: 100), profile(colorSpace: "CMYK"), profile(signature: "none"), Data(profile().prefix(127))] as [Data?] {
            XCTAssertEqual(DesktopDisplayColor.standard(profile: data), .unknown)
        }
    }

    func testHeadroomIsPeakOverWhite() {
        let color = DesktopDisplayColor.composited(peakLuminance: 1000, whiteLuminance: 200)
        XCTAssertEqual(color.headroom, 5)
        XCTAssertEqual(color.space, .sRGB)
        XCTAssertEqual(DesktopDisplayColor.composited(peakLuminance: 50_000, whiteLuminance: 100).headroom, 100)
    }

    func testUnusableLuminanceHasNoHeadroom() {
        for (peak, white) in [(0, 200), (150, 200), (1000, 0), (1000, -80), (.nan, 200), (.infinity, 200), (1000, .nan)] as [(Double, Double)] {
            let color = DesktopDisplayColor.composited(peakLuminance: peak, whiteLuminance: white)
            XCTAssertEqual(color.headroom, 1, "\(peak) \(white)")
            XCTAssertEqual(color.space, .sRGB)
        }
    }
}
