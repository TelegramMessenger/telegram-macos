import Colors; import AppKit
import ColorPalette
import TelegramCore
import TelegramUtils
import XCTest

final class PeerNameColorsTests: XCTestCase {
    func testServerPalettesPreserveOrderOverridesAndFallbacks() {
        typealias Option = EngineAvailableColorOptions.Option
        typealias Pack = EngineAvailableColorOptions.MultiColorPack
        typealias Colors = EngineAvailableColorOptions.ColorOption

        let empty = Pack(colors: [])
        let first = Colors(palette: Pack(colors: [0x123456]), background: Pack(colors: [0xaabbcc, 0x112233, 0x334455, 0xff0011]), stories: nil)
        let second = Colors(palette: empty, background: Pack(colors: [0x665544]), stories: Pack(colors: [0x2468ac]))
        let dark = Colors(palette: empty, background: Pack(colors: [0x000044]), stories: nil)
        let red = Option(key: 50, value: .init(light: first, dark: dark, isHidden: true, requiredChannelMinBoostLevel: 3, requiredGroupMinBoostLevel: nil))
        let blue = Option(key: 51, value: .init(light: second, dark: nil, isHidden: false, requiredChannelMinBoostLevel: nil, requiredGroupMinBoostLevel: 7))
        let repeated = Option(key: 50, value: .init(light: second, dark: nil, isHidden: false, requiredChannelMinBoostLevel: nil, requiredGroupMinBoostLevel: 9))
        let available = EngineAvailableColorOptions(hash: 0, options: [red, blue, repeated])
        let colors = PeerNameColors.with(availableReplyColors: available, availableProfileColors: available)
        XCTAssertEqual(colors.displayOrder, [50, 51])
        XCTAssertEqual(colors.profileDisplayOrder, [50, 51])
        XCTAssertEqual(colors.colors[50]?.main, PlatformColor(rgb: 0x665544))
        XCTAssertEqual(colors.nameColorsChannelMinRequiredBoostLevel, [50: 3])
        XCTAssertEqual(colors.nameColorsGroupMinRequiredBoostLevel, [50: 9, 51: 7])
        XCTAssertEqual(colors.getProfile(.other(50), dark: true, subject: .palette).main, PlatformColor(rgb: 0x123456))
        XCTAssertEqual(colors.getProfile(.other(51), dark: true, subject: .palette).main, PlatformColor(rgb: 0x665544))
        XCTAssertEqual(colors.getProfile(.other(50), dark: true).main, PlatformColor(rgb: 0x000044))
        XCTAssertEqual(colors.getProfile(.other(50), dark: true, subject: .stories).main, PlatformColor(rgb: 0x2468ac))
        XCTAssertEqual(colors.getProfile(.other(0x345678), dark: true, subject: .palette).main, PlatformColor(rgb: 0x345678))
        XCTAssertEqual(colors.getProfile(.other(0x345678), subject: .stories, fallbackToRawColor: false).main, PlatformColor(rgb: 0xcc5049))
        let defaults = PeerNameColors.with(availableReplyColors: .init(hash: 0, options: []), availableProfileColors: .init(hash: 0, options: [red]))
        XCTAssertEqual(defaults.displayOrder, PeerNameColors.defaultValue.displayOrder)
        XCTAssertEqual(defaults.profileColors[50]?.tertiary, PlatformColor(rgb: 0x334455))
    }
}
