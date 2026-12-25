@testable import ContentDigest
import XCTest

final class Curve25519ArithmeticTests: XCTestCase {
    private static let order: [UInt64] = [0x5812631a5cf5d3ed, 0x14def9dea2f79cd6, 0, 1 << 60]
    private static let edges: [[UInt64]] = [
        [0, 0, 0, 0], [1, 0, 0, 0], [2, 0, 0, 0], [.max, .max, .max, .max >> 1], [.max - 18, .max, .max, .max >> 1],
        [.max - 19, .max, .max, .max >> 1], [0, 0, 0, 1 << 62], [.max, 0, .max, 0], [1 << 51, 1 << 38, 1 << 25, 1 << 12],
    ]
    private var generator = SystemRandomNumberGenerator()

    private func words(_ count: Int) -> [UInt64] {
        (0..<count).map { _ in Bool.random(using: &generator) ? .random(in: 0 ... .max, using: &generator) : [0, .max].randomElement(using: &generator)! }
    }

    private func isBelow(_ left: [UInt64], _ right: [UInt64]) -> Bool {
        left.reversed().lexicographicallyPrecedes(right.reversed())
    }

    private func remainder(_ wide: [UInt64]) -> [UInt64] {
        var result: [UInt64] = [0, 0, 0, 0]
        for bit in (0..<wide.count * 64).reversed() {
            var carry = wide[bit / 64] >> UInt64(bit % 64) & 1
            for index in 0..<4 { (result[index], carry) = (result[index] << 1 | carry, result[index] >> 63) }
            guard !isBelow(result, Self.order) else { continue }
            var borrow = false
            for index in 0..<4 {
                let (part, below) = result[index].subtractingReportingOverflow(Self.order[index])
                let (word, belowBorrow) = part.subtractingReportingOverflow(borrow ? 1 : 0)
                (result[index], borrow) = (word, below || belowBorrow)
            }
        }
        return result
    }

    func testReductionMatchesLongDivision() {
        let zeros: [UInt64] = [0, 0, 0, 0]
        var below = Self.order, above = Self.order
        below[0] -= 1
        above[0] += 1
        let wide = [zeros + zeros, Self.order + zeros, below + zeros, above + zeros, zeros + Self.order, [UInt64](repeating: .max, count: 8)]
        for value in wide + (0..<2_000).map({ _ in words(8) }) {
            XCTAssertEqual(Ed25519.reduced(value), remainder(value), "\(value)")
        }
    }

    func testSquaresAndInversesMatchMultiplication() {
        for value in Self.edges + (0..<500).map({ _ in words(4) }) {
            let element = Curve25519Field(words: value)
            XCTAssertEqual(element.squared, element * element, "\(value)")
            XCTAssertEqual((element + element).squared, (element + element) * (element + element), "\(value)")
            XCTAssertEqual((.zero - element).squared, element * element, "\(value)")
            if element != .zero { XCTAssertEqual(element.inverse * element, .one, "\(value)") }
            let small: UInt64 = 121665
            XCTAssertEqual(element.scaled(bySmall: small), element * Curve25519Field(small), "\(value)")
            XCTAssertEqual(element.plus(element).scaled(bySmall: small), (element + element) * Curve25519Field(small), "\(value)")
        }
        let nonZero = Self.edges.map(Curve25519Field.init(words:)).filter { $0 != .zero }
        let inverses = Curve25519Field.batchInverse(nonZero)
        XCTAssertEqual(inverses.count, nonZero.count)
        for (value, inv) in zip(nonZero, inverses) {
            XCTAssertEqual(inv, value.inverse)
            XCTAssertEqual(value * inv, .one)
        }
    }

    func testBothWaysToMultiplyTheBasePointAgree() {
        var scalars: [[UInt64]] = (0..<40).map { [$0, 0, 0, 0] }
        for bit in 0..<256 {
            var scalar: [UInt64] = [0, 0, 0, 0]
            scalar[bit / 64] = 1 << UInt64(bit % 64)
            scalars.append(scalar)
        }
        scalars.append([.max, .max, .max, .max])
        scalars.append([.max, .max, .max, .max >> 1])
        scalars.append([0, 0, 0, 0x8000_0000_0000_0000])
        scalars.append([0x8888_8888_8888_8888, 0x8888_8888_8888_8888, 0x8888_8888_8888_8888, 0x8888_8888_8888_8888])
        for _ in 0..<100 { scalars.append(Ed25519.reduced(words(8))) }
        for scalar in scalars {
            let secret = EdwardsPoint.baseMultiplied(bySecret: scalar).words
            XCTAssertEqual(EdwardsPoint.baseMultiplied(by: scalar, adding: .base, multipliedBy: [0, 0, 0, 0]).words, secret, "\(scalar)")
            XCTAssertEqual(EdwardsPoint.baseMultiplied(by: [0, 0, 0, 0], adding: .base, multipliedBy: scalar).words, secret, "\(scalar)")
        }
    }
}
