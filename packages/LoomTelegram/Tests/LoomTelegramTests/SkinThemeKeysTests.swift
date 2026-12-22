import XCTest
import LoomTelegram

final class SkinThemeKeysTests: XCTestCase {
    private struct Ink: Equatable {
        var hex: UInt32
        var alpha = 1.0
    }

    private func completed(_ colors: [String: Ink], dark: Bool) -> [String: Ink] {
        var result = colors
        LoomSkinThemeKeys.complete(&result, dark: dark, srgb: { Ink(hex: $0) }, faded: { Ink(hex: $0.hex, alpha: $0.alpha * $1) })
        return result
    }

    func testDerivedKeysFollowTheirBase() {
        var bases = [String: Ink]()
        for (index, key) in Set(LoomSkinThemeKeys.derived.values).sorted().enumerated() {
            bases[key] = Ink(hex: UInt32(index + 1))
        }
        var colors = bases
        LoomSkinThemeKeys.cascade(&colors)
        XCTAssertEqual(colors.count, bases.count + LoomSkinThemeKeys.derived.count)
        for (key, base) in LoomSkinThemeKeys.derived {
            XCTAssertEqual(colors[key], bases[base], key)
        }
    }

    func testCascadeDoesNotChainThroughDerivedKeys() {
        for (key, base) in LoomSkinThemeKeys.derived {
            XCTAssertNil(LoomSkinThemeKeys.derived[base], key)
        }
    }

    func testExplicitColorsWinAndMissingBasesStayMissing() {
        var colors = ["accent": Ink(hex: 1), "filledButton": Ink(hex: 2)]
        LoomSkinThemeKeys.cascade(&colors)
        XCTAssertEqual(colors["filledButton"], Ink(hex: 2))
        XCTAssertEqual(colors["onlineDot"], Ink(hex: 1))
        XCTAssertNil(colors["tooltip"])
    }

    func testStoryRingDefaults() {
        let secondary = Ink(hex: 0x708499, alpha: 0.8)
        let day = completed(["secondary": secondary], dark: false)
        let night = completed(["secondary": secondary], dark: true)
        for colors in [day, night] {
            XCTAssertEqual(colors["storyUnreadStart"], Ink(hex: 0x34C76F))
            XCTAssertEqual(colors["storyUnreadEnd"], Ink(hex: 0x3DA1FD))
        }
        XCTAssertEqual(day["storyRead"], Ink(hex: 0xD8D8E1))
        XCTAssertEqual(night["storyRead"], Ink(hex: 0x708499, alpha: 0.4))
        XCTAssertNil(completed([:], dark: true)["storyRead"])
    }

    func testSkinStoryRingColorsAreKept() {
        let ring = ["storyUnreadStart": Ink(hex: 1), "storyUnreadEnd": Ink(hex: 2), "storyRead": Ink(hex: 3), "secondary": Ink(hex: 4)]
        for dark in [false, true] {
            let colors = completed(ring, dark: dark)
            for (key, color) in ring { XCTAssertEqual(colors[key], color, key) }
        }
    }
}
