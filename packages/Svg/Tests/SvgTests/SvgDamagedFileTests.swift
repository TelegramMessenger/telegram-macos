import Foundation
@testable import Svg
import XCTest

final class SvgDamagedFileTests: XCTestCase {
    private func file(_ body: String) -> [UInt8] { Array("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 16 16\">\(body)</svg>".utf8) }

    func testDamagedPicturesAreRefusedOrDrawn() {
        let pictures = [
            ##"<path d="M0 0C10 20 30 40 50 60S70 80 90 10Q5 5 15 25T35 15A10 20 30 1 0 50 50Z"/>"##,
            ##"<style>.a{fill:#f0f;stroke:#123456;stroke-width:2}</style><g class="a" transform="translate(1 2) rotate(30) scale(2)"><rect width="10" height="10" rx="2"/></g>"##,
            ##"<g id="GiftPatterns"><rect x="1" y="2" width="9" height="9" fill="#ff00ff"/><rect x="20" y="2" width="9" height="9" fill="#f0f"/></g>"##,
            ##"<radialGradient id="r"><stop stop-color="#fff"/><stop offset="1"/></radialGradient><clipPath id="c"><circle cx="3" cy="2" r="2"/></clipPath><g clip-path="url(#c)"><path d="M0 0C2 4 4 0 6 4z" fill="url(#r)" stroke="#123"/></g>"##,
        ].map(file)
        var state: UInt64 = 0x5EED_CAFE_BABE_1234
        func next(_ limit: Int) -> Int {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Int(state % UInt64(limit))
        }
        let size = CGSize(width: 16, height: 16)
        for round in 0 ..< 1000 {
            var bytes = pictures[round % pictures.count]
            for _ in 0 ... next(5) where !bytes.isEmpty {
                let place = next(bytes.count)
                switch next(4) {
                case 0: bytes[place] = UInt8(next(256))
                case 1: bytes.removeSubrange(place ..< min(bytes.count, place + 1 + next(8)))
                case 2: bytes.insert(UInt8(next(256)), at: place)
                default: bytes.replaceSubrange(place ..< place, with: bytes[place ..< min(bytes.count, place + next(40))])
                }
            }
            let data = Data(bytes)
            if let prepared = prepareSvgImage(data), validatePreparedSvg(prepared, dimensions: { _, _ in true }) { XCTAssertNotNil(createPreparedSvgImage(prepared, size, nil, 1)) }
            _ = createSvgImage(data, size, nil, nil, 1, false)
            _ = createSvgImageNano(data, size, nil)
            _ = svgSlotsDataFromSVG(data, size)
            _ = SvgColorPicture(data)?.image(scale: 1)
        }
    }

    func testTextThatIsNotUTF8IsRefused() {
        for bad: [UInt8] in [[0x80], [0xC0, 0xAF], [0xC2], [0xE0, 0x9F, 0x80], [0xED, 0xA0, 0x80], [0xF0, 0x8F, 0x80, 0x80], [0xF4, 0x90, 0x80, 0x80], [0xFF], [0xF0, 0x9F, 0x98]] {
            for (open, close) in [("<path d=\"M0 0h5v5\" id=\"", "\"/>"), ("<path d=\"M0 0h5v5\"/><!-- ", " -->"), ("<path d=\"M0 0h5v5\"/><title>", "</title>")] {
                XCTAssertNotNil(prepareSvgImage(Data(file(open + "é" + close))))
                XCTAssertNil(prepareSvgImage(Data("<svg viewBox=\"0 0 9 9\">\(open)".utf8) + Data(bad) + Data("\(close)</svg>".utf8)), "\(bad) \(open)")
            }
        }
    }

    func testAnAttributeThatIsThereTwiceIsRefused() {
        for count in [2, 8, 9, 40] {
            let names = (0 ..< count).map { "a\($0)=\"1\"" }.joined(separator: " ")
            XCTAssertNotNil(prepareSvgImage(Data(file("<rect \(names)/>"))))
            for again in [0, count - 1] { XCTAssertNil(prepareSvgImage(Data(file("<rect \(names) a\(again)=\"2\"/>")))) }
        }
    }
}
