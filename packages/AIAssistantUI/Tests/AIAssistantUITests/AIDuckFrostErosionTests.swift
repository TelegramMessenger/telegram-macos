@testable import AIAssistantUI
import Foundation
import XCTest

final class AIDuckFrostErosionTests: XCTestCase {
    private var seed: UInt64 = 5

    private func random(_ count: Int) -> Int {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return Int(seed >> 33) % count
    }

    private func lowestInDisc(_ values: [UInt8], width: Int, height: Int, radius: CGFloat, x: Int, y: Int) -> UInt8 {
        let reach = Int(radius)
        var low = UInt8.max
        for dy in -reach ... reach {
            for dx in -reach ... reach where CGFloat(dx * dx + dy * dy) <= radius * radius {
                guard x + dx >= 0, x + dx < width, y + dy >= 0, y + dy < height else { return 0 }
                low = min(low, values[(y + dy) * width + x + dx])
            }
        }
        return low
    }

    func testEveryPixelIsTheLowestOfItsDisc() {
        for (width, height, radius) in [(1, 1, 1), (16, 9, 1), (17, 33, 1.5), (40, 31, 2.9), (50, 48, 6.75), (31, 70, 15.2), (30, 70, 15.2), (64, 33, 9)] as [(Int, Int, CGFloat)] {
            for kind in 0 ..< 3 {
                let values = (0 ..< width * height).map { _ in
                    UInt8(kind == 0 ? random(256) : random(kind == 1 ? 40 : 400) == 0 ? random(256) : 255)
                }
                let eroded = AIDuckFrost.erode(values, width: width, height: height, radius: radius)
                let expected = (0 ..< width * height).map {
                    lowestInDisc(values, width: width, height: height, radius: radius, x: $0 % width, y: $0 / width)
                }
                XCTAssertEqual(eroded, expected, "\(width) × \(height), radius \(radius), kind \(kind)")
            }
        }
    }

    func testARadiusBelowOnePixelChangesNothing() {
        let values = (0 ..< 60).map { UInt8($0 * 4) }
        XCTAssertEqual(AIDuckFrost.erode(values, width: 10, height: 6, radius: 0.9), values)
    }
}
