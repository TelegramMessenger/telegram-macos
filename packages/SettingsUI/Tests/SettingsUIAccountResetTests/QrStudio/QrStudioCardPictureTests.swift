import Foundation
import FoundationUtils
import InputDataUI
import LoomApp; import LoomCore
import LoomTelegram
import LoomTelegramAPI
import TelegramUtils
import XCTest
@testable import SettingsUI

final class QrStudioCardPictureTests: QrStudioPictureTestCase {
    private func studio(_ state: [String: Value], onExport: @escaping (LoomCardCommand?) -> Void) throws -> LoomRustSession {
        let document = try LoomScreenSource.bundled(id: "qr.studio", bundle: .module).bundledDocument()
        let libraries = LoomTelegramLibraries.registry()
        libraries.implement("app.qrMatrix") { QRCode.matrix($0[0].text, level: "Q", scale: 2) }
        libraries.implementAction("app.exportCard") { args, _ in onExport(LoomCardCommand.decode("app.exportCard", args)) }
        return LoomRustSession(document: document, initialState: state, libraries: libraries, trust: .app)
    }

    func testCardExportPrintsInkAndUsername() throws {
        let palette: Value = ["id": 7, "colors": ["#1a334d"], "ink": "#1a334d"]
        var result: LoomCardCommand?
        let page = try studio(["address": "telegram", "profileColor": 7, "data": ["profilePalettes": [palette]]]) { result = $0 }
        XCTAssertTrue(page.handle("change", ["address"]))
        XCTAssertNil(page.lastActionError)
        XCTAssertTrue(page.handle("change", ["contact"]))
        XCTAssertNil(page.lastActionError)
        XCTAssertTrue(page.handle("sharePicked", ["share"]))
        XCTAssertNil(page.lastActionError)
        guard case let .export(.share, link, card)? = result, case let .record(line)? = card["line"] else { return XCTFail("Missing exported card or name") }
        XCTAssertEqual(link, "https://t.me/telegram")
        XCTAssertGreaterThan(try XCTUnwrap(card["logo"]?.asDouble), 20)
        let x = try XCTUnwrap(line["x"]?.asDouble)
        let sign = try XCTUnwrap(line["sign"]?.asDouble)
        let body = try XCTUnwrap(line["body"]?.asDouble)
        let width = try XCTUnwrap(line["width"]?.asDouble)
        let signTop = try XCTUnwrap(line["signTop"]?.asDouble)
        let top = try XCTUnwrap(line["top"]?.asDouble)
        XCTAssertEqual(line["text"]?.asString, "TELEGRAM")
        XCTAssertEqual(line["size"]?.asDouble, 24)
        XCTAssertLessThan(abs(signTop - top), 1.0)
        XCTAssertGreaterThanOrEqual(x, 20.0 - 0.001)
        XCTAssertLessThanOrEqual(x + sign + body, 20.0 + width + 2.0)
        XCTAssertEqual(x + (sign + body) * 0.5, 150.0, accuracy: 1.5)
        let expected = [26, 51, 77]
        let image = try XCTUnwrap(qrStudioCardImage(card, height: 319, plane: nil, scale: 2.0))
        XCTAssertEqual([image.width, image.height], [600, 638])
        let data = try XCTUnwrap(image.qrStudioTestBytes)
        func pixel(_ x: Int, _ y: Int) -> [Int] { (0 ..< 3).map { Int(data[y * image.bytesPerRow + x * 4 + 2 - $0]) } }
        XCTAssertEqual(data[3], 0)
        XCTAssertEqual(pixel(60, 300), [255, 255, 255])
        XCTAssertEqual((0 ..< image.width).first { pixel($0, 150)[0] < 128 }, (image.width - 400) / 2)
        XCTAssertEqual((0 ..< image.height).first { pixel(150, $0)[0] < 128 }, 100)
        for (x, y) in [(300, 300), (150, 102)] { for (value, wanted) in zip(pixel(x, y), expected) { XCTAssertLessThanOrEqual(abs(value - wanted), 2) } }
        XCTAssertNotNil(qrStudioCardImage(["ink": "#1a334d", "shape": [], "logo": 0, "line": .record(line)], height: 319, plane: nil, scale: 1.0))
        XCTAssertNil(qrStudioCardImage(card, height: 0, plane: nil, scale: 2.0))
        XCTAssertTrue((538 ..< 600).contains { y in (200 ..< 400).contains { x in zip(pixel(x, y), expected).allSatisfy { abs($0 - $1) <= 2 } } })
    }

    func testLargestCodePrintsEveryModule() throws {
        let payload = String(repeating: "a", count: 1663)
        let matrix = try XCTUnwrap(QRCodeEncoder(payload, correction: .quartile))
        XCTAssertEqual(matrix.size, 177)
        var exports: [LoomCardCommand?] = []
        let page = try studio(["contactOnly": true]) { exports.append($0) }
        func export() {
            XCTAssertTrue(page.handle("change", ["contact"]))
            XCTAssertNil(page.lastActionError)
            for item in ["share", "saveImage", "copyImage"] {
                XCTAssertTrue(page.handle("sharePicked", [.string(item)]))
                XCTAssertNil(page.lastActionError)
            }
        }
        export()
        XCTAssertEqual(page.value(of: "codeReady"), .bool(true))
        XCTAssertTrue(exports.isEmpty)
        page.set("contact", ["url": .string(payload)])
        export()
        guard exports.count == 3, case let .export(.share, link, card)? = exports[0],
              case let .export(.save, savedLink, savedCard)? = exports[1],
              case let .export(.copy, copiedLink, copiedCard)? = exports[2] else { return XCTFail("Missing exported card") }
        XCTAssertEqual([savedLink, copiedLink], [link, link])
        XCTAssertEqual([savedCard, copiedCard], [card, card])
        XCTAssertEqual(link, payload)
        XCTAssertEqual(card["shape"]?.asList?.count, 14)
        let image = try XCTUnwrap(qrStudioCardImage(card, height: 319, plane: nil, scale: 4.425))
        let data = try XCTUnwrap(image.qrStudioTestBytes)
        guard image.width > 1103, image.height > 1103 else { return XCTFail("Truncated card") }
        for y in 0 ..< matrix.size {
            for x in 0 ..< matrix.size where hypot(Double(x) - 88, Double(y) - 88) > 25 {
                if [0, 6, 170, 176].contains(x), [0, 6, 170, 176].contains(y) { continue }
                let offset = (223 + y * 5) * image.bytesPerRow + (223 + x * 5) * 4
                XCTAssertEqual(data[offset] < 128, matrix[x, y], "\(x) \(y)")
            }
        }
    }

    func testCardWithoutACodeAndANameIsStillDrawn() throws {
        let image = try XCTUnwrap(qrStudioCardImage(["ink": "#000000", "shape": [], "logo": 0, "line": .null], height: 300, plane: nil, scale: 1.0))
        XCTAssertEqual([image.width, image.height], [300, 300])
    }
}
