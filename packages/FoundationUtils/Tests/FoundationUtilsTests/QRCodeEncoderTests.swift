import XCTest
@testable import FoundationUtils

final class QRCodeEncoderTests: XCTestCase {
    func testKnownCode() throws {
        let code = try XCTUnwrap(QRCodeEncoder("https://t.me/telegram", correction: .quartile))
        let rows = (0 ..< code.size).map { y in String((0 ..< code.size).map { x in code[x, y] ? Character("#") : Character(".") }) }
        XCTAssertEqual(rows, [
            "#######..#######.#.##.#######",
            "#.....#..#...#.#...#..#.....#",
            "#.###.#.##.#..#..##...#.###.#",
            "#.###.#....######.#...#.###.#",
            "#.###.#.##.##....##...#.###.#",
            "#.....#.#..#.#####.##.#.....#",
            "#######.#.#.#.#.#.#.#.#######",
            "..........#.#......##........",
            ".#..#.#.###.##..#...##.##.#..",
            ".###......#..#.#..##...#..###",
            "..#..##....##.#..###.#.####.#",
            "##.###..##.##.##.#####..##.##",
            "####..##.#.##....##.#..#....#",
            "#.#.....#.#....#..#.#.#.#.#.#",
            ".##..####.##....##...##.#...#",
            "..##.#.....#.#..###.#.##.#..#",
            ".#.##.##.#.#.##...##....#..#.",
            "#....#..#.###.#.##.###..###.#",
            "...#####..#.#...#.#.#.....#.#",
            "...##.....#####..##.....##..#",
            "###...#..##...##.#.#######.#.",
            "........#..#.#####..#...#.#.#",
            "#######....#.#.#..###.#.#...#",
            "#.....#...#.####...##...##.##",
            "#.###.#.#######.#..######..##",
            "#.###.#..#.#.##...#....#.###.",
            "#.###.#........#.#####...#.##",
            "#.....#.##..#..###.....#.#.##",
            "#######..#.#.....#....#.##.#.",
        ])
    }

    func testCapacity() {
        for (correction, bytes, digits) in [(QRCodeEncoder.Correction.low, 2953, 7089), (.medium, 2331, 5596), (.quartile, 1663, 3993), (.high, 1273, 3057)] {
            XCTAssertEqual(QRCodeEncoder(String(repeating: "a", count: bytes), correction: correction)?.size, 177)
            XCTAssertNil(QRCodeEncoder(String(repeating: "a", count: bytes + 1), correction: correction))
            XCTAssertEqual(QRCodeEncoder(String(repeating: "1", count: digits), correction: correction)?.size, 177)
            XCTAssertNil(QRCodeEncoder(String(repeating: "1", count: digits + 1), correction: correction))
        }
    }

    func testUnsupportedText() {
        XCTAssertNil(QRCodeEncoder("", correction: .quartile))
        XCTAssertNil(QRCodeEncoder("Привет", correction: .quartile))
        XCTAssertNotNil(QRCodeEncoder("é", correction: .quartile))
    }

    func testOutsideIsLight() throws {
        let code = try XCTUnwrap(QRCodeEncoder("a", correction: .low))
        XCTAssertTrue(code[0, 0])
        XCTAssertFalse(code[-1, 0])
        XCTAssertFalse(code[0, code.size])
    }

    private var samples: [String] {
        let link = "https://t.me/proxy?server=1.2.3.4&port=443&secret=ee00112233445566778899"
        return ["a", "https://t.me/telegram", link, "ton://transfer/UQAREREREREREREREREREREREREREREREREREREREREREbvW", "tg://login?token=AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA"]
            + stride(from: 5, to: 600, by: 45).flatMap { (length: Int) -> [String] in
                let doubled: [Character] = (link + "/AbC123456789xyz").flatMap { (letter: Character) -> [Character] in [letter, letter] }
                return [String(repeating: "0123456789", count: length / 10 + 1), String(repeating: "HTTPS://T.ME/", count: length / 13 + 1), String(doubled.prefix(length))]
            }
    }

    func testCodesThatCoreImageMeasuredAndRead() throws {
        let checked: [(QRCodeEncoder.Correction, [Int], UInt64)] = [
            (.low, [21, 25, 33, 29, 33, 21, 21, 21, 25, 29, 29, 29, 33, 37, 33, 37, 41, 37, 41, 45, 37, 49, 45, 41, 53, 45, 45, 53, 45, 45, 57, 45, 49, 61, 45, 49, 61, 45, 53, 65, 45, 53, 69, 45, 57, 69, 45], 0xbb5406ad64fcc4f3),
            (.medium, [21, 25, 33, 33, 33, 21, 21, 21, 25, 29, 33, 29, 37, 41, 37, 41, 45, 37, 49, 49, 41, 53, 49, 45, 57, 49, 49, 61, 49, 53, 65, 49, 53, 65, 49, 57, 69, 49, 57, 73, 49, 61, 77, 49, 61, 77, 49], 0xd5048f5216d3f5d2),
            (.quartile, [21, 29, 41, 37, 37, 21, 21, 21, 29, 33, 37, 33, 41, 49, 41, 49, 53, 45, 57, 57, 49, 61, 57, 53, 65, 57, 57, 69, 57, 61, 77, 57, 61, 77, 57, 65, 81, 57, 69, 85, 57, 69, 89, 57, 73, 93, 57], 0xd7e763bec54e128a),
            (.high, [21, 29, 45, 41, 45, 21, 25, 21, 33, 37, 41, 37, 49, 53, 45, 53, 61, 49, 61, 65, 57, 69, 65, 57, 77, 65, 61, 81, 65, 65, 85, 65, 69, 89, 65, 73, 93, 65, 77, 97, 65, 81, 97, 65, 81, 105, 65], 0x321aa0cfb087fa86),
        ]
        XCTAssertEqual(checked.map(\.0), QRCodeEncoder.Correction.allCases)
        for (correction, sizes, digest) in checked {
            let codes = try samples.map { try XCTUnwrap(QRCodeEncoder($0, correction: correction)) }
            XCTAssertEqual(codes.map(\.size), sizes, "\(correction)")
            let modules = codes.lazy.flatMap { code in (0 ..< code.size * code.size).lazy.map { code[$0 % code.size, $0 / code.size] } }
            XCTAssertEqual(modules.reduce(14_695_981_039_346_656_037) { ($0 ^ ($1 ? 1 : 0)) &* 1_099_511_628_211 }, digest, "\(correction)")
        }
    }

    private func mixedText(_ length: Int) -> String {
        let parts = ["0123456789012345678", "HTTPS://T.ME/ADDSTICKERS/", "https://t.me/addlist/Zq_x-7?a=b&c=d"]
        var text = "", index = 0
        while text.count < length {
            text += parts[index % 3] + String(index)
            index += 1
        }
        return String(text.prefix(length))
    }

    func testLargeCodesOfMixedTextStayTheSame() throws {
        let checked: [(Int, [Int], [UInt64])] = [
            (700, [81, 93, 109, 121], [0xcbb779771595b88e, 0x2ea84cd9a188b0cb, 0xd70a17d70ffbc3e7, 0xdf4720cbd3fce46d]),
            (1000, [97, 109, 129, 145], [0x3323edaab0416b01, 0x4cdeeb560119e1d5, 0xb4584e38bfcb5898, 0x1306745619532008]),
            (1270, [109, 121, 145, 161], [0x48addfe5864decad, 0x1c0d6c6b9d9390c9, 0x722aa8db0d2d4c3a, 0xfa348a649d5657fa]),
        ]
        for (length, sizes, digests) in checked {
            let text = mixedText(length)
            for (index, correction) in QRCodeEncoder.Correction.allCases.enumerated() {
                let code = try XCTUnwrap(QRCodeEncoder(text, correction: correction))
                XCTAssertEqual(code.size, sizes[index], "\(length) \(correction)")
                var digest: UInt64 = 14_695_981_039_346_656_037
                for y in 0 ..< code.size {
                    for x in 0 ..< code.size { digest = (digest ^ (code[x, y] ? 1 : 0)) &* 1_099_511_628_211 }
                }
                XCTAssertEqual(digest, digests[index], "\(length) \(correction)")
            }
        }
    }
}
