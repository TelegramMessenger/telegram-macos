import Foundation
import XCTest
@testable import ImageCanvasUI

final class EditedAvatarVideoCompositionTests: XCTestCase {
    func testRotatedVideoNormalizesOriginAndCropsSquare() throws {
        let geometry = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: CGSize(width: 640, height: 480),
            transform: AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 500, tY: -20)))
        XCTAssertEqual(geometry.size, CGSize(width: 480, height: 640))
        XCTAssertEqual(geometry.transform.tX, 480)
        XCTAssertEqual(geometry.transform.tY, 0)
        let crop = try XCTUnwrap(geometry.cropped(selection: CGRect(x: 24, y: 64, width: 120, height: 112), viewSize: CGSize(width: 240, height: 320)))
        XCTAssertEqual(crop.size, CGSize(width: 224, height: 224))
        XCTAssertEqual(crop.transform, AffineTransform(m11: 0, m12: 1, m21: -1, m22: 0, tX: 432, tY: -128))
    }

    func testTurnedAndMirroredVideosMapTheSelectionToTheOutputCorners() throws {
        var tilted = AffineTransform(rotationByDegrees: 30)
        tilted.append(AffineTransform(translationByX: 35, byY: -70))
        let transforms = [AffineTransform(m11: 0, m12: -1, m21: 1, m22: 0, tX: 12, tY: 900), AffineTransform(m11: -1, m12: 0, m21: 0, m22: 1, tX: 640, tY: 5), tilted]
        for transform in transforms {
            let geometry = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: CGSize(width: 640, height: 480), transform: transform))
            let crop = try XCTUnwrap(geometry.cropped(selection: CGRect(x: 40, y: 60, width: 160, height: 160), viewSize: geometry.size))
            XCTAssertEqual(crop.size, CGSize(width: 160, height: 160))
            let inverse = try XCTUnwrap(geometry.transform.inverted())
            for (corner, output) in [(CGPoint(x: 40, y: 60), CGPoint(x: 0, y: 0)), (CGPoint(x: 200, y: 220), CGPoint(x: 160, y: 160))] {
                let point = crop.transform.transform(inverse.transform(corner))
                XCTAssertEqual(point.x, output.x, accuracy: 1e-9)
                XCTAssertEqual(point.y, output.y, accuracy: 1e-9)
            }
        }
    }

    func testClippingAtSourceEdgePreservesEncoderAlignment() throws {
        let size = CGSize(width: 320, height: 240)
        let geometry = try XCTUnwrap(EditedAvatarVideoGeometry(naturalSize: size, transform: .identity))
        let crop = try XCTUnwrap(geometry.cropped(selection: CGRect(x: -10, y: 190, width: 100, height: 90), viewSize: size))
        XCTAssertEqual(crop.size, CGSize(width: 48, height: 48))
        XCTAssertEqual(crop.transform.m11, 0.96, accuracy: 1e-9)
        XCTAssertEqual(crop.transform.tY, -182.4, accuracy: 1e-9)
        XCTAssertNil(geometry.cropped(selection: CGRect(x: 320, y: 0, width: 40, height: 40), viewSize: size))
        XCTAssertNil(geometry.cropped(selection: CGRect(x: 0, y: 0, width: 40, height: 40), viewSize: .zero))
    }

    func testPlaybackRequiresAtLeastOneMillisecondOfVideo() {
        XCTAssertNil(EditedAvatarVideoRange(duration: .infinity))
        XCTAssertNil(EditedAvatarVideoRange(duration: 0.0009))
        XCTAssertNotNil(EditedAvatarVideoRange(duration: 0.001))
    }
}
