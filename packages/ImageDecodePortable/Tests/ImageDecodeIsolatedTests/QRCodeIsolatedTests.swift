import Foundation
import ImageDecodeHelperCore
import ImageDecodeIsolated
import PlatformServices
import XCTest

final class QRCodeIsolatedTests: XCTestCase {
    private let helpers = HeadlessIsolatedHelpers()
    private var isCancelled = false

    private static let rows = [
        0x1FC47F, 0x104D41, 0x175E5D, 0x175E5D, 0x17555D, 0x105A41, 0x1FD57F, 0x001000, 0x17C27C, 0x1639F9, 0x156D00,
        0x04938C, 0x02C242, 0x0014BB, 0x1FC38E, 0x105BAE, 0x175D43, 0x175C9C, 0x1753CC, 0x104094, 0x1FD9D2,
    ]

    private func picture(_ request: ImageDecodeRequest) -> DecodedImage? {
        guard request.input == Data("picture".utf8) else { return nil }
        return DecodedImage(width: 200, height: 100, pixels: (0 ..< 200 * 100).flatMap { index -> [UInt8] in
            let x = index % 200 - 100, y = index / 200 - 8, isInside = 0 ..< 84 ~= x && 0 ..< 84 ~= y
            let value: UInt8 = isInside && Self.rows[y / 4] >> (20 - x / 4) & 1 == 1 ? 0 : 255
            return [value, value, value, 255]
        })
    }

    private func read(_ input: String = "picture", answer: Data? = nil) -> Result<[PlatformQRCode], IsolatedServiceError> {
        let core = ImageDecodeHelperCore(decoder: { [unowned self] in picture($0) })
        helpers.handle(IsolatedHelper.imageDecode.name) { [unowned self] request, reply in
            if let answer { return reply(.unchecked(answer)) }
            switch core.answer(request, isCancelled: { self.isCancelled }) {
            case let .success(body): reply(.reply(body))
            case let .failure(code): reply(.failure(code))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.imageDecode), done = expectation(description: "codes")
        var result: Result<[PlatformQRCode], IsolatedServiceError>?
        ImageDecodeIsolatedClient(service: { service }).qrCodes(in: Data(input.utf8)) {
            result = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        return result ?? .failure(.cancelled)
    }

    private func code(_ text: String, _ bytes: Data) -> PlatformQRCode {
        PlatformQRCode(text: text, bytes: bytes, topLeft: CGPoint(x: 0.25, y: 1), topRight: CGPoint(x: 0.75, y: 0.875), bottomLeft: CGPoint(x: 0, y: 0.5), bottomRight: CGPoint(x: 1, y: 0))
    }

    func testReadsTheCodesOfAPictureInTheHelper() throws {
        let codes = try read().get(), code = try XCTUnwrap(codes.first)
        XCTAssertEqual(codes.count, 1)
        XCTAssertEqual(code.text, "t.me/telegram")
        XCTAssertEqual(code.bytes, Data("t.me/telegram".utf8))
        for (corner, x, y) in [(code.topLeft, 0.5, 0.92), (code.topRight, 0.92, 0.92), (code.bottomLeft, 0.5, 0.08), (code.bottomRight, 0.92, 0.08)] {
            XCTAssertEqual(Double(corner.x), x, accuracy: 0.005)
            XCTAssertEqual(Double(corner.y), y, accuracy: 0.01)
        }
    }

    func testReportsWhatTheHelperCannotRead() {
        XCTAssertEqual(read("a document"), .failure(.rejected(.unsupportedInput)))
        XCTAssertEqual(read(""), .failure(.invalidRequest))
        isCancelled = true
        XCTAssertEqual(read(), .failure(.rejected(.cancelled)))
    }

    func testCarriesUpToSixtyFourCodesOfAnyLength() throws {
        let longest = code(String(repeating: "€", count: 2953), Data(count: 2953)), short = code("я", Data([0xDF]))
        XCTAssertEqual(QRCodeReply.decode(QRCodeReply.encode([])), [])
        XCTAssertEqual(try read(answer: QRCodeReply.encode([short, longest])).get(), [short, longest])
        XCTAssertEqual(try read(answer: QRCodeReply.encode([PlatformQRCode](repeating: longest, count: 70))).get().count, QRCodeReply.maximumCodes)
        XCTAssertEqual(QRCodeReply.decode(QRCodeReply.encode([code("", Data([1])), code(longest.text + "€", Data()), short])), [short])
    }

    func testRefusesAnswersOfACompromisedHelper() {
        let good = QRCodeReply.encode([code("я", Data([0xDF]))])
        XCTAssertEqual(good.count, 47)
        XCTAssertNoThrow(try read(answer: good).get())
        var damaged = [good + Data([0])]
        for length in good.indices { damaged.append(good.prefix(length)) }
        for (offset, value) in [(0, 1), (3, 2), (3, 65), (4, 0x41), (8, 0xFF), (32, 0x7F), (36, 0xFF), (39, 0), (39, 1), (39, 3), (40, 0xFF), (42, 0x80), (45, 2), (45, 0)] {
            var bad = good
            bad[offset] = UInt8(value)
            damaged.append(bad)
        }
        for (index, bad) in damaged.enumerated() { XCTAssertEqual(read(answer: bad), .failure(.invalidReply), "\(index)") }
        var random: UInt64 = 1
        for _ in 0 ..< 20000 {
            var bad = good
            for _ in 0 ..< 3 {
                random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                bad[Int(random >> 40) % bad.count] = UInt8(random >> 32 & 0xFF)
            }
            for code in QRCodeReply.decode(bad) ?? [] {
                XCTAssertFalse(code.text.isEmpty)
                for corner in [code.topLeft, code.topRight, code.bottomLeft, code.bottomRight] { XCTAssertTrue(0 ... 1 ~= corner.x && 0 ... 1 ~= corner.y) }
            }
        }
    }
}
