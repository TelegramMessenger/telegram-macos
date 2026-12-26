import FoundationUtils
import LoomCore
import LoomUI
import XCTest
@testable import TelegramUtils

final class QRCodeTests: XCTestCase {
    func testModulesMatchTheEncodedCode() throws {
        for payload in ["tg://login?token=AQJ0ZWxlZ3JhbS1sb2dpbi10b2tlbg", "https://t.me/proxy?server=proxy.example.org&port=443&secret=" + String(repeating: "dd", count: 60)] {
            let code = try XCTUnwrap(QRCodeEncoder(payload, correction: .medium))
            guard case let .record(matrix) = QRCode.matrix(payload, scale: 2), case let .list(rows)? = matrix["rows"] else { return XCTFail(payload) }
            let modules = -1 ... code.size
            XCTAssertEqual(rows, modules.map { y in .list(modules.map { x in .int(code[x, y] ? 1 : 0) }) })
            #if os(macOS)
            for side in [186, 256, 768] {
                let drawn = try XCTUnwrap(QRCode.image(payload, ink: .black, paper: .white, emblem: nil, side: CGFloat(side), radius: 10, scale: 2))
                let image = try XCTUnwrap(LoomImage(drawn, size: CGSize(width: side, height: side)).pixels)
                let pixels = [UInt8](image.premultipliedRGBA)
                XCTAssertEqual([image.width, image.height], [side * 2, side * 2])
                let count = code.size + 2, module = side * 2 / count, inset = (side * 2 - module * count) / 2 + module / 2
                let roundedCorners = [0, 6, code.size - 7, code.size - 1]
                for y in modules {
                    for x in modules where max(abs(x * 2 + 1 - code.size), abs(y * 2 + 1 - code.size)) * 3 > count && !(roundedCorners.contains(x) && roundedCorners.contains(y)) {
                        let offset = ((inset + (y + 1) * module) * image.width + inset + (x + 1) * module) * 4
                        XCTAssertEqual(pixels[offset + 1] < 128, code[x, y], "\(side): \(x), \(y)")
                    }
                }
            }
            #endif
        }
        for invalid in ["Привет", ""] { XCTAssertNil(QRCode.image(invalid, ink: .black, paper: .white, emblem: nil, side: 256)) }
    }

    func testMatrixKeepsTheSizeAndMargin() throws {
        for (payload, level, size) in [("a", "L", 23), ("https://t.me/telegram", "M", 27), ("ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW", "Q", 39)] {
            guard case let .record(code) = QRCode.matrix(payload, level: level, scale: 2), case let .list(rows)? = code["rows"] else { return XCTFail(payload) }
            let blank = Value.list([Value](repeating: .int(0), count: size))
            XCTAssertEqual([code["size"], code["scale"], .int(rows.count)], [.int(size), .double(2), .int(size)])
            XCTAssertEqual([rows.first, rows.last], [blank, blank])
            for case let .list(row) in rows { XCTAssertEqual([row.count == size, row.first == .int(0), row.last == .int(0)], [true, true, true]) }
        }
        for (text, expected) in [("https://t.me/+LoomSampleQR", "Q"), (String(repeating: "a", count: 1664), "M")] {
            XCTAssertEqual(QRCode.matrix(text, level: "Q", scale: 2, fallbackToMedium: true), QRCode.matrix(text, level: expected, scale: 2))
        }
        XCTAssertEqual(QRCode.matrix("a", level: "X", scale: 2), .null)
    }
}
