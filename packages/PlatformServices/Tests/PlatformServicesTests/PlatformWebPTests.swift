import Foundation
import XCTest
@testable import PlatformServices

final class PlatformWebPTests: XCTestCase {
    private enum Cut: CaseIterable { case whole, sharp, soft, noisy, empty, steps }

    private func pixels(_ width: Int, _ height: Int, _ cut: Cut) -> PlatformPixels {
        var bytes = [UInt8](), noise: UInt32 = 2_463_534_242
        let radius = min(width, height) * 3 / 8 + 1
        for y in 0 ..< height {
            for x in 0 ..< width {
                noise ^= noise << 13
                noise ^= noise >> 17
                noise ^= noise << 5
                let (across, down) = (x * 2 - width, y * 2 - height), inside = radius * radius * 4 - across * across - down * down
                let alpha: Int
                switch cut {
                case .whole: alpha = 255
                case .sharp: alpha = inside > 0 ? 255 : 0
                case .soft: alpha = max(0, min(255, inside * 255 / (radius * radius * 2)))
                case .noisy: alpha = Int(noise >> 24)
                case .empty: alpha = 0
                case .steps: alpha = (x / 5 + y / 7) % 6 * 51
                }
                let color = [x * 255 / width, y * 255 / height, Int(noise & 31) + (x / 8 + y / 8) % 2 * 200]
                bytes += color.map { UInt8($0 * alpha / 255) } + [UInt8(alpha)]
            }
        }
        return PlatformPixels(premultipliedRGBA: Data(bytes))
    }

    private func digest(_ bytes: Data) -> UInt64 {
        bytes.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 }
    }

    private func chunks(_ file: Data) -> [(name: String, content: Data)] {
        let bytes = [UInt8](file)
        func size(_ start: Int) -> Int { (0 ..< 4).reduce(0) { $0 | Int(bytes[start + $1]) << ($1 * 8) } }
        XCTAssertEqual(String(decoding: bytes[..<4], as: UTF8.self) + String(decoding: bytes[8 ..< 12], as: UTF8.self), "RIFFWEBP")
        XCTAssertEqual(size(4), bytes.count - 8)
        var chunks = [(name: String, content: Data)](), start = 12
        while start + 8 <= bytes.count {
            let end = start + 8 + size(start + 4)
            guard end <= bytes.count else { break }
            chunks.append((String(decoding: bytes[start ..< start + 4], as: UTF8.self), Data(bytes[start + 8 ..< end])))
            start = end + (end - start) % 2
        }
        XCTAssertEqual(start, bytes.count)
        return chunks
    }

    func testPictureIsTheOneOfLibwebp() throws {
        let cases: [(width: Int, height: Int, cut: Cut, quality: Double, picture: UInt64, alpha: UInt64?)] = [
            (1, 1, .whole, 90, 0xAEFA_7A50_46AD_5020, nil),
            (1, 1, .empty, 90, 0x0544_C786_ADB9_98C0, 0x0832_8807_B4EB_6FED),
            (16, 16, .soft, 90, 0x8F37_D39D_9EB2_1C79, 0xB43B_F8DF_48C5_F5BC),
            (17, 33, .sharp, 90, 0x12CA_3AEC_3C73_A7E2, 0xDE99_F892_2B30_E7E2),
            (33, 17, .noisy, 90, 0xCCFA_32AC_EB1F_5CF5, 0x186E_D06A_C94A_FDD7),
            (48, 40, .steps, 90, 0xDFE2_7454_61DA_AC15, 0x8E2D_932D_000F_7F61),
            (96, 80, .whole, 90, 0xC9A1_8E44_A112_4366, nil),
            (96, 80, .soft, 90, 0xD6DC_DBD7_FA8F_7BA9, 0x4759_8B9D_E485_A051),
            (70, 50, .empty, 90, 0x487F_EF75_6B1B_455C, 0x50EB_641F_65EC_97B5),
            (64, 64, .noisy, 100, 0xCD8D_74B1_5F57_DDEA, 0x2F70_9F3C_67F3_1C4B),
            (64, 64, .whole, 100, 0xA8B5_DE98_1D2A_1840, nil),
            (90, 60, .sharp, 50, 0xE970_7367_F255_0599, 0x6D62_189C_BC37_4E2D),
            (90, 60, .whole, 0, 0x6435_7A19_214E_6860, nil),
        ]
        for (width, height, cut, quality, picture, alpha) in cases {
            let file = try XCTUnwrap(PlatformWebP.encode(width: width, height: height, pixels: pixels(width, height, cut), quality: quality))
            let chunks = chunks(file), name = "\(width) x \(height) \(cut) at \(quality)"
            XCTAssertEqual(chunks.map(\.name), alpha == nil ? ["VP8 "] : ["VP8X", "ALPH", "VP8 "], name)
            XCTAssertEqual(chunks.last.map { digest($0.content) }, picture, name)
            XCTAssertEqual(chunks.first { $0.name == "ALPH" }.map { digest($0.content) }, alpha, name)
        }
    }

    func testCanvasSizeAndAlphaAreDeclared() throws {
        let file = try XCTUnwrap(PlatformWebP.encode(width: 300, height: 2, pixels: pixels(300, 2, .sharp), quality: 90))
        XCTAssertEqual(chunks(file).first?.content, Data([0x10, 0, 0, 0, 43, 1, 0, 1, 0, 0]))
    }

    func testImageAndItsPixelsGiveTheSameFile() throws {
        let pixels = pixels(40, 30, .soft), image = try XCTUnwrap(PlatformImage(width: 40, height: 30, pixels: pixels))
        let file = try XCTUnwrap(PlatformWebP.encode(image, quality: 90))
        XCTAssertEqual(file, PlatformWebP.encode(width: 40, height: 30, pixels: pixels, quality: 90))
    }

    func testAlphaIsSmallerThanItsPixels() throws {
        let sizes = try Cut.allCases.dropFirst().map { cut -> Int in
            let file = try XCTUnwrap(PlatformWebP.encode(width: 128, height: 96, pixels: pixels(128, 96, cut), quality: 90))
            return try XCTUnwrap(chunks(file).first { $0.name == "ALPH" }).content.count
        }
        XCTAssertTrue(zip(sizes, [160, 700, 12_289, 16, 120]).allSatisfy { $0 <= $1 }, "\(sizes)")
    }

    func testRepeatsBeyondTheReachOfACopyAreWrittenAgain() {
        let width = 16383, height = 65, pattern = (0 ..< 64).map { UInt8($0 * 37 % 256) }
        let alpha = pattern + [UInt8](repeating: 255, count: width * height - 128) + pattern
        let encoded = WebPAlphaCoder.encode(alpha, width: width, height: height)
        XCTAssertLessThan(encoded.count, 1000)
        XCTAssertEqual(digest(Data(encoded)), 0x201F_55A1_5915_92E2)
    }

    func testAlphaOfNarrowAndRepeatingPictures() {
        let shapes = [(1, 200), (2, 100), (3, 70), (200, 1), (5, 2), (4, 1), (40, 40), (300, 9)]
        let digests = shapes.map { width, height -> [UInt64] in
            [1, 2, 7, 61, 300].map { period in
                var noise: UInt32 = 2_463_534_242, alpha = [UInt8]()
                for index in 0 ..< width * height {
                    noise ^= noise << 13
                    noise ^= noise >> 17
                    noise ^= noise << 5
                    alpha.append(index < period || noise % 97 == 0 ? UInt8(noise >> 24) : alpha[index - period])
                }
                return digest(Data(WebPAlphaCoder.encode(alpha, width: width, height: height)))
            }
        }
        XCTAssertEqual(digests, [
            [0x62BD_8E18_C691_D4F7, 0xC321_2498_E415_2A24, 0xF586_830D_DE59_B17E, 0xAA0D_C6BE_F255_7577, 0xA75C_7293_A587_4DAF],
            [0x3EE4_01FB_E9B9_F831, 0xC622_8172_9547_7448, 0x7217_90A0_C993_ECA2, 0xAA0D_C6BE_F255_7577, 0xA75C_7293_A587_4DAF],
            [0xA03C_D7C2_90EC_58FE, 0x06DB_35FD_0E5B_F93F, 0x4CD4_A5B7_B9FB_9194, 0x7C7C_CABF_345D_D350, 0x1807_F875_87FA_FBEA],
            [0xC8E8_C3CF_31CC_845A, 0x3F8B_F8A2_6D2A_3AD4, 0x66FC_2F45_CD6E_82AA, 0xAA0D_C6BE_F255_7577, 0xA75C_7293_A587_4DAF],
            [0x120D_BB2D_71F2_6BE2, 0xCF8B_A739_2CE2_9A08, 0x3AA1_0C12_8912_D2EE, 0x49B8_4312_90FC_5D9F, 0x49B8_4312_90FC_5D9F],
            [0xEDDE_1288_BBC9_8EE3, 0x02AD_A685_61C4_1727, 0x0350_4785_624D_D70A, 0x0350_4785_624D_D70A, 0x0350_4785_624D_D70A],
            [0x62CE_E46A_E7A4_2576, 0x2EB9_B22F_A010_D3E0, 0x5594_E19F_1D8A_E1EF, 0xA455_79DC_7BE4_C25C, 0x1ABF_2148_90FC_5D8C],
            [0xBAC4_CB61_9B5C_5E77, 0x11A7_119A_9F88_E68C, 0x19CA_BD6E_A175_5450, 0xD4AD_4119_9C43_3CDA, 0x95A4_EF40_A518_6252],
        ])
    }

    func testLevelsKnowTheirLastPlaceAndTheirDetails() {
        var noise: UInt32 = 2_463_534_242
        for round in 0 ..< 2000 {
            let levels = VP8Levels(VP8Block { _, _ in
                noise ^= noise << 13
                noise ^= noise >> 17
                noise ^= noise << 5
                return Int(noise >> 8) % 16 < round % 17 ? Int32(noise >> 20) - 2047 : 0
            })
            let used = (0 ..< 16).filter { levels.values[$0] != 0 }
            XCTAssertEqual(levels.last, used.last ?? -1)
            XCTAssertEqual(levels.hasValues, !used.isEmpty)
            XCTAssertEqual(levels.detailCount, used.filter { $0 > 0 }.count)
        }
        XCTAssertFalse(VP8Levels.zero.hasValues)
    }

    func testRunsOfEveryLengthKeepTheAlphaBytes() {
        var noise: UInt32 = 2_463_534_242, written = [UInt8]()
        func next(_ limit: Int) -> Int {
            noise ^= noise << 13
            noise ^= noise >> 17
            noise ^= noise << 5
            return Int(noise % UInt32(limit))
        }
        for width in [1, 2, 3, 7, 40, 97, 256] {
            for longest in [3, 6, 12, 40, 700] {
                var alpha = [UInt8]()
                while alpha.count < width * 97 {
                    let value = next(3) == 0 ? next(256) : next(2) * 255
                    alpha += repeatElement(UInt8(value), count: 1 + next(longest))
                }
                written += WebPAlphaCoder.encode(Array(alpha.prefix(width * 97)), width: width, height: 97)
            }
        }
        XCTAssertEqual(digest(Data(written)), 0x1426_3482_3AD6_DEAD)
    }

    func testRefusesPicturesItCannotWrite() {
        let pixels = pixels(4, 4, .whole), short = PlatformPixels(premultipliedRGBA: pixels.premultipliedRGBA.dropLast())
        let foreign = PlatformPixels(premultipliedRGBA: pixels.premultipliedRGBA, colorSpace: .displayP3)
        for quality in [-1, 100.5, .nan, .infinity] { XCTAssertNil(PlatformWebP.encode(width: 4, height: 4, pixels: pixels, quality: quality)) }
        for (width, height) in [(0, 4), (4, 0), (-4, -4), (4, 5), (16384, 1), (.max, .max), (.max, 4)] {
            XCTAssertNil(PlatformWebP.encode(width: width, height: height, pixels: pixels, quality: 90))
        }
        XCTAssertNil(PlatformWebP.encode(width: 4, height: 4, pixels: short, quality: 90))
        XCTAssertNil(PlatformWebP.encode(width: 4, height: 4, pixels: foreign, quality: 90))
        XCTAssertNil(PlatformWebP.encode(width: 16383, height: 16383, pixels: pixels, quality: 90))
        XCTAssertNotNil(PlatformWebP.encode(width: 4, height: 4, pixels: pixels, quality: 0))
    }
}
