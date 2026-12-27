import Foundation
import ImageDecodeTIFF
import XCTest

final class TIFFPictureTests: XCTestCase {
    private func pixels(_ file: [UInt8], page: Int = 0, width: Int? = nil, height: Int? = nil, isTurned: Bool = false, jpeg: ([UInt8], Int, Int) -> [UInt8]? = { _, _, _ in nil }) -> [UInt8]? {
        guard let picture = TIFFPicture(file, page: page), var pixels = picture.premultipliedBGRA(width: width ?? picture.width, height: height ?? picture.height, isTurned: isTurned, isCancelled: { false }, jpeg: jpeg) else { return nil }
        for index in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(index, index + 2) }
        return pixels
    }

    private func reds(_ file: [UInt8], page: Int = 0) -> [UInt8]? {
        pixels(file, page: page).map { pixels in stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] } }
    }

    private func gray(_ width: Int, _ values: [UInt8], tags: [Int: [Int]] = [:]) -> TIFFWriter {
        var writer = TIFFWriter(width, values.count / width, cells: [values])
        writer.fields.merge(tags) { $1 }
        return writer
    }

    func testPicturesOfOtherWritersEqualWhatImageIOShows() throws {
        for (name, file, expected) in TIFFSample.pictures {
            let found = try XCTUnwrap(pixels(file), name)
            XCTAssertEqual(found.count, expected.count, name)
            XCTAssertLessThanOrEqual(zip(found, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 2, name)
        }
        for (name, file) in TIFFSample.faxes {
            let found = try XCTUnwrap(reds(file), name)
            for (y, row) in TIFFSample.faxRows.enumerated() { XCTAssertEqual(found[y * 41 ..< y * 41 + 41].map { $0 == 0 ? "#" : "." }.joined(), row, "\(name) \(y)") }
        }
    }

    func testSamplesOfEveryDepthInBothByteOrders() {
        for isLittleEndian in [true, false] {
            func check(_ bits: Int, _ bytes: [UInt8], _ expected: [UInt8], photometric: Int = 1, line: UInt = #line) {
                var writer = TIFFWriter(expected.count, 1, bits: bits, photometric: photometric, cells: [bytes])
                writer.isLittleEndian = isLittleEndian
                XCTAssertEqual(reds(writer.file), expected, "\(bits)", line: line)
            }
            check(1, [0b1010_0101], [255, 0, 255, 0, 0, 255, 0, 255])
            check(1, [0b1010_0101], [0, 255, 0, 255, 255, 0, 255, 0], photometric: 0)
            check(2, [0b0001_1011], [0, 85, 170, 255])
            check(4, [0x01, 0x8f], [0, 17, 136, 255])
            check(8, [0, 10, 200], [255, 245, 55], photometric: 0)
            check(12, [0x00, 0x80, 0x09, 0x80, 0x0f], [0, 1, 128])
            check(12, [0x00, 0x0f, 0xff], [255, 0], photometric: 0)
            check(16, isLittleEndian ? [128, 0, 129, 0, 0xff, 0x7f, 0xff, 0xff] : [0, 128, 0, 129, 0x7f, 0xff, 0xff, 0xff], [0, 1, 127, 255])
        }
        XCTAssertEqual(reds(gray(8, [0x17], tags: [258: [1], 266: [2], 257: [1]]).file), nil)
        var reversed = TIFFWriter(8, 1, bits: 1, cells: [[0x17]])
        reversed.fields[266] = [2]
        XCTAssertEqual(reds(reversed.file), [255, 255, 255, 0, 255, 0, 0, 0])
    }

    func testTwelveBitRowsStartOnAByteBoundary() throws {
        let rows = [[0, 4095, 0, 4095, 0, 2048, 1024, 3072, 0], [4095, 4095, 4095, 0, 0, 0, 0, 2048, 4095]]
        let expected: [UInt8] = [0, 255, 0, 255, 255, 0, 128, 255, 64, 191, 0, 255, 255, 255, 255, 255, 0, 0, 0, 255, 0, 128, 255, 255]
        func bytes(_ values: [Int]) -> [UInt8] { packed(values.map { ($0, 12) }) }
        let chunky = TIFFWriter(3, 2, bits: 12, samples: 3, photometric: 2, cells: [rows.flatMap(bytes)])
        XCTAssertEqual(pixels(chunky.file), expected)
        let planes = (0 ..< 3).map { c in rows.flatMap { bytes([$0[c], $0[c + 3], $0[c + 6]]) } }
        var planar = TIFFWriter(3, 2, bits: 12, samples: 3, photometric: 2, cells: planes)
        planar.fields[284] = [2]
        XCTAssertEqual(pixels(planar.file), expected)
        let picture = try XCTUnwrap(TIFFPicture(planar.file, page: 0))
        XCTAssertNil(picture.premultipliedBGRA(width: 3, height: 2, isTurned: false, isCancelled: { true }, jpeg: { _, _, _ in nil }))
    }

    func testTwelveBitStripsAndUnsupportedCombinations() {
        let strips = TIFFWriter(3, 2, bits: 12, compression: 32773, rows: 1, cells: [[2, 0xff, 0xf8, 0x00], [4, 0x40, 0x08, 0x00, 0xff, 0xf0]])
        XCTAssertEqual(reds(strips.file), [255, 128, 0, 64, 128, 255])
        for tags in [[259: [5], 317: [2]], [339: [2]], [262: [3]], [277: [2], 338: [1]], [259: [7]]] {
            var writer = TIFFWriter(2, 1, bits: 12, cells: [[0, 0, 0]])
            writer.fields.merge(tags) { $1 }
            XCTAssertNil(TIFFPicture(writer.file, page: 0))
        }
    }

    func testAPictureLooksTheSameHoweverItsSamplesAreStored() {
        let width = 7, height = 5
        for (samples, photometric) in [(1, 0), (1, 1), (3, 2), (4, 5)] {
            let values = (0 ..< width * height * samples).map { UInt8(truncatingIfNeeded: $0 * 37 + $0 / 9) }
            var differences = values
            for index in values.indices where index % (width * samples) >= samples { differences[index] = values[index] &- values[index - samples] }
            let rowBytes = width * samples, stored = (0 ..< height).flatMap { row -> [UInt8] in [UInt8(rowBytes - 1)] + values[row * rowBytes ..< (row + 1) * rowBytes] }
            var predicted = TIFFWriter(width, height, samples: samples, photometric: photometric, compression: 5, cells: [packed([(256, 9)] + differences.flatMap { [(Int($0), 9), (256, 9)] })])
            predicted.fields[317] = [2]
            var wide = TIFFWriter(width, height, bits: 16, samples: samples, photometric: photometric, cells: [values.flatMap { [$0, $0] }])
            wide.fields[258] = [Int](repeating: 16, count: samples)
            var planes = TIFFWriter(width, height, samples: samples, photometric: photometric, cells: (0 ..< samples).map { sample in stride(from: sample, to: values.count, by: samples).map { values[$0] } })
            planes.fields[284] = [2]
            let plain = TIFFWriter(width, height, samples: samples, photometric: photometric, cells: [values]), packs = TIFFWriter(width, height, samples: samples, photometric: photometric, compression: 32773, cells: [stored])
            for size in [(7, 5), (3, 2), (1, 1)] {
                let expected = pixels(plain.file, width: size.0, height: size.1)
                XCTAssertNotNil(expected)
                for (name, writer) in [("packed", packs), ("predicted", predicted), ("16 bits", wide), ("planes", planes)] {
                    XCTAssertEqual(pixels(writer.file, width: size.0, height: size.1), expected, "\(name) \(samples) \(size)")
                }
            }
        }
    }

    func testCIELabAndICCLabGiveTheSameColors() throws {
        let cie = TIFFWriter(2, 1, samples: 3, photometric: 8, cells: [[128, 226, 45, 200, 213, 240]])
        let icc = TIFFWriter(2, 1, samples: 3, photometric: 9, cells: [[128, 98, 173, 200, 85, 112]])
        let wide = TIFFWriter(2, 1, bits: 16, samples: 3, photometric: 8, cells: [[128, 128, 0, 226, 0, 45, 200, 200, 0, 213, 0, 240]])
        var planes = TIFFWriter(2, 1, bits: 16, samples: 3, photometric: 9, cells: [[128, 0, 200, 0], [98, 0, 85, 0], [173, 0, 112, 0]])
        planes.fields[284] = [2]
        planes.isLittleEndian = false
        let expected: [UInt8] = [82, 132, 32, 255, 14, 216, 222, 255]
        let found = try XCTUnwrap(pixels(cie.file))
        XCTAssertEqual(found.count, expected.count)
        XCTAssertLessThanOrEqual(zip(found, expected).map { abs(Int($0) - Int($1)) }.max() ?? 255, 1)
        for writer in [icc, wide, planes] { XCTAssertEqual(pixels(writer.file), found) }
        planes.cells = [[255, 0, 255, 255], [73, 0, 73, 0], [112, 0, 112, 0]]
        let white = try XCTUnwrap(pixels(planes.file))
        XCTAssertEqual(white.prefix(4), white.suffix(4))
    }

    func testLabRequiresThreeFullSamplesOutsideJPEG() {
        for model in [8, 9] {
            for (bits, samples, compression) in [(4, 3, 1), (8, 2, 1), (8, 4, 1), (8, 3, 7)] {
                let writer = TIFFWriter(1, 1, bits: bits, samples: samples, photometric: model, compression: compression, cells: [[0, 0, 0, 0]])
                XCTAssertNil(TIFFPicture(writer.file, page: 0))
            }
        }
    }

    func testAlphaIsReadAsOnTheMac() {
        let color: [UInt8] = [200, 100, 50, 128]
        for (extra, expected) in [([1], [128, 100, 50, 128]), ([2], [100, 50, 25, 128]), ([0], [100, 50, 25, 128]), (nil, [100, 50, 25, 128])] as [([Int]?, [UInt8])] {
            var writer = TIFFWriter(1, 1, samples: 4, photometric: 2, cells: [color])
            writer.fields[338] = extra
            XCTAssertEqual(pixels(writer.file), expected)
            XCTAssertEqual(TIFFPicture(writer.file, page: 0)?.hasAlpha, true)
            writer.fields[284] = [2]
            writer.cells = color.map { [$0] }
            XCTAssertEqual(pixels(writer.file), [200, 100, 50, 255])
        }
        var several = TIFFWriter(1, 1, samples: 5, photometric: 2, cells: [color + [9]])
        XCTAssertEqual(pixels(several.file), [200, 100, 50, 255])
        several.fields[338] = [2, 0]
        XCTAssertEqual(pixels(several.file), [100, 50, 25, 128])
        several.fields[338] = [2]
        XCTAssertNil(pixels(several.file))
        XCTAssertEqual(pixels(TIFFWriter(1, 1, samples: 4, photometric: 5, cells: [[255, 0, 128, 51]]).file), [0, 204, 102, 255])
    }

    func testWhiteIsZeroIsNotTurnedAroundNextToAlpha() {
        for (extra, expected) in [([2], [28, 28, 28, 128]), ([1], [55, 55, 55, 128]), (nil, [28, 28, 28, 128])] as [([Int]?, [UInt8])] {
            var writer = TIFFWriter(1, 1, samples: 2, photometric: 0, cells: [[55, 128]])
            writer.fields[338] = extra
            XCTAssertEqual(pixels(writer.file), expected)
        }
    }

    func testUnequalResolutionChangesTheSizeAsOnTheMac() throws {
        let cases: [(Int, Int, [Int], [Int], Int, [Double]?)] = [(1728, 1100, [204, 1], [98, 1], 2, [1304.04, 1728]), (1728, 1100, [204, 1], [196, 1], 1, [1728, 1144.9]), (1728, 1100, [98, 1], [204, 1], 2, [1728, 528.43]),
                                                               (1728, 1100, [204, 1], [98, 1], 3, [1304.86, 1728]), (200, 300, [14, 10], [1, 1], 2, [142.86, 300]), (200, 300, [72, 1], [100, 1], 2, [277.78, 300]),
                                                               (200, 300, [9, 10], [1, 1], 2, nil), (200, 300, [204, 1], [98, 0], 2, nil), (200, 300, [0, 1], [98, 1], 2, nil), (200, 300, [72, 1], [144, 2], 2, nil)]
        for (width, height, x, y, unit, expected) in cases {
            var writer = TIFFWriter(width, height, bits: 1, cells: [[]])
            writer.fields.merge([282: x, 283: y, 296: [unit]]) { $1 }
            let size = try XCTUnwrap(TIFFPicture(writer.file, page: 0)).correctedSize
            XCTAssertEqual(size == nil, expected == nil, "\(x) \(y)")
            guard let size, let expected else { continue }
            XCTAssertEqual(size.width, expected[0], accuracy: 0.01)
            XCTAssertEqual(size.height, expected[1], accuracy: 0.01)
        }
        for (width, values, size, expected) in [(4, [0, 100, 200, 40], (4, 2), [0, 100, 200, 40, 0, 100, 200, 40]), (1, [0, 100, 200, 40], (4, 2), [50, 50, 50, 50, 120, 120, 120, 120]),
                                                (4, [0, 0, 0, 0, 160, 160, 160, 160], (1, 4), [0, 40, 120, 160])] as [(Int, [UInt8], (Int, Int), [UInt8])] {
            let found = pixels(gray(width, values).file, width: size.0, height: size.1).map { pixels in stride(from: 0, to: 32, by: 4).prefix(expected.count).map { pixels[$0] } }
            XCTAssertEqual(found, expected)
        }
    }

    private func packed(_ codes: [(Int, Int)], isReversed: Bool = false) -> [UInt8] {
        var bytes: [UInt8] = [], place = 0
        for (code, length) in codes {
            for bit in 0 ..< length {
                if place & 7 == 0 { bytes.append(0) }
                let value = isReversed ? code >> bit & 1 : code >> (length - 1 - bit) & 1
                bytes[bytes.count - 1] |= UInt8(value) << UInt8(isReversed ? place & 7 : 7 - place & 7)
                place += 1
            }
        }
        return bytes
    }

    func testOldLZWIsRead() {
        let values = (0 ..< 600).map { UInt8(truncatingIfNeeded: $0 * $0 / 3) }
        var codes = [(256, 9)], next = 257
        for value in values {
            codes.append((Int(value), next < 512 ? 9 : next < 1024 ? 10 : 11))
            next += 1
        }
        XCTAssertEqual(reds(TIFFWriter(20, 30, compression: 5, cells: [packed(codes, isReversed: true)]).file), values)
    }

    func testDeflateRowsStayUntilTheDamage() {
        let stored: [UInt8] = [0x78, 0x01, 0, 4, 0, 0xfb, 0xff, 1, 2, 3, 4]
        XCTAssertEqual(reds(TIFFWriter(2, 2, compression: 8, cells: [stored]).file), [1, 2, 3, 4])
        XCTAssertEqual(reds(TIFFWriter(2, 1, compression: 8, cells: [stored]).file), [1, 2])
        XCTAssertEqual(reds(TIFFWriter(2, 3, compression: 8, cells: [stored + [7]]).file), [1, 2, 3, 4, 0, 0])
    }

    func testAMissingLengthOfASingleStripIsTheRestOfTheFile() {
        for (compression, cell) in [(1, [5, 6, 7, 8]), (32773, [3, 5, 6, 7, 8]), (8, [0x78, 0x01, 1, 4, 0, 0xfb, 0xff, 5, 6, 7, 8])] as [(Int, [UInt8])] {
            var writer = TIFFWriter(2, 2, compression: compression, cells: [cell])
            for length in [[0], []] {
                writer.fields[279] = length
                XCTAssertEqual(reds(writer.file), [5, 6, 7, 8], "\(compression) \(length)")
            }
        }
    }

    func testFaxRowsStartOnBytesOrWords() {
        let white = [UInt8](repeating: 255, count: 16), black = [UInt8](repeating: 0, count: 16)
        for (compression, cell) in [(2, [0xa8, 0x35, 0x05, 0xc0, 0xa8]), (32771, [0xa8, 0, 0x35, 0x05, 0xc0, 0, 0xa8, 0])] as [(Int, [UInt8])] {
            let writer = TIFFWriter(16, 3, bits: 1, photometric: 0, compression: compression, cells: [cell])
            XCTAssertEqual(reds(writer.file), white + black + white, "\(compression)")
            var reversed = TIFFWriter(16, 1, bits: 1, photometric: 0, compression: compression, cells: [[0xac, 0xa0, 0x03, 0]])
            reversed.fields[266] = [2]
            XCTAssertEqual(reds(reversed.file), black, "\(compression)")
            let narrow = TIFFWriter(11, 1, bits: 1, photometric: 0, compression: compression, cells: [[0xbe, 0x30]])
            XCTAssertEqual(reds(narrow.file), [255, 255, 255, 255, 0, 0, 255, 255, 255, 0, 0], "\(compression)")
        }
    }

    func testFaxRowsAreAlignedFromTheStartOfEachStrip() {
        let white = [UInt8](repeating: 255, count: 16), black = [UInt8](repeating: 0, count: 16)
        for (compression, strip) in [(2, [0xa8, 0x35, 0x05, 0xc0]), (32771, [0xa8, 0, 0x35, 0x05, 0xc0, 0])] as [(Int, [UInt8])] {
            let writer = TIFFWriter(16, 4, bits: 1, photometric: 0, compression: compression, rows: 2, cells: [strip + [0], strip])
            XCTAssertEqual(reds(writer.file), white + black + white + black, "\(compression)")
            let truncated = TIFFWriter(18, 1, bits: 1, photometric: 0, compression: compression, cells: [[0x35, 0x02]])
            XCTAssertEqual(reds(truncated.file), [UInt8](repeating: 255, count: 18), "\(compression)")
            XCTAssertNil(TIFFPicture(TIFFWriter(16, 1, compression: compression, cells: [strip]).file, page: 0))
        }
    }

    func testFaxPagesGoOnAfterADamagedLine() {
        let end = (1, 12), line = [(0b1011, 4), (0b11, 2), (0b1000, 4), (0b11, 2)], other = [(0b0111, 4), (0b10, 2), (0b1110, 4)]
        let damaged = [(0b1011, 4), (0b11, 2), (1, 9)], long = [(0b1011, 4), (0b000_0111, 7)]
        let codes = [[end], line, [end], damaged, [end], other, [end], line, other, [end], long, [end], line].flatMap { $0 }
        let rows = reds(TIFFWriter(11, 6, bits: 1, photometric: 0, compression: 3, cells: [packed(codes)]).file).map { reds in (0 ..< 6).map { y in reds[y * 11 ..< y * 11 + 11].map { $0 == 0 ? "#" : "." }.joined() } }
        XCTAssertEqual(rows, ["....##...##", "....##.....", "..###......", "....##...##", "...........", "....##...##"])
    }

    func testRunsThatDoNotMoveAreBounded() {
        for (compression, still, move, isDrawn) in [(4, [(1, 3), (0b0011_0101, 8), (0b00_0011_0111, 10)], [(1, 3), (0b1011, 4), (0b011, 3)], false), (3, [(0b0011_0101, 8), (0b00_0011_0111, 10)], [(0b1011, 4), (0b011, 3)], true)] {
            let drawn: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 0]
            func row(_ count: Int) -> [UInt8]? { reds(TIFFWriter(8, 1, bits: 1, photometric: 0, compression: compression, cells: [packed([[(Int, Int)]](repeating: still, count: count).flatMap { $0 } + move)]).file) }
            XCTAssertEqual(row(20), drawn)
            XCTAssertEqual(row(100), isDrawn ? drawn : [UInt8](repeating: 255, count: 8))
        }
    }

    func testCancellationIsAskedInsideAStrip() {
        let clear = packed([(Int, Int)](repeating: (256, 9), count: 1 << 18)), long = [UInt8](repeating: 0x80, count: 1 << 18)
        let cases = [(5, 8, 1, clear), (32773, 8, 1, long), (3, 1, 1, [UInt8](repeating: 0, count: 1 << 15)), (4, 1, 128, [UInt8](repeating: 0xff, count: 16)),
                     (2, 1, 128, [UInt8](repeating: 0x98, count: 128)), (32771, 1, 128, [UInt8](repeating: 0x98, count: 256))]
        for (compression, bits, height, cell) in cases {
            var calls = 0
            let picture = TIFFPicture(TIFFWriter(8, height, bits: bits, compression: compression, cells: [cell]).file, page: 0)
            XCTAssertNotNil(picture)
            XCTAssertNil(picture?.premultipliedBGRA(width: 1, height: 1, isTurned: false, isCancelled: {
                calls += 1
                return calls >= 4
            }, jpeg: { _, _, _ in nil }), "\(compression)")
        }
    }

    func testMissingAndDamagedStripsStayBlank() {
        var writer = TIFFWriter(2, 3, rows: 1, cells: [[10, 20], [30, 40], [50, 60]])
        writer.fields[273] = [8, 10, 1 << 31]
        XCTAssertEqual(reds(writer.file), [10, 20, 30, 40, 0, 0])
        writer.fields[273] = [8]
        XCTAssertEqual(reds(writer.file), [10, 20, 0, 0, 0, 0])
        XCTAssertEqual(reds(TIFFWriter(4, 2, compression: 32773, rows: 1, cells: [[1, 7, 8, 5, 9], [253, 6]]).file), [7, 8, 0, 0, 6, 6, 6, 6])
        XCTAssertEqual(reds(TIFFWriter(4, 2, compression: 5, rows: 1, cells: [[0x80, 0x01, 0x40, 0x7f], [0xff]]).file)?.prefix(2), [5, 3])
        for compression in [3, 4, 5, 8, 32946, 32773] {
            let isFax = compression < 5
            XCTAssertEqual(reds(TIFFWriter(4, 1, bits: isFax ? 1 : 8, compression: compression, cells: [[]]).file), [0, 0, 0, 0], "\(compression)")
        }
    }

    func testPagesAreCountedAsOnTheMac() {
        let pages = [gray(1, [10]), gray(1, [20]), gray(1, [30], tags: [254: [1]])]
        let file = TIFFWriter.file(pages)
        XCTAssertEqual((0 ..< 4).map { reds(file, page: $0) }, [[10], [20], nil, nil])
        XCTAssertEqual(TIFFPicture(file, page: 1)?.pageCount, 2)
        XCTAssertNil(TIFFPicture(file, page: -1))
        XCTAssertEqual(TIFFPicture(gray(1, [10], tags: [254: [1]]).file, page: 0)?.pageCount, 1)
        for next in [1, file.count - 6, file.count, 1 << 31] { XCTAssertNil(TIFFPicture(TIFFWriter.file(pages, next: next), page: 0), "\(next)") }
        let start = pages[0].file.count - 6 - 12 * 9
        XCTAssertNil(TIFFPicture(TIFFWriter.file([pages[0]], next: start), page: 0))
        XCTAssertNotNil(TIFFPicture(TIFFWriter.file([TIFFWriter](repeating: pages[0], count: 4096)), page: 4095))
        XCTAssertNil(TIFFPicture(TIFFWriter.file([TIFFWriter](repeating: pages[0], count: 4097)), page: 0))
    }

    func testBigTIFFStripsAndTilesInBothByteOrders() throws {
        for little in [true, false] {
            var strips = TIFFWriter(2, 3, rows: 1, cells: [[1, 2], [3, 4], [5, 6]])
            strips.isLittleEndian = little
            strips.fields[282] = [100, 1]
            strips.fields[283] = [200, 1]
            var tiles = TIFFWriter(17, 1, cells: [[UInt8](repeating: 37, count: 256), [UInt8](repeating: 92, count: 256)])
            tiles.fields[322] = [16]
            tiles.fields[323] = [16]
            let pages = [strips, tiles]
            let big = TIFFWriter.file(pages, bigTIFF: true)
            let first = try XCTUnwrap(TIFFPicture(big, page: 0))
            XCTAssertEqual(first.pageCount, 2)
            XCTAssertEqual(first.correctedSize?.height, 2.25)
            XCTAssertEqual(reds(big), [1, 2, 3, 4, 5, 6])
            XCTAssertEqual(reds(big, page: 1), [UInt8](repeating: 37, count: 16) + [92])
            XCTAssertNil(TIFFPicture(big, page: 2))
        }
    }

    func testPagesSkipInterleavedPreviewsAndMasks() {
        let pages = [gray(1, [10]), gray(1, [20], tags: [254: [1]]), gray(1, [30], tags: [254: [4]]), gray(1, [40], tags: [254: [2]])]
        for big in [false, true] {
            let file = TIFFWriter.file(pages, bigTIFF: big)
            XCTAssertEqual(TIFFPicture(file, page: 0)?.pageCount, 2)
            XCTAssertEqual((0 ..< 3).map { reds(file, page: $0) }, [[10], [40], nil])
            XCTAssertEqual(reds(TIFFWriter.file([pages[1]], bigTIFF: big)), [20])
        }
    }

    func testBigTIFFRejectsInvalidSizesLinksAndAddresses() {
        let page = gray(2, [1, 2])
        let file = TIFFWriter.file([page], bigTIFF: true)
        XCTAssertEqual(reds(file), [1, 2])
        for end in 0 ..< file.count { XCTAssertNil(TIFFPicture(Array(file.prefix(end)), page: 0)) }
        let directory = Int(file[8])
        for index in [4, 6, 12, directory + 4, directory + 7, directory + 12, file.count - 1] {
            var bad = file
            bad[index] = 255
            XCTAssertNil(TIFFPicture(bad, page: 0), "byte \(index)")
        }
        for value in [directory, 1 << 32, Int.max, -1] {
            XCTAssertNil(TIFFPicture(TIFFWriter.file([page], next: value, bigTIFF: true), page: 0))
            for tag in [273, 279] {
                var bad = page
                bad.fields[tag] = [value]
                XCTAssertNil(TIFFPicture(TIFFWriter.file([bad], bigTIFF: true), page: 0))
            }
        }
    }

    func testPicturesAreTurnedAfterScaling() {
        let turned: [[UInt8]] = [[1, 2, 3, 4, 5, 6], [3, 2, 1, 6, 5, 4], [6, 5, 4, 3, 2, 1], [4, 5, 6, 1, 2, 3], [1, 4, 2, 5, 3, 6], [4, 1, 5, 2, 6, 3], [6, 3, 5, 2, 4, 1], [3, 6, 2, 5, 1, 4]]
        for (index, expected) in turned.enumerated() {
            let file = gray(3, [1, 2, 3, 4, 5, 6], tags: [274: [index + 1]]).file
            XCTAssertEqual(TIFFPicture(file, page: 0)?.orientation, index + 1)
            XCTAssertEqual(pixels(file, isTurned: true).map { pixels in stride(from: 0, to: 24, by: 4).map { pixels[$0] } }, expected)
            XCTAssertEqual(reds(file), [1, 2, 3, 4, 5, 6])
        }
        XCTAssertEqual(TIFFPicture(gray(1, [1], tags: [274: [9]]).file, page: 0)?.orientation, 1)
        let values = (0 ..< 37 * 23).map { UInt8(truncatingIfNeeded: $0 * $0 / 7) }, file = gray(37, values).file
        for (width, height) in [(1, 1), (10, 6), (36, 22), (37, 5), (19, 23)] {
            let expected = (0 ..< height).flatMap { y in
                (0 ..< width).map { x -> UInt8 in
                    let rows = y * 23 / height ..< (y + 1) * 23 / height, columns = x * 37 / width ..< (x + 1) * 37 / width
                    return UInt8(rows.reduce(0) { sum, row in columns.reduce(sum) { $0 + Int(values[row * 37 + $1]) } } / (rows.count * columns.count))
                }
            }
            XCTAssertEqual(pixels(file, width: width, height: height).map { pixels in stride(from: 0, to: pixels.count, by: 4).map { pixels[$0] } }, expected, "\(width)x\(height)")
        }
        XCTAssertNil(pixels(file, width: 38))
    }

    func testJPEGStripsGetTheirTablesAndColors() {
        let frame: [UInt8] = [0xff, 0xc0, 0, 17, 8, 0, 2, 0, 2, 3, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 0xff, 0xda, 0, 2, 0xff, 0xd9], table: [UInt8] = [0xff, 0xfe, 0, 3, 7], black: [UInt8] = [0, 0, 0, 255]
        for (photometric, transform) in [(2, 0), (6, 1)] as [(Int, UInt8)] {
            var writer = TIFFWriter(2, 5, samples: 3, photometric: photometric, compression: 7, rows: 2, cells: [[0xff, 0xd8] + frame, [0xff, 0xd8] + frame, []]), seen: [[UInt8]] = []
            writer.fields[347] = [0xff, 0xd8] + table.map(Int.init) + [0xff, 0xd9]
            let found = pixels(writer.file) { strip, width, height in
                seen.append(strip)
                return [UInt8](repeating: 40, count: width * height * 4)
            }
            XCTAssertEqual(found, Array((repeatElement([40, 40, 40, 255], count: 8) + [black, black]).joined()))
            XCTAssertEqual(seen.count, 2)
            XCTAssertEqual(seen.first, [0xff, 0xd8, 0xff, 0xee, 0, 14, 0x41, 0x64, 0x6f, 0x62, 0x65, 0, 100, 0, 0, 0, 0, transform] + table + frame)
            writer.fields[256] = [3]
            XCTAssertEqual(pixels(writer.file) { _, _, _ in
                XCTFail("a strip of another width")
                return nil
            }, Array(repeatElement(black, count: 15).joined()))
        }
        XCTAssertNil(pixels(TIFFWriter(2, 2, samples: 4, photometric: 5, compression: 7, cells: [frame]).file))
    }

    func testUnsupportedAndOversizedFilesAreRefused() {
        let plain = gray(4, [UInt8](repeating: 9, count: 16))
        XCTAssertNotNil(pixels(plain.file))
        let refused: [[Int: [Int]]] = [[256: [0]], [257: [65537]], [256: [65536], 257: [65536]], [258: [10]], [258: [14]], [258: [24]], [258: [32], 339: [2]], [259: [2]], [259: [6]], [259: [50000]], [262: [8]], [262: [6]], [262: [4]], [262: [3]],
                                       [277: [0]], [277: [9]], [278: [0]], [284: [3]], [339: [3]], [259: [5], 317: [3]], [259: [5], 317: [2], 258: [4]], [259: [4]],
                                       [322: [15], 323: [16]], [322: [16]], [322: [65536], 323: [65536]], [322: [65536], 323: [16], 257: [65536]]]
        for tags in refused { XCTAssertNil(pixels(gray(4, [UInt8](repeating: 9, count: 16), tags: tags).file), "\(tags)") }
        for tag in [256, 257, 262] {
            var writer = plain
            writer.fields[tag] = nil
            XCTAssertNil(pixels(writer.file), "\(tag)")
        }
        XCTAssertNil(pixels(gray(10000, [UInt8](repeating: 0, count: 10000), tags: [257: [10000], 258: [16, 16, 16, 16], 262: [2], 277: [4]]).file))
        var palette = TIFFWriter(2, 1, bits: 1, photometric: 3, cells: [[0x40]])
        palette.fields[320] = [65535, 0, 0, 65535, 0, 0]
        XCTAssertEqual(pixels(palette.file), [255, 0, 0, 255, 0, 255, 0, 255])
        palette.fields[320] = [1 << 20, 0, 0, 65535, 0, 0]
        XCTAssertNil(pixels(palette.file))
        var tiled = gray(16, [UInt8](repeating: 9, count: 256), tags: [322: [16], 323: [16]])
        let plainBytes = TIFFPicture(tiled.file, page: 0)?.bufferBytes ?? 0
        tiled.fields[266] = [2]
        XCTAssertEqual(TIFFPicture(tiled.file, page: 0)?.bufferBytes, plainBytes + 256)
        for (compression, copies) in [(32773, 1), (5, 2)] {
            tiled.fields[259] = [compression]
            XCTAssertEqual(TIFFPicture(tiled.file, page: 0)?.bufferBytes, plainBytes + tiled.file.count + 256 * copies)
        }
        var shared = TIFFWriter(4, 8, compression: 5, rows: 1, cells: [[UInt8](repeating: 0, count: 400)])
        shared.fields[273] = [Int](repeating: 8, count: 8)
        shared.fields[279] = [Int](repeating: 400, count: 8)
        XCTAssertNil(pixels(shared.file))
        var cancelled = 0
        XCTAssertNil(TIFFPicture(plain.file, page: 0)?.premultipliedBGRA(width: 4, height: 4, isTurned: false, isCancelled: {
            cancelled += 1
            return cancelled == 2
        }, jpeg: { _, _, _ in nil }))
    }

    func testChangedFilesNeverStopTheReader() {
        let random = makeDamageTestRandom(seed: 11)
        var decoded = 0
        let files = TIFFSample.pictures.map(\.file) + TIFFSample.faxes.map(\.1)
        for _ in 0 ..< 3000 {
            var file = files[random(files.count)]
            for _ in 0 ... random(4) { file[random(2) == 0 ? random(file.count) : max(0, file.count - 1 - random(220))] = [0, 1, 0x7f, 0x80, 0xff, UInt8(random(256))][random(6)] }
            if random(8) == 0 { file.removeLast(random(file.count)) }
            guard let picture = TIFFPicture(file, page: random(2)), picture.width * picture.height <= 1 << 14 else { continue }
            let width = 1 + random(picture.width), height = 1 + random(picture.height)
            guard let pixels = picture.premultipliedBGRA(width: width, height: height, isTurned: true, isCancelled: { false }, jpeg: { _, _, _ in nil }) else { continue }
            XCTAssertEqual(pixels.count, width * height * 4)
            decoded += 1
        }
        XCTAssertGreaterThan(decoded, 500)
    }
}
