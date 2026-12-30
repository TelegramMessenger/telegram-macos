import XCTest
import FeatureNavigation
@testable import PremiumUI

final class PremiumAppActionsTests: XCTestCase {
    func testLimitPreservesUploadSize() {
        for size in [nil, 123] as [Int?] {
            guard case let .uploadFile(result) = PremiumLimitKind.uploadFile(size) else {
                return XCTFail("Expected upload limit")
            }
            XCTAssertEqual(result, size)
        }
    }
}
