import Foundation
import XCTest
@testable import QrStudioUI

final class QrStudioCodeTracksTests: XCTestCase {
    func testCodeChangeBindsShapeAndParticleTracks() {
        let view = QrStudioCodeView()
        for link in ["https://t.me/telegram", "https://t.me/durov"] {
            view.apply(link: link, ink: QrStudioColor(rgb: 0x2481cc), fillColors: nil, cardSize: QrStudioCodeView.size, transition: .immediate)
        }
        func tracks(_ layer: CALayer) -> [String] {
            (layer.animationKeys() ?? []) + (layer.sublayers ?? []).flatMap(tracks)
        }
        let keys = tracks(view.layer)
        XCTAssertTrue(keys.contains("loom.kf.path"))
        XCTAssertTrue(keys.contains("loom.kf.opacity"))
        XCTAssertTrue(keys.contains("loom.kf.scale"))
        XCTAssertTrue(keys.contains("loom.kf.x"))
    }
}
