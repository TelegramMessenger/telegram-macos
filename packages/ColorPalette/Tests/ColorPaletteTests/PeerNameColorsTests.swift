import Colors
import XCTest
@testable import ColorPalette

final class PeerNameColorsTests: XCTestCase {
    private func makeColors(channelBoosts: [Int32: Int32] = [:], groupBoosts: [Int32: Int32] = [:]) -> PeerNameColors {
        PeerNameColors(
            colors: PeerNameColors.defaultSingleColors,
            darkColors: [:],
            displayOrder: [0, 1, 2],
            profileColors: [:],
            profileDarkColors: [:],
            profilePaletteColors: [:],
            profilePaletteDarkColors: [:],
            profileStoryColors: [:],
            profileStoryDarkColors: [:],
            profileDisplayOrder: [],
            nameColorsChannelMinRequiredBoostLevel: channelBoosts,
            nameColorsGroupMinRequiredBoostLevel: groupBoosts
        )
    }

    func testEqualityIncludesBoostLevelRequirements() {
        let base = makeColors(channelBoosts: [1: 2, 3: 4], groupBoosts: [5: 6])
        let identical = makeColors(channelBoosts: [1: 2, 3: 4], groupBoosts: [5: 6])
        let differentChannelValue = makeColors(channelBoosts: [1: 2, 3: 9], groupBoosts: [5: 6])
        let missingChannelKey = makeColors(channelBoosts: [1: 2], groupBoosts: [5: 6])
        let differentGroupValue = makeColors(channelBoosts: [1: 2, 3: 4], groupBoosts: [5: 7])
        let extraGroupKey = makeColors(channelBoosts: [1: 2, 3: 4], groupBoosts: [5: 6, 8: 1])

        XCTAssertTrue(base.isValueEqual(to: identical))
        XCTAssertFalse(base.isValueEqual(to: differentChannelValue))
        XCTAssertFalse(base.isValueEqual(to: missingChannelKey))
        XCTAssertFalse(base.isValueEqual(to: differentGroupValue))
        XCTAssertFalse(base.isValueEqual(to: extraGroupKey))
    }
}
