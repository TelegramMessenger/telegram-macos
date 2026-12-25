import ImageDecodeTIFF
import XCTest

final class CMYKProfileTests: XCTestCase {
    private let inks: [[UInt8]] = [[0, 0, 0, 0], [255, 0, 0, 0], [0, 255, 0, 0], [0, 0, 255, 0], [0, 0, 0, 255], [85, 85, 170, 85]]
    private let lab: [UInt8] = [210, 128, 128, 150, 113, 128, 210, 158, 113, 210, 128, 173, 120, 128, 128, 140, 128, 163]

    private func profile(_ bytes: Int) -> [UInt8] {
        let number = PhotoshopWriter.number
        var table = Array((bytes == 1 ? "mft1" : "mft2").utf8) + [0, 0, 0, 0, 4, 3, 2, 0]
        for i in 0 ..< 9 { table += number(i % 4 == 0 ? 65536 : 0, 4) }
        if bytes == 2 { table += [1, 0, 1, 0] }
        let scale = bytes == 1 ? 1 : 257
        for channel in 0 ..< 4 {
            for i in 0 ... 255 { table += number((channel == 0 ? min(255, i * 2) : i) * scale, bytes) }
        }
        for i in 0 ..< 16 {
            let cyan = i >> 3, magenta = i >> 2 & 1, yellow = i >> 1 & 1, black = i & 1
            let color = [210 - 60 * cyan - 90 * black, 128 + 30 * magenta - 15 * cyan, 140 + 45 * yellow - 15 * magenta + 30 * magenta * black]
            for value in color { table += number(value * scale, bytes) }
        }
        for channel in 0 ..< 3 {
            for i in 0 ... 255 { table += number(max(0, i - (channel == 2 ? 12 : 0)) * (bytes == 1 ? 1 : 256), bytes) }
        }
        var header = [UInt8](repeating: 0, count: 128)
        header[0 ..< 4] = number(144 + table.count, 4)[...]
        header[8] = 2
        header[12 ..< 24] = Array("prtrCMYKLab ".utf8)[...]
        header[36 ..< 40] = Array("acsp".utf8)[...]
        header[68 ..< 80] = [0x0000f6d6, 0x00010000, 0x0000d32d].flatMap { number($0, 4) }[...]
        return header + number(1, 4) + Array("A2B0".utf8) + number(144, 4) + number(table.count, 4) + table
    }

    private func pixels(_ writer: TIFFWriter, width: Int? = nil) throws -> [UInt8] {
        let picture = try XCTUnwrap(TIFFPicture(writer.file, page: 0))
        return try XCTUnwrap(picture.premultipliedBGRA(width: width ?? picture.width, height: 1, isTurned: false, isCancelled: { false }, jpeg: { _, _, _ in nil }))
    }

    private func pictures(_ profile: [UInt8]?, depth: Int) throws -> [[UInt8]] {
        func samples(_ values: [UInt8]) -> [UInt8] { depth == 8 ? values : values.flatMap { [$0, $0] } }
        var tiff = TIFFWriter(inks.count, 1, bits: depth, samples: 4, photometric: 5, cells: [samples(inks.flatMap { $0 })])
        let planes = (0 ..< 4).map { channel in samples(inks.map { 255 - $0[channel] }) }
        var psd = PhotoshopWriter(width: inks.count, height: 1, mode: 4, depth: depth, planes: planes)
        if let profile {
            tiff.fields[34675] = profile.map(Int.init)
            psd.resources = [(1039, profile)]
        }
        let picture = try XCTUnwrap(PhotoshopPicture(psd.file))
        let row = picture.premultipliedBGRA(width: inks.count, height: 1, isTurned: false, isCancelled: { false })
        return try [pixels(tiff), XCTUnwrap(row)]
    }

    func testBothTableWidthsMatchICCLabInTIFFAndPhotoshop() throws {
        let expected = try pixels(TIFFWriter(inks.count, 1, samples: 3, photometric: 9, cells: [lab]))
        for bytes in [1, 2] {
            for depth in [8, 16] {
                for (index, row) in try pictures(profile(bytes), depth: depth).enumerated() {
                    XCTAssertEqual(row.count, expected.count)
                    let error = zip(row, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255
                    XCTAssertLessThanOrEqual(error, 1, "\(index == 0 ? "TIFF" : "PSD") \(depth) mft\(bytes) \(row)")
                }
            }
        }
    }

    func testTIFFConvertsInkBeforePremultiplicationAndScaling() throws {
        var tiff = TIFFWriter(2, 1, samples: 5, photometric: 5, cells: [inks[4] + [128] + inks[2] + [0]])
        tiff.fields[338] = [2]
        tiff.fields[34675] = profile(2).map(Int.init)
        let black = try pixels(TIFFWriter(1, 1, samples: 3, photometric: 9, cells: [Array(lab[12 ..< 15])]))
        let expected = black.map { UInt8((Int($0) * 128 + 127) / 255) }
        XCTAssertEqual(try pixels(tiff), expected + [0, 0, 0, 0])
        XCTAssertEqual(try pixels(tiff, width: 1), expected.map { $0 / 2 })
        tiff.fields[338] = [1]
        tiff.cells = [[0, 0, 0, 128, 128, 0, 0, 0, 0, 0]]
        XCTAssertEqual(try pixels(tiff), expected + [0, 0, 0, 0])
    }

    func testPhotoshopRemovesTheWhiteMatteBeforeApplyingTheInkTable() throws {
        let white: [UInt8] = [255, 255, 255]
        let planes = [white, white, white, [255, 127, 255], [128, 128, 0]]
        let writer = PhotoshopWriter(width: 3, height: 1, mode: 4, planes: planes, resources: [(1039, profile(2)), (1053, [0, 0, 0, 0])])
        let picture = try XCTUnwrap(PhotoshopPicture(writer.file))
        let row = picture.premultipliedBGRA(width: 3, height: 1, isTurned: false, isCancelled: { false })
        let ink = Array(lab.prefix(3)) + Array(lab[12 ..< 15])
        let opaque = try pixels(TIFFWriter(2, 1, samples: 3, photometric: 9, cells: [ink]))
        XCTAssertEqual(row, opaque.map { UInt8((Int($0) * 128 + 127) / 255) } + [0, 0, 0, 0])
    }

    func testRelativeIntentUsesItsOwnTableOrFallsBackToPerceptual() throws {
        var icc = profile(1)
        let expected = try pictures(icc, depth: 8)
        icc[67] = 1
        XCTAssertEqual(try pictures(icc, depth: 8), expected)
        icc[132 ..< 136] = Array("A2B1".utf8)[...]
        XCTAssertEqual(try pictures(icc, depth: 8), expected)
        icc[67] = 0
        XCTAssertEqual(try pictures(icc, depth: 8), try pictures(nil, depth: 8))
    }

    func testUnreadableOrUnsupportedTablesKeepTheUntaggedInkMix() throws {
        let expected = try pictures(nil, depth: 8)
        let valid = profile(2)
        for (index, value) in [(16, 0), (20, 0), (36, 0), (132, 0), (136, 255), (143, 0), (147, 0), (152, 3), (153, 4), (154, 1), (154, 255), (192, 0), (194, 0)] {
            var damaged = valid
            damaged[index] = UInt8(value)
            XCTAssertEqual(try pictures(damaged, depth: 8), expected, "offset \(index)")
        }
        XCTAssertEqual(try pictures(Array(valid.dropLast()), depth: 8), expected)
    }
}
