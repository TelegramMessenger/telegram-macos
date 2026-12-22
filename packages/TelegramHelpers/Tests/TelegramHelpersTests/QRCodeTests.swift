import CoreImage
import LoomAppKit
import XCTest
@testable import TelegramHelpers

final class QRCodeTests: XCTestCase {
    func testDrawnCodesScan() throws {
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        for payload in ["tg://login?token=AQJ0ZWxlZ3JhbS1sb2dpbi10b2tlbg", "https://t.me/proxy?server=proxy.example.org&port=443&secret=" + String(repeating: "dd", count: 60)] {
            for side in [CGFloat(186), 256, 768] {
                let image = try XCTUnwrap(QRCode.image(payload, ink: .black, paper: .white, emblem: nil, side: side, radius: 10, scale: 2))
                XCTAssertEqual([image.width, image.height], [Int(side * 2), Int(side * 2)])
                let found = detector.features(in: CIImage(cgImage: image).transformed(by: CGAffineTransform(translationX: 40, y: 40)).composited(over: CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: side * 2 + 80, height: side * 2 + 80))))
                XCTAssertEqual(found.compactMap { ($0 as? CIQRCodeFeature)?.messageString }, [payload])
            }
        }
        XCTAssertNil(QRCode.image("", ink: .black, paper: .white, emblem: nil, side: 256))
    }
}
