import Foundation
@testable import ImageDecodeService
import XCTest

final class AppleIconAnswerTests: XCTestCase {
    private let data = Data(count: 400)

    private func answer(_ changes: [Int: Int] = [:]) -> [UInt8] {
        let words = [16, 16, 1, 16, 316, 324, 356]
        return words.indices.flatMap { index in (0 ..< 8).map { UInt8(truncatingIfNeeded: (changes[index] ?? words[index]) >> ($0 * 8)) } }
    }

    func testEveryNumberOfTheAnswerIsCheckedAgainstTheFile() {
        XCTAssertEqual(AppleIcon.pictures(answer() + answer(), in: data)?.count, 2)
        XCTAssertNotNil(AppleIcon.pictures(answer([4: 400, 5: 0, 6: 0]), in: data))
        for (index, values) in [0: [0, -1], 1: [0, -1], 2: [4, 255], 3: [-1, 317, .max], 4: [15, 401, .max, .min], 5: [-1, 357, .max], 6: [323, 401, .max, .min]] {
            for value in values {
                XCTAssertNil(AppleIcon.pictures(answer([index: value]), in: data), "\(index) \(value)")
                XCTAssertNil(AppleIcon.pictures(answer() + answer([index: value]), in: data), "\(index) \(value)")
            }
        }
    }

    func testACutAnswerIsRefused() {
        let whole = answer() + answer()
        for count in 0 ..< whole.count where count != 56 { XCTAssertNil(AppleIcon.pictures(Array(whole.prefix(count)), in: data), "\(count)") }
        XCTAssertNil(AppleIcon.pictures(whole + [0], in: data))
    }
}
