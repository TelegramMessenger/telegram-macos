import XCTest
import WidgetRenderContract

final class WidgetFrameGeometryTests: XCTestCase {
    func testPixelConversionRejectsUnrepresentableAndExcessiveGeometry() {
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: .infinity, height: 100, scale: 2))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 1e300, height: 100, scale: 2))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 300, height: .nan, scale: 2))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 300, height: 100, scale: 1e300))
        XCTAssertNil(WidgetSurfaceLayout.pixelSize(width: 300, height: 100, scale: 0))
        XCTAssertEqual(WidgetSurfaceLayout.pixelSize(width: 300.5, height: 200.5, scale: 2)?.width, 601)
        XCTAssertEqual(WidgetSurfaceLayout.pixelSize(width: 300.5, height: 200.5, scale: 2)?.height, 401)
    }

    func testCheckedGeometryAndPaddingLimits() {
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: Int.max, height: Int.max, stride: Int.max, allocation: Int.max))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 16, height: 16, stride: 65536, allocation: 1 << 20))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 16, height: 16, stride: 64, allocation: 1 << 20))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 16385, height: 1, stride: 65540, allocation: 65540))
        XCTAssertTrue(WidgetSurfaceLayout.acceptable(width: 301, height: 201, stride: 1280, allocation: 258048))
        XCTAssertTrue(WidgetSurfaceLayout.acceptable(width: 4096, height: 16384))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: Int.max, height: 2))
    }

    func testBufferShorterThanItsRowsIsRejected() {
        XCTAssertTrue(WidgetSurfaceLayout.acceptable(width: 32, height: 32, stride: 128, allocation: 4096))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 32, height: 32, stride: 128, allocation: 4095))
        XCTAssertFalse(WidgetSurfaceLayout.acceptable(width: 32, height: 32, stride: 127, allocation: 4096))
    }

    func testFrameSlotAndGeometryAreCheckedAgainstTheSurface() throws {
        XCTAssertEqual((-1 ... 5).filter { WidgetRenderLimits.accepts(slot: $0) }, [0, 1, 2, 3])
        func geometry(_ width: Double, _ height: Double, _ top: Double) -> WidgetFrameGeometry? {
            return WidgetFrameGeometry(width: width, height: height, top: top, pixelWidth: 600, pixelHeight: 400)
        }
        let frame = try XCTUnwrap(geometry(300, 1000, 900))
        XCTAssertEqual(frame.scale, 2)
        XCTAssertEqual(frame.surfaceSize, CGSize(width: 300, height: 200))
        XCTAssertEqual(frame.shownSize, CGSize(width: 300, height: 100))
        XCTAssertEqual(geometry(1, 100, 0)?.scale, 4)
        XCTAssertEqual(geometry(5000, 100, 0)?.scale, 1)
        XCTAssertEqual(geometry(5000, 100, 0)?.shownSize.width, 600)
        for (width, height, top) in [(.nan, 100, 0), (300, .infinity, 0), (300, 100, .nan), (0.5, 100, 0), (300, 0, 0), (300, 16385, 0), (300, 100, -1), (300, 100, 100)] as [(Double, Double, Double)] {
            XCTAssertNil(geometry(width, height, top))
        }
    }

    func testBGRAPixelFormatMatchesFourCC() {
        let value = WidgetSurfaceLayout.bgraPixelFormat
        XCTAssertEqual(value, 0x42475241)
        let bytes: [UInt8] = [
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ]
        XCTAssertEqual(String(bytes: bytes, encoding: .ascii), "BGRA")
    }
}
