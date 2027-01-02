import XCTest
import Colors
import PlatformServices
@testable import ColorPalette

final class PaletteJSONFormatTests: XCTestCase {
    private func file(_ text: String) throws -> PaletteFile {
        return try PaletteFile(json: Data(text.utf8))
    }

    private func components(_ color: PlatformColor?) -> [Double]? {
        color.map { [$0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent].map { Double($0) } }
    }

    func testPalettePatchesRequireHexDigitsAndAPrefixForRGBA() {
        for invalid in ["x3366cc80", "#3366cc+F", "#3366cc-0"] {
            let patched = PaletteFile.patched(whitePalette, hexColors: ["accent": invalid])
            XCTAssertEqual(patched.accent.argb, whitePalette.accent.argb, invalid)
        }
        let patched = PaletteFile.patched(whitePalette, hexColors: ["accent": "#3366cc80"])
        XCTAssertEqual(patched.accent.argb, PlatformColor(rgb: 0x3366cc).argb)
    }

    func testASkinOverridesSomeColorsAndTakesTheRestFromTheSourcePalette() throws {
        let palette = try file("""
        {"name": "Sunset", "parent": "nightAccent", "isDark": true,
         "colors": {"accent": "#ff8800", "background": "#101010", "bubbleBackground_outgoing": ["#ff8800", "#aa3300"]}}
        """).palette(from: nightAccentPalette)
        XCTAssertEqual(palette.name, "Sunset")
        XCTAssertEqual(palette.parent, .nightAccent)
        XCTAssertTrue(palette.isDark)
        XCTAssertFalse(palette.isNative)
        XCTAssertEqual(palette.copyright, "Telegram")
        XCTAssertEqual(palette.wallpaper, nightAccentPalette.wallpaper)
        XCTAssertEqual(palette.accent.argb, PlatformColor(rgb: 0xff8800).argb)
        XCTAssertEqual(palette.background.argb, PlatformColor(rgb: 0x101010).argb)
        XCTAssertEqual(palette.bubbleBackground_outgoing.map(\.argb), [PlatformColor(rgb: 0xff8800).argb, PlatformColor(rgb: 0xaa3300).argb])
        XCTAssertEqual(palette.peerAvatarRedTop.argb, nightAccentPalette.peerAvatarRedTop.argb)
        XCTAssertEqual(palette.chatDateText.argb, nightAccentPalette.chatDateText.argb)
    }

    func testWithoutASourceTheParentPaletteFillsTheMissingColors() throws {
        let palette = try file(##"{"name": "Plain", "parent": "day", "colors": {"text": "#123456"}}"##).palette()
        XCTAssertEqual(palette.text.argb, PlatformColor(rgb: 0x123456).argb)
        XCTAssertEqual(palette.grayText.argb, whitePalette.grayText.argb)
        XCTAssertEqual(palette.bubbleBackground_outgoing.map(\.argb), whitePalette.bubbleBackground_outgoing.map(\.argb))
        XCTAssertEqual(palette.wallpaper, whitePalette.wallpaper)
        XCTAssertEqual(try file(##"{"name": "Default"}"##).palette().parent, .dayClassic)
    }

    func testASkinGoesThroughTheSameReadabilityRulesAsAnImportedPalette() throws {
        let palette = try file(##"{"name": "Low contrast", "parent": "day", "colors": {"background": "#ffffff", "text": "#fefefe", "badge": "#ff0000:0.1", "selectMessageBubble": "#358cd4:0.2"}}"##).palette()
        XCTAssertNotEqual(palette.text.argb, PlatformColor(rgb: 0xfefefe).argb)
        XCTAssertEqual([palette.badge.argb, palette.selectMessageBubble.argb], [0x99ff0000, 0x33358cd4])
    }

    func testIncomingTextAndIconsUseTheirOwnBubbleForContrast() {
        let day = PaletteFile.patched(dayClassicPalette, hexColors: ["bubbleBackground_incoming": "#000000",
            "grayTextBubble_incoming": "#000000", "grayIconBubble_incoming": "#000000", "accentIconBubble_incoming": "#000000"])
        for key in [PaletteColor.textBubble_incoming, .grayTextBubble_incoming, .grayIconBubble_incoming, .accentIconBubble_incoming] {
            XCTAssertEqual(day[key], .white, key.stringValue)
        }
        let night = PaletteFile.patched(nightAccentPalette, hexColors: ["bubbleBackground_incoming": "#ffffff",
            "bubbleBackground_outgoing": "#000000", "grayIconBubble_incoming": "#000000"])
        XCTAssertEqual(night.textBubble_incoming, .black)
        XCTAssertEqual(night.grayIconBubble_incoming, .black)
    }

    func testTheLegacyKeyNamesOfImportedPalettesStillWork() throws {
        let palette = try file(##"{"name": "Old", "colors": {"blueIcon": "#00ff00", "accentIconBubble_incoming": "#0000ff", "blueIconBubble_incoming": "#ff0000"}}"##).palette()
        XCTAssertEqual(palette.accentIcon.argb, PlatformColor(rgb: 0x00ff00).argb)
        XCTAssertEqual(palette.accentIconBubble_incoming.argb, PlatformColor(rgb: 0x0000ff).argb)
    }

    func testAccentListEntriesAreColorsOrAccentsWithMessageColors() throws {
        let skin = try file(##"{"name": "Accents", "accentList": ["#112233", {"accent": "#445566", "messages": ["#778899", "#aabbcc"]}]}"##)
        XCTAssertEqual(skin.accentList.map(\.accent.argb), [PlatformColor(rgb: 0x112233).argb, PlatformColor(rgb: 0x445566).argb])
        XCTAssertNil(skin.accentList[0].messages)
        XCTAssertEqual(skin.accentList[1].messages?.map(\.argb), [PlatformColor(rgb: 0x778899).argb, PlatformColor(rgb: 0xaabbcc).argb])
    }

    func testTheColorGrammar() {
        XCTAssertEqual(components(PaletteFile.color("#3366cc:0.25")), components(PlatformColor(0x3366cc, 0.25)))
        XCTAssertEqual(components(PaletteFile.color("darker(#3366cc:0.5,0.2)")), components(PlatformColor(0x3366cc, 0.5).darker(amount: 0.2)))
        XCTAssertNil(PaletteFile.color("red"))
    }

    func testMistakesAreErrorsNotSilentDefaults() {
        XCTAssertThrowsError(try file(##"{"name": "A", "nmae": "B"}"##)) { XCTAssertEqual($0 as? PaletteFile.Error, .invalid("nmae")) }
    }

    func testADamagedAnswerIsRefused() throws {
        var answer: [UInt8] = [0], numbers: [(place: Int, size: Int)] = []
        func add(_ number: UInt8, of size: Int = 1, _ rest: [UInt8] = []) {
            numbers.append((answer.count, size))
            answer += [number, 0, 0, 0] + rest
        }
        let color = [UInt8](repeating: 0, count: 32)
        add(4, Array("Name".utf8) + [1, 1, 3])
        add(3, Array("url".utf8))
        add(1, Array("c".utf8))
        add(1, of: 33, color + [1])
        add(2, of: 32, color + color)
        add(1, of: 36)
        add(4, Array("text".utf8) + color)
        add(1, of: 32, color)
        let whole = try PaletteFile(answer: answer)
        XCTAssertEqual([whole.name, whole.copyright] + whole.entries.map(\.name), ["Name", "c", "text"])
        XCTAssertEqual([whole.accentList.count, whole.accentList[0].messages?.count, whole.outgoing.count], [1, 2, 1])
        for length in answer.indices { XCTAssertThrowsError(try PaletteFile(answer: Array(answer.prefix(length))), "\(length)") }
        for (place, size) in numbers {
            let rest = answer.dropFirst(place + 4)
            for number in [UInt32(rest.count / size + 1), .max] {
                var damaged = answer
                damaged.replaceSubrange(place ..< place + 4, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) })
                XCTAssertThrowsError(try PaletteFile(answer: damaged), "\(number) at \(place)")
            }
        }
    }

    func testBuiltInFilesListEveryColorInOrder() throws {
        let url = Bundle.module.resourceURL!.appendingPathComponent("Palettes/day.json")
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertNoThrow(try PaletteFile(json: Data(text.utf8)).builtinPalette())
        let swapped = text.replacingOccurrences(of: "\"text\":", with: "\"__text\":").replacingOccurrences(of: "\"grayText\":", with: "\"text\":").replacingOccurrences(of: "\"__text\":", with: "\"grayText\":")
        XCTAssertThrowsError(try PaletteFile(json: Data(swapped.utf8)).builtinPalette())
        let missing = text.replacingOccurrences(of: "\"premium\":", with: "\"premiumColor\":")
        XCTAssertThrowsError(try PaletteFile(json: Data(missing.utf8)).builtinPalette())
        XCTAssertNoThrow(try PaletteFile(json: Data(missing.utf8)).palette())
    }

    func testBuiltInThemesAreFoundByTheirPaletteNameOnly() {
        for theme in TelegramBuiltinTheme.allCasesForTests {
            XCTAssertEqual(TelegramBuiltinTheme(paletteName: theme.palette.name), theme)
        }
        for name in ["Day", "Day Classic", "dark", "Tinted Blue", "Night Blue", "System", "Monochrome", "Mojave", "Custom", ""] {
            XCTAssertNil(TelegramBuiltinTheme(paletteName: name), name)
        }
    }
}
