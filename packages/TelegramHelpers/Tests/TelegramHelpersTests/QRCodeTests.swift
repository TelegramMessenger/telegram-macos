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
        XCTAssertNil(QRCode.image("Привет", ink: .black, paper: .white, emblem: nil, side: 256))
        XCTAssertNil(QRCode.image("", ink: .black, paper: .white, emblem: nil, side: 256))
    }

    func testMatrixKeepsTheCoreImageSizeAndMargin() throws {
        for (payload, level) in [("a", "L"), ("https://t.me/telegram", "M"), ("ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW", "Q")] {
            let filter = try XCTUnwrap(CIFilter(name: "CIQRCodeGenerator"))
            filter.setValue(Data(payload.utf8), forKey: "inputMessage")
            filter.setValue(level, forKey: "inputCorrectionLevel")
            let size = Int(try XCTUnwrap(filter.outputImage).extent.width)
            guard case let .record(code) = QRCode.matrix(payload, level: level, scale: 2), case let .list(rows)? = code["rows"] else { return XCTFail(payload) }
            let blank = Value.list([Value](repeating: .int(0), count: size))
            XCTAssertEqual(code["size"], .int(size))
            XCTAssertEqual(code["scale"], .double(2))
            XCTAssertEqual(rows.count, size)
            XCTAssertEqual([rows.first, rows.last], [blank, blank])
            for case let .list(row) in rows { XCTAssertEqual([row.count == size, row.first == .int(0), row.last == .int(0)], [true, true, true]) }
        }
        XCTAssertEqual(QRCode.matrix("a", level: "X", scale: 2), .null)
    }
}
