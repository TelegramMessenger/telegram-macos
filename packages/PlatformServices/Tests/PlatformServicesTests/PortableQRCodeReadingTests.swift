import XCTest
@testable import PlatformServices

final class PortableQRCodeReadingTests: XCTestCase {
    private let reader = HeadlessPlatform().qrCodes
    private let link = "https://t.me/telegram"

    private func code(_ text: String, _ version: Int = 3, level: Int = 0, mask: Int = 2) throws -> QRCodeDrawing {
        try QRCodeDrawing([.bytes(Array(text.utf8))], version: XCTUnwrap(QRCodeVersion(version)), level: level, mask: mask)
    }

    private func texts(_ painting: QRCodePainting, noise: Int = 0) throws -> [String] {
        try reader.codes(in: XCTUnwrap(painting.image(noise: noise))).map(\.text)
    }

    private func digest(_ codes: [QRCodeDrawing]) -> UInt32 {
        codes.reduce(0x811C_9DC5) { $1.modules.reduce($0) { ($0 ^ ($1 ? 1 : 0)) &* 0x0100_0193 } }
    }

    func testCorrectsTheExampleOfTheStandard() {
        let data: [UInt8] = [0x10, 0x20, 0x0C, 0x56, 0x61, 0x80, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11, 0xEC, 0x11]
        let block = data + [0xA5, 0x24, 0xD4, 0xC1, 0xED, 0x36, 0xC7, 0x87, 0x2C, 0x55]
        XCTAssertEqual(QRCodeDrawing.codewords(QRCodeDrawing.content([.digits("01234567")], version: 1), count: 16), data)
        XCTAssertEqual(data + QRCodeDrawing.check(data, length: 10), block)
        XCTAssertEqual(QRCodeMessage(data, version: 1)?.text, "01234567")
        var damaged = block
        for (errors, place) in [25, 0, 7, 16, 11].enumerated() {
            XCTAssertEqual(QRCodeCorrection.corrected(damaged, checkLength: 10, maximumErrors: 4), block, "\(errors)")
            damaged[place] ^= UInt8(0x55 + errors)
        }
        XCTAssertNil(QRCodeCorrection.corrected(damaged, checkLength: 10, maximumErrors: 4))
    }

    func testReadsEveryVersionAndLevelAsAnotherEncoderDrawsThem() throws {
        for (level, expected) in ([0x416C_F7B9, 0xF4FB_C377, 0x3BB3_8F25, 0x7BA7_93F1] as [UInt32]).enumerated() {
            var codes: [QRCodeDrawing] = []
            for number in 1 ... 40 {
                let version = try XCTUnwrap(QRCodeVersion(number)), blocks = version.blocks(level), across = version.centers.count
                let free = (16 * number + 128) * number + 64 - (number == 1 ? 0 : (25 * across - 10) * across - 55) - (number < 7 ? 0 : 36)
                let count = (free / 8 - blocks.count * blocks.checkLength - (number < 10 ? 2 : 3)) * 3 / 4
                let bytes = (0 ..< count).map { UInt8(truncatingIfNeeded: $0 * 7 + number) }
                let code = QRCodeDrawing([.bytes(bytes)], version: version, level: level, mask: number % 8)
                XCTAssertEqual(version.message(in: code.modules)?.bytes, bytes, "\(number) \(level)")
                codes.append(code)
            }
            XCTAssertEqual(digest(codes), expected, "\(level)")
        }
    }

    func testReadsMixedContentWithEveryMask() throws {
        let parts: [QRCodeDrawing.Part] = [
            .digits("31415926535"), .letters("LOOM: $%*+-./9"), .letters("QR7"), .characters([0x0D9F, 0x1AAA]), .bits(0x71A, count: 12), .bytes(Array("Щ€😀".utf8)), .digits("7"),
        ]
        var codes: [QRCodeDrawing] = []
        for number in [9, 10, 26, 27] {
            let version = try XCTUnwrap(QRCodeVersion(number))
            for mask in 0 ..< 8 {
                let code = QRCodeDrawing(parts, version: version, level: 3, mask: mask)
                XCTAssertEqual(version.message(in: code.modules)?.text, "31415926535LOOM: $%*+-./9QR7点茗Щ€😀7", "\(number) \(mask)")
                codes.append(code)
            }
        }
        XCTAssertEqual(digest(codes), 0x27F7_2673)
    }

    func testReadsEncodingsAndMarks() {
        let cases: [([QRCodeDrawing.Part], String?)] = [
            ([], ""), ([.digits("0"), .digits("00"), .digits("007")], "000007"),
            ([.bytes([0x63, 0x61, 0x66, 0xE9])], "café"), ([.bytes(Array("café".utf8))], "café"),
            ([.bytes([0xC3]), .digits("1"), .bytes([0xA9])], "Ã1©"), ([.bytes([0xC3]), .bytes([0xA9])], "é"),
            ([.bits(0x703, count: 12), .bytes(Array("é".utf8))], "Ã©"), ([.bits(0x704, count: 12), .bytes([0xB1])], "ą"),
            ([.bits(0x714, count: 12), .bytes([0x93, 0x5F])], "点"), ([.bits(0x715, count: 12), .bytes([0xB9])], "ą"),
            ([.bits(0x716, count: 12), .bytes([0xCF, 0xF0])], "Пр"), ([.bits(0x717, count: 12), .bytes([0x80])], "€"),
            ([.bits(0x71B, count: 12), .bytes([0x41])], "A"), ([.bits(0x7801A, count: 20), .bytes(Array("é".utf8))], "é"),
            ([.bits(0x7C0001A, count: 28), .bytes(Array("é".utf8))], "é"),
            ([.bits(0x716, count: 12), .bytes([0xCF]), .bits(0x71A, count: 12), .bytes(Array("é".utf8)), .characters([0x0D9F])], "Пé点"),
            ([.bits(5, count: 4), .letters("10%%5%"), .bytes([0x25])], "10%5\u{1D}%"), ([.bits(0x925, count: 12), .letters("A%B")], "A\u{1D}B"),
            ([.letters("A%%B")], "A%%B"), ([.bits(0x31234, count: 20), .digits("12")], "12"),
            ([.bits(0x71A, count: 12), .bytes([0xE9])], nil), ([.bits(0x71B, count: 12), .bytes([0xE9])], nil),
            ([.bits(0x71E, count: 12), .bytes([0x41])], nil), ([.bits(0x7E0, count: 12)], nil),
            ([.bits(0b1_0000_0000_1111_1110_1000, count: 24)], nil), ([.bits(0b10_0000_0001_0111_1110_1001, count: 24)], nil),
            ([.bits(0b10_0000_0000_1101_101, count: 19)], nil), ([.bits(0x7034FF, count: 24)], nil), ([.bits(0x7038FF, count: 24)], nil),
            ([.bits(13, count: 4)], nil), ([.digits("5"), .bits(6, count: 4)], nil),
        ]
        for (index, (parts, text)) in cases.enumerated() {
            let data = QRCodeDrawing.codewords(QRCodeDrawing.content(parts, version: 5), count: 40)
            XCTAssertEqual(QRCodeMessage(data, version: 5)?.text, text, "\(index)")
        }
        XCTAssertNil(QRCodeMessage([0x40], version: 1))
        XCTAssertEqual(QRCodeMessage([], version: 1)?.text, "")
    }

    func testFollowsTurnedTiltedAndMirroredCodes() throws {
        for (version, turn, tilt, module, isMirrored) in [
            (2, 0.0, 0.0, 6.0, false), (3, 90, 0, 3, false), (3, 180, 0, 3, true), (3, 270, 0, 4, true), (3, 33, 0, 4, false),
            (7, 12, 40, 4, false), (12, 200, 30, 3, true), (3, -70, 50, 6, false), (25, 17, 35, 3, false), (40, 45, 40, 3, false),
        ] {
            let label = "\(version) \(turn) \(tilt)", drawing = try code(link, version), size = Double(drawing.size), side = size * module * 1.6
            let pose = QRCodePose(center: SIMD2(side, side) / 2, module: module, turn: turn, tilt: tilt, distance: size * 1.5, isMirrored: isMirrored)
            var painting = QRCodePainting(width: Int(side), height: Int(side))
            painting.add(drawing, pose)
            let found = try reader.codes(in: XCTUnwrap(painting.image())), accuracy = tilt > 0 || turn.truncatingRemainder(dividingBy: 90) == 0 ? 0.6 : 0.15
            XCTAssertEqual(found.map(\.text), [link], label)
            XCTAssertEqual(found.map(\.bytes), [Data(link.utf8)], label)
            guard let code = found.first else { continue }
            for (corner, x, y) in [(code.topLeft, -0.5, -0.5), (code.topRight, 0.5, -0.5), (code.bottomLeft, -0.5, 0.5), (code.bottomRight, 0.5, 0.5)] {
                let place = pose.place(x * size, y * size)
                XCTAssertEqual(Double(corner.x) * Double(painting.width), place.x, accuracy: accuracy, label)
                XCTAssertEqual((1 - Double(corner.y)) * Double(painting.height), place.y, accuracy: accuracy, label)
            }
        }
    }

    func testFollowsBentPaper() throws {
        for (version, turn, module, bend, dark, light) in [(2, 0.0, 4.0, 0.5, 30.0, 220.0), (7, 20, 4, 0.6, 220, 30), (25, 0, 3, 0.6, 30, 220), (40, 75, 3, 0.35, 30, 220)] {
            let drawing = try code(link, version), side = Double(drawing.size) * module * 1.5
            var painting = QRCodePainting(width: Int(side), height: Int(side), ground: light)
            painting.add(drawing, QRCodePose(center: SIMD2(side, side) / 2, module: module, turn: turn), dark: dark, light: light, bend: bend)
            XCTAssertEqual(try texts(painting), [link], "\(version)")
        }
    }

    func testReadsBlurredFaintNoisySmallAndInvertedCodes() throws {
        let drawing = try code(link)
        for (label, module, dark, light, softness, noise) in [
            ("blurred", 5.0, 30.0, 220.0, 8.0, 0), ("faint", 4, 110, 140, 1, 0), ("noisy", 5, 30, 220, 1, 90), ("large and noisy", 12, 30, 220, 1, 150),
            ("small", 1.75, 30, 220, 1, 0), ("inverted", 4, 220, 30, 1, 0),
        ] {
            let side = max(100, Double(drawing.size) * module * 1.6)
            var painting = QRCodePainting(width: Int(side), height: Int(side), ground: light)
            painting.add(drawing, QRCodePose(center: SIMD2(side, side) / 2, module: module, turn: 20), dark: dark, light: light, softness: softness)
            XCTAssertEqual(try texts(painting, noise: noise), [link], label)
        }
        for (dark, light) in [(0.0, 255.0), (255, 0)] {
            var painting = QRCodePainting(width: drawing.size * 4, height: drawing.size * 4)
            painting.add(drawing, QRCodePose(center: SIMD2(58, 58)), dark: dark, light: light)
            XCTAssertEqual(try texts(painting), [link], "without a margin")
        }
        var painting = QRCodePainting()
        painting.add(drawing)
        for index in painting.gray.indices { painting.gray[index] *= 0.15 + 0.85 * Double(index % painting.width) / Double(painting.width) }
        XCTAssertEqual(try texts(painting), [link], "in a shadow")
    }

    func testReadsTransparentAndColouredCodes() throws {
        var painting = QRCodePainting(ground: 255)
        painting.add(try code(link), dark: 0, light: 255)
        let transparent = painting.gray.flatMap { [0, 0, 0, UInt8(255 - $0)] }, blue = painting.gray.flatMap { [UInt8($0), UInt8($0 * 0.8 + 40), 230, 255] }
        for pixels in [transparent, blue] { XCTAssertEqual(try reader.codes(in: XCTUnwrap(QRCodePainting.image(240, 240, pixels))).map(\.text), [link]) }
    }

    func testRepairsDamagedCodes() throws {
        for (version, level, share) in [(3, 2, 0.12), (8, 2, 0.09), (8, 3, 0.07), (8, 0, 0.04), (8, 1, 0.02)] {
            var drawing = try code(link, version, level: level), painting = QRCodePainting(width: 280, height: 280)
            let side = Int((Double(drawing.size * drawing.size) * share).squareRoot()), start = drawing.size / 2 + 1
            for index in 0 ..< side * side { drawing.modules[(start + index / side) * drawing.size + start + index % side] = true }
            painting.add(drawing, QRCodePose(center: SIMD2(140, 140), turn: 5))
            XCTAssertEqual(try texts(painting), [link], "\(version) \(level)")
        }
    }

    func testRefusesRepairsThatSmallCodesCannotProve() throws {
        let version = try XCTUnwrap(QRCodeVersion(1))
        var damaged = QRCodeDrawing([.digits("12345")], version: version, level: 1, mask: 3).modules
        for (count, row) in [20, 16, 12].enumerated() {
            XCTAssertEqual(version.message(in: damaged)?.text, "12345", "\(count)")
            damaged[row * version.size + 20].toggle()
        }
        XCTAssertNil(version.message(in: damaged))
    }

    func testAcceptsThreeWrongBitsInTheFormat() throws {
        let version = try XCTUnwrap(QRCodeVersion(7)), size = version.size
        var damaged = try code(link, 7, mask: 5).modules
        for (count, x) in [0, 2, 4, 5].enumerated() {
            XCTAssertEqual(version.message(in: damaged)?.text, link, "\(count)")
            for place in [8 * size + x, 8 * size + size - 1 - count] { damaged[place].toggle() }
        }
        XCTAssertNil(version.message(in: damaged))
        XCTAssertNil(QRCodeVersion(0))
        XCTAssertNil(QRCodeVersion(41))
    }

    func testReadsEveryCodeOfAPictureOnceAndStopsAt64() throws {
        for (columns, rows, count) in [(3, 2, 6), (10, 7, 64)] {
            var painting = QRCodePainting(width: columns * 84, height: rows * 84), expected: Set<String> = []
            for index in 0 ..< columns * rows {
                let center = SIMD2(Double(index % columns), Double(index / columns)) * 84 + 42
                expected.insert("code \(index)")
                painting.add(try code("code \(index)", 1, mask: index % 8), QRCodePose(center: center, module: 2.5, turn: Double(index * 13)))
            }
            let found = try texts(painting)
            XCTAssertEqual(found.count, count)
            XCTAssertEqual(Set(found).count, count)
            XCTAssertTrue(expected.isSuperset(of: found))
        }
    }

    func testReducesHugePictures() throws {
        let drawing = try code(link), width = 5200, height = 3400, left = 4000, top = 3000, module = 12
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0 ..< drawing.size * module {
            for x in 0 ..< drawing.size * module where drawing.modules[y / module * drawing.size + x / module] {
                for channel in 0 ..< 3 { pixels[((top + y) * width + left + x) * 4 + channel] = 0 }
            }
        }
        let image = try XCTUnwrap(QRCodePainting.image(width, height, pixels))
        XCTAssertLessThan(QRCodePicture.levels(of: image).reduce(0) { $0 + $1.gray.count }, width * height / 16)
        let found = reader.codes(in: image), corner = try XCTUnwrap(found.first).bottomRight
        XCTAssertEqual(found.map(\.text), [link])
        XCTAssertEqual(Double(corner.x) * Double(width), Double(left + drawing.size * module), accuracy: 3)
        XCTAssertEqual((1 - Double(corner.y)) * Double(height), Double(top + drawing.size * module), accuracy: 3)
    }

    func testFindsNothingInOtherPictures() throws {
        for (width, height) in [(1, 1), (20, 400), (21, 21), (64, 1), (300, 21)] {
            for value in [0, 255] as [UInt8] {
                XCTAssertEqual(try reader.codes(in: XCTUnwrap(QRCodePainting.image(width, height, [UInt8](repeating: value, count: width * height * 4)))), [], "\(width) \(height)")
            }
        }
        var board = QRCodePainting(width: 300, height: 300), random = QRCodeRandom()
        for index in board.gray.indices { board.gray[index] = (index % 300 / 7 + index / 2100) % 2 == 0 ? 0 : 255 }
        XCTAssertEqual(try texts(board), [])
        var empty = QRCodePainting()
        try empty.add(code("", 1))
        XCTAssertEqual(try texts(empty), [])
        XCTAssertEqual(try texts(QRCodePainting(ground: 128), noise: 120), [])
        for _ in 0 ..< 3000 {
            let version = try XCTUnwrap(QRCodeVersion(random.next(8) == 0 ? random.next(40) + 1 : random.next(6) + 1))
            XCTAssertNil(version.message(in: (0 ..< version.size * version.size).map { _ in random.next(2) == 0 }))
            _ = QRCodeMessage((0 ..< random.next(60)).map { _ in UInt8(random.next(256)) }, version: version.number)
        }
    }

    func testOddDimensionsAlphaAndSpreadBoundaries() throws {
        let drawing = try code(link)
        for (width, height) in [(117, 117), (123, 119), (125, 131)] {
            var painting = QRCodePainting(width: width, height: height, ground: 240)
            painting.add(drawing, QRCodePose(center: SIMD2(Double(width), Double(height)) / 2, module: 3.5, turn: 7), dark: 20, light: 240)
            XCTAssertEqual(try texts(painting), [link], "\(width)x\(height)")
            var alphaPixels = [UInt8](repeating: 0, count: width * height * 4)
            for i in 0 ..< width * height {
                let g = UInt8(clamping: Int(painting.gray[i]))
                let o = i * 4
                if (i & 3) == 1 {
                    let a: UInt8 = 180
                    let premul = UInt8((Int(g) * Int(a)) / 255)
                    alphaPixels[o] = premul; alphaPixels[o + 1] = premul; alphaPixels[o + 2] = premul; alphaPixels[o + 3] = a
                } else {
                    alphaPixels[o] = g; alphaPixels[o + 1] = g; alphaPixels[o + 2] = g; alphaPixels[o + 3] = 255
                }
            }
            let image = try XCTUnwrap(QRCodePainting.image(width, height, alphaPixels))
            XCTAssertEqual(reader.codes(in: image).map(\.text), [link], "mixed alpha \(width)x\(height)")
        }
        XCTAssertEqual(QRCodePicture.spread([5], width: 1, center: 2), [80])
        XCTAssertEqual(QRCodePicture.spread([1, 2, 3], width: 3, center: 1), [12, 18, 24])
        XCTAssertEqual(QRCodePicture.spread([1, 2, 3], width: 1, center: 1), [12, 18, 24])
    }

    func testCorrectionHandlesUpToFifteenErrorsAndBoundaries() {
        let data = (0 ..< 15).map { UInt8(($0 * 17 + 3) & 0xFF) }
        let check = QRCodeDrawing.check(data, length: 30)
        let block = data + check
        XCTAssertEqual(QRCodeCorrection.corrected(block, checkLength: 30, maximumErrors: 15), block)
        for errorCount in 1 ... 15 {
            var damaged = block
            for k in 0 ..< errorCount {
                let pos = k == 0 ? 0 : (k == errorCount - 1 ? block.count - 1 : k * 2)
                damaged[pos] ^= UInt8(0x21 + k * 7)
            }
            XCTAssertEqual(QRCodeCorrection.corrected(damaged, checkLength: 30, maximumErrors: 15), block, "errors=\(errorCount)")
        }
        var tooMany = block
        for k in 0 ..< 16 { tooMany[k * 2] ^= UInt8(0x11 + k) }
        XCTAssertNil(QRCodeCorrection.corrected(tooMany, checkLength: 30, maximumErrors: 15))
    }
}
