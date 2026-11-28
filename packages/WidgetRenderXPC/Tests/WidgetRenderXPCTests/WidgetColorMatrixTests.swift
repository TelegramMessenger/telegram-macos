import XCTest
import IOSurface
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class WidgetColorMatrixTests: XCTestCase {
    private func surface(width: Int, height: Int, bgra: [UInt8]) -> IOSurface {
        let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
        surface.lock(options: [], seed: nil)
        for row in 0 ..< height {
            let line = surface.baseAddress + row * surface.bytesPerRow
            for column in 0 ..< width {
                for channel in 0 ..< 4 {
                    line.storeBytes(of: bgra[channel], toByteOffset: column * 4 + channel, as: UInt8.self)
                }
            }
        }
        surface.unlock(options: [], seed: nil)
        return surface
    }

    private func pixel(_ surface: IOSurface) -> [UInt8] {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        return (0 ..< 4).map { surface.baseAddress.load(fromByteOffset: $0, as: UInt8.self) }
    }

    func testMonochromeMatrixGraysTheSurfaceAndKeepsAlpha() {
        let luma = [0.299, 0.587, 0.114]
        let matrix = (0 ..< 3).flatMap { _ in luma }
        let red = surface(width: 8, height: 4, bgra: [0, 0, 255, 255])
        WidgetColorMatrix.apply(matrix, to: red)
        let result = pixel(red)
        XCTAssertEqual(result[0], result[1])
        XCTAssertEqual(result[1], result[2])
        XCTAssertEqual(Int(result[2]), 76, accuracy: 1)
        XCTAssertEqual(result[3], 255)
    }

    func testIdentityLeavesPixelsAlone() {
        let identity: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        WidgetColorMatrix.apply(identity, to: color)
        XCTAssertEqual(pixel(color), [10, 120, 230, 255])
    }

    func testOnlyBoundedNineValueMatricesAreAccepted() {
        XCTAssertNil(WidgetColorMatrix.validated(nil))
        XCTAssertNil(WidgetColorMatrix.validated([1, 0, 0]))
        XCTAssertNil(WidgetColorMatrix.validated([1, 0, 0, 0, 1, 0, 0, 0, .nan]))
        XCTAssertNil(WidgetColorMatrix.validated([100, 0, 0, 0, 1, 0, 0, 0, 1]))
        XCTAssertEqual(WidgetColorMatrix.validated([1, 0, 0, 0, 1, 0, 0, 0, 1])?.count, 9)
    }

    func testSettingsWithoutAMatrixStillDecode() throws {
        let old = #"{"selectsTextByDefault":true,"preparesOffscreen":false,"keepsTilesWhileHidden":false,"prefersBottomResize":false,"frameRate":60,"hostsSurfaces":false}"#
        let decoded = try JSONDecoder().decode(WidgetRenderSettings.self, from: Data(old.utf8))
        XCTAssertNil(decoded.colorMatrix)
        var settings = WidgetRenderSettings()
        settings.colorMatrix = [0.299, 0.587, 0.114, 0.299, 0.587, 0.114, 0.299, 0.587, 0.114]
        let roundTrip = WidgetRenderXPCInterface.decode(WidgetRenderSettings.self, from: WidgetRenderXPCInterface.encode(settings))
        XCTAssertEqual(roundTrip?.colorMatrix, settings.colorMatrix)
    }
}
