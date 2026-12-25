import Foundation
import PlatformServices
import XCTest

final class PixelAverageTests: XCTestCase {
    private func naive(_ pixels: [UInt8], from source: (width: Int, height: Int), to target: (width: Int, height: Int), rounded: Bool) -> [UInt8] {
        func span(_ index: Int, _ count: Int, _ length: Int) -> Range<Int> {
            index * length / count ..< max(index * length / count + 1, (index + 1) * length / count)
        }
        return (0 ..< target.width * target.height * 4).map { index in
            let columns = span(index / 4 % target.width, target.width, source.width), rows = span(index / 4 / target.width, target.height, source.height)
            let sum = rows.reduce(0) { sum, y in columns.reduce(sum) { $0 + Int(pixels[(y * source.width + $1) * 4 + index % 4]) } }
            let size = rows.count * columns.count
            return UInt8((sum + (rounded ? size / 2 : 0)) / size)
        }
    }

    private func check(_ pixels: [UInt8], _ source: (width: Int, height: Int), _ target: (width: Int, height: Int), line: UInt = #line) {
        for rounded in [false, true] {
            XCTAssertEqual(PlatformPixels.averaged(pixels, from: source, to: target, rounded: rounded),
                           naive(pixels, from: source, to: target, rounded: rounded), "\(source) \(target) \(rounded)", line: line)
        }
    }

    func testEveryPixelIsTheAverageOfItsCell() {
        var seed: UInt32 = 7
        func next(_ limit: Int) -> Int {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return Int(seed >> 8) % limit
        }
        for round in 0 ..< 60 {
            let source = (width: 1 + next(40), height: 1 + next(40)), target = (width: 1 + next(50), height: 1 + next(50))
            check((0 ..< source.width * source.height * 4).map { _ in round % 3 == 0 ? UInt8(next(2) * 255) : UInt8(next(256)) }, source, target)
        }
    }

    func testSumsNextToAWholeStepKeepTheirStep() {
        for size in 1 ... 300 {
            let sums = [1, size - 1, 254 * size + size - 1, 127 * size + size / 2]
            let pixels = (0 ..< size).flatMap { index in sums.map { UInt8($0 / size + (index < $0 % size ? 1 : 0)) } }
            check(pixels, (width: size, height: 1), (width: 1, height: 1))
            check(pixels, (width: 1, height: size), (width: 1, height: 1))
        }
    }

    func testTallAndWideCellsDoNotOverflow() {
        for source in [(width: 1, height: 257), (width: 1, height: 258), (width: 3, height: 771), (width: 700, height: 2), (width: 90, height: 300)] {
            check([UInt8](repeating: 255, count: source.width * source.height * 4), source, (width: 1, height: 1))
            check([UInt8](repeating: 255, count: source.width * source.height * 4), source, (width: 1, height: 3))
        }
    }

    func testImagesOfOtherSizesUseTheAverageOfTheirCells() throws {
        let bytes = (0 ..< 9 * 7 * 4).map { UInt8($0 * 37 % 256) }
        let image = try XCTUnwrap(PlatformImage(width: 9, height: 7, pixels: PlatformPixels(premultipliedRGBA: (Data([0, 0]) + Data(bytes)).dropFirst(2))))
        for target in [(width: 4, height: 3), (width: 1, height: 1), (width: 9, height: 2), (width: 20, height: 15)] {
            let pixels = try XCTUnwrap(image.pixels(width: target.width, height: target.height))
            XCTAssertEqual([UInt8](pixels.premultipliedRGBA), naive(bytes, from: (width: 9, height: 7), to: target, rounded: false))
        }
    }
}
