import XCTest
@testable import PlatformServices

final class PortableQRCodeReadingTests: XCTestCase {
    private let reader = HeadlessPlatform().qrCodes
    private let link = "https://t.me/telegram"

    private func code(_ text: String, _ version: Int = 3, level: Int = 0, mask: Int = 2) throws -> QRCodeDrawing {
        try XCTUnwrap(QRCodeDrawing(Array(text.utf8), version: version, level: level, mask: mask))
    }

    private func texts(_ painting: QRCodePainting, noise: Int = 0) throws -> [String] {
        try reader.codes(in: XCTUnwrap(painting.image(noise: noise))).map(\.text)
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
        var board = QRCodePainting(width: 300, height: 300)
        for index in board.gray.indices { board.gray[index] = (index % 300 / 7 + index / 2100) % 2 == 0 ? 0 : 255 }
        XCTAssertEqual(try texts(board), [])
        var empty = QRCodePainting()
        try empty.add(code("", 1))
        XCTAssertEqual(try texts(empty), [])
        XCTAssertEqual(try texts(QRCodePainting(ground: 128), noise: 120), [])
    }
}
