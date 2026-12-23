import XCTest
import BoundedMemory
import WidgetRenderCore
import WidgetRenderNative
import IOSurface
@testable import WidgetRenderXPC
@testable import WidgetRenderServer

final class WidgetColorMatrixTests: XCTestCase {
    private func surface(width: Int, height: Int, bgra: [UInt8]) -> IOSurface {
        precondition(bgra.count == 4)
        let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA])!
        surface.lock(options: [], seed: nil)
        let row = Data((0 ..< width).flatMap { _ in bgra })
        for line in 0 ..< height {
            precondition(SurfaceBytes.write(row, to: surface, at: line * surface.bytesPerRow))
        }
        surface.unlock(options: [], seed: nil)
        return surface
    }

    private func pixel(_ surface: IOSurface) -> [UInt8] {
        surface.lock(options: .readOnly, seed: nil)
        defer { surface.unlock(options: .readOnly, seed: nil) }
        return SurfaceBytes.copy(surface, offset: 0, count: 4).map(Array.init) ?? []
    }

    func testMonochromeMatrixGraysTheSurfaceAndKeepsAlpha() throws {
        let luma = [0.299, 0.587, 0.114]
        let matrix = (0 ..< 3).flatMap { _ in luma }
        let red = surface(width: 8, height: 4, bgra: [0, 0, 255, 255])
        try XCTUnwrap(WidgetColorMatrix(matrix)).apply(to: red)
        let result = pixel(red)
        XCTAssertEqual(result[0], result[1])
        XCTAssertEqual(result[1], result[2])
        XCTAssertEqual(Int(result[2]), 76, accuracy: 1)
        XCTAssertEqual(result[3], 255)
    }

    func testFrameKeepsItsChannelOrderWhenTheMatrixChanges() throws {
        let color = surface(width: 3, height: 3, bgra: [10, 40, 90, 128])
        var matrix = WidgetColorMatrix([0, 1, 0, 0, 0, 1, 1, 0, 0])
        let frame = try XCTUnwrap(matrix)
        matrix = WidgetColorMatrix([0, 0, 1, 1, 0, 0, 0, 1, 0])
        frame.apply(to: color)
        XCTAssertEqual(pixel(color), [90, 10, 40, 128])
        try XCTUnwrap(matrix).apply(to: color)
        XCTAssertEqual(pixel(color), [10, 40, 90, 128])
    }

    func testInvalidMatrixLeavesPixelsAlone() {
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        for count in [0, 8, 9, 10] {
            WidgetColorMatrix(Array(repeating: .infinity, count: count))?.apply(to: color)
            XCTAssertEqual(pixel(color), [10, 120, 230, 255])
        }
    }

    func testIdentityLeavesPixelsAlone() throws {
        let identity: [Double] = [1, 0, 0, 0, 1, 0, 0, 0, 1]
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        try XCTUnwrap(WidgetColorMatrix(identity)).apply(to: color)
        XCTAssertEqual(pixel(color), [10, 120, 230, 255])
    }

    func testNativeColorMatrixRejectsInvalidInputsWithoutTouchingPixels() throws {
        let color = surface(width: 3, height: 3, bgra: [10, 120, 230, 255])
        var identity = [Int16](repeating: 0, count: 16)
        for index in [0, 5, 10, 15] { identity[index] = 1024 }
        let black = [Int16](repeating: 0, count: 16)
        let short = [Int16](repeating: 0, count: 15)
        let long = [Int16](repeating: 0, count: 17)
        let narrow = try XCTUnwrap(IOSurface(properties: [.width: 4, .height: 4, .bytesPerElement: 2, .bytesPerRow: 64]))
        XCTAssertEqual(color.lock(options: [], seed: nil), KERN_SUCCESS)
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, short, short.count, 1024))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, long, long.count, 1024))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, black, black.count, 0))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(color, [], 0, 1024))
        XCTAssertFalse(WRSurfaceApplyColorMatrix(narrow, black, black.count, 1024))
        XCTAssertTrue(WRSurfaceApplyColorMatrix(color, identity, identity.count, 1024))
        color.unlock(options: [], seed: nil)
        XCTAssertEqual(pixel(color), [10, 120, 230, 255])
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
