import Foundation
import XCTest
@testable import PlatformServices

final class PlatformPicturesTests: XCTestCase {
    func testHeadlessPicturesKeepGeometryAndDrawNothing() throws {
        let pictures = Platform.headless().pictures
        let picture = pictures.picture(PlatformImage(width: 4, height: 2, pixels: PlatformPixels(premultipliedRGBA: Data(count: 32)))!)
        XCTAssertEqual(picture.extent, CGRect(x: 0, y: 0, width: 4, height: 2))
        XCTAssertEqual(picture.transformed(by: AffineTransform(scaleByX: -2, byY: 3)).extent, CGRect(x: -8, y: 0, width: 8, height: 6))
        XCTAssertEqual(picture.cropped(to: CGRect(x: 1, y: 1, width: 9, height: 9)).extent, CGRect(x: 1, y: 1, width: 3, height: 1))
        XCTAssertEqual(pictures.color(PlatformColor(red: 0, green: 0, blue: 0)).cropped(to: picture.extent).composited(over: picture).extent, picture.extent)
        XCTAssertEqual(picture.resized(to: CGSize(width: 9, height: 5)).extent, CGRect(x: 0, y: 0, width: 9, height: 5))
        XCTAssertNil(pictures.renderer(matching: .empty, blendsInLinearLight: true).image(picture, in: picture.extent))
        XCTAssertNil(pictures.program("kernel vec4 same(__sample s) { return s; }"))
        XCTAssertNil(pictures.renderer(managesColor: true).image(picture, in: picture.extent))
    }
}
