import DataUsageRules
import Foundation
import PlatformServices
import XCTest

final class StorageUsageCategoryTests: XCTestCase {
    private func rgbColor(_ rgb: UInt32) -> PlatformColor {
        PlatformColor(red: CGFloat((rgb >> 16) & 0xff) / 255, green: CGFloat((rgb >> 8) & 0xff) / 255, blue: CGFloat(rgb & 0xff) / 255, alpha: 1)
    }

    func testCategoryColorsMatchRecordedPalette() {
        let cases: [(StorageUsageCategory, UInt32)] = [
            (.photos, 0x5AC8FA),
            (.videos, 0x3478F6),
            (.files, 0x34C759),
            (.music, 0xFF2D55),
            (.other, 0xC4C4C6),
            (.stickers, 0x5856D6),
            (.avatars, 0xAF52DE),
            (.misc, 0xFF9500),
            (.stories, 0x3478F6),
        ]
        for (category, expectedRGB) in cases {
            XCTAssertEqual(category.color, rgbColor(expectedRGB), "\(category)")
        }
        XCTAssertEqual(StorageUsageCategory(rawValue: 0), .photos)
        XCTAssertEqual(StorageUsageCategory(rawValue: 8), .stories)
        XCTAssertNil(StorageUsageCategory(rawValue: 9))
    }
}
