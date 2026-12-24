import FoundationUtils
import LoomCore
import LoomUI
import XCTest
@testable import TelegramHelpers

final class QRCodeTests: XCTestCase {
    #if !canImport(CoreText)
    override func setUp() { LoomPictureBackends.current = QRCodeInk() }
    override func tearDown() { LoomPictureBackends.current = nil }
    #endif

    func testDrawnModulesMatchTheEncodedCode() throws {
        for payload in ["tg://login?token=AQJ0ZWxlZ3JhbS1sb2dpbi10b2tlbg", "https://t.me/proxy?server=proxy.example.org&port=443&secret=" + String(repeating: "dd", count: 60)] {
            let code = try XCTUnwrap(QRCodeEncoder(payload, correction: .medium))
            for side in [186, 256, 768] {
                let drawn = try XCTUnwrap(QRCode.image(payload, ink: .black, paper: .white, emblem: nil, side: CGFloat(side), radius: 10, scale: 2))
                var drawing = LoomPictureDrawing(size: drawn.pixelSize, space: LoomRasterSpace.sRGB)
                drawing.draw(drawn, in: drawing.bounds)
                var pixels: [UInt8] = [], rowBytes = 0
                XCTAssertNotNil(drawing.image { bytes, _, _, bytesPerRow in (pixels, rowBytes) = (bytes, bytesPerRow) })
                XCTAssertEqual([drawn.width, drawn.height], [side * 2, side * 2])
                let count = code.size + 2, module = side * 2 / count, inset = (side * 2 - module * count) / 2 + module / 2
                let roundedCorners = [0, 6, code.size - 7, code.size - 1]
                var wrong: [String] = []
                for y in -1 ... code.size {
                    for x in -1 ... code.size where max(abs(x * 2 + 1 - code.size), abs(y * 2 + 1 - code.size)) * 3 > count && !(roundedCorners.contains(x) && roundedCorners.contains(y)) {
                        let offset = (inset + (y + 1) * module) * rowBytes + (inset + (x + 1) * module) * 4
                        if (pixels[offset + 1] < 128) != code[x, y] { wrong.append("\(x), \(y)") }
                    }
                }
                XCTAssertEqual(wrong, [], "\(side)")
            }
        }
        XCTAssertNil(QRCode.image("Привет", ink: .black, paper: .white, emblem: nil, side: 256))
        XCTAssertNil(QRCode.image("", ink: .black, paper: .white, emblem: nil, side: 256))
    }

    func testMatrixKeepsTheSizeAndMargin() throws {
        for (payload, level, size) in [("a", "L", 23), ("https://t.me/telegram", "M", 27), ("ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW", "Q", 39)] {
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
