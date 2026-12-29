import PlatformServices
import XCTest
@testable import PlatformLinux

final class LinuxKeyboardLanguagesTests: XCTestCase {
    private let rules = """
    <xkbConfigRegistry><layoutList>
      <layout><configItem><name>us</name><languageList><iso639Id>eng</iso639Id></languageList></configItem>
        <variantList>
          <variant><configItem><name>intl</name></configItem></variant>
          <variant><configItem><name>ru</name><languageList><iso639Id>rus</iso639Id></languageList></configItem></variant>
        </variantList>
      </layout>
      <layout><configItem><name>ca</name><languageList>
        <iso639Id>und</iso639Id><iso639Id>fra</iso639Id><iso639Id>eng</iso639Id>
      </languageList></configItem></layout>
    </layoutList></xkbConfigRegistry>
    """

    private final class Host: LinuxXKBInputHost {
        var xkbLanguages: LinuxKeyboardLanguages
        var currentEvent: DesktopInputEvent?
        let mouseLocation = CGPoint.zero
        let pressedMouseButtons = 0
        let idleTime: TimeInterval = 0
        let keyboardSelectionDidChange = Notification.Name("LinuxKeyboardLanguagesTests.changed")

        init(_ languages: LinuxKeyboardLanguages) { xkbLanguages = languages }
        func postEvent(_ event: DesktopInputEvent, atStart: Bool) { currentEvent = event }
    }

    func testX11RulesNamesPreserveEmptyModelAndVariantPositions() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let property = Data("evdev\0\0us,us,ca\0,ru,\0grp:alt_shift_toggle\0".utf8)
        let result = try XCTUnwrap(registry.resolve(x11RulesNames: property, activeGroup: 1))
        XCTAssertEqual(result.keyboardLanguages, ["en", "ru", "fr"])
        XCTAssertEqual(result.keyboardLanguage, "ru")
        XCTAssertNil(registry.resolve(x11RulesNames: property.dropLast(), activeGroup: 1))
    }

    func testGnomeSourcesKeepIBusPositionsWithoutGuessingTheirLanguage() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let sources = [("xkb", "ca"), ("ibus", "us"), ("xkb", "us+ru"), ("xkb", "us+intl")]
        let result = registry.resolve(gnomeSources: sources, activeSourceIndex: 2)
        XCTAssertEqual(result.keyboardLanguages, ["fr", "en", "ru"])
        XCTAssertEqual(result.keyboardLanguage, "ru")
        XCTAssertNil(registry.resolve(gnomeSources: sources, activeSourceIndex: 1).keyboardLanguage)
    }

    func testGnomeIBusLanguagesFollowEngineIDsAndSourceOrder() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let sources = [("xkb", "us+intl"), ("ibus", "pinyin"), ("ibus", "mozc-jp"), ("xkb", "us+ru"), ("ibus", "other")]
        let engines = ["pinyin": "zh_CN", "mozc-jp": "ja", "other": "mul", "us+ru": "de"]
        let result = registry.resolve(gnomeSources: sources, activeSourceIndex: 1, ibusLanguages: engines)
        XCTAssertEqual(result.keyboardLanguages, ["en", "zh", "ja", "ru"])
        XCTAssertEqual(result.keyboardLanguage, "zh")
        XCTAssertNil(registry.resolve(gnomeSources: sources, activeSourceIndex: 4, ibusLanguages: engines).keyboardLanguage)
    }

    func testInputReadsNewGroupWithoutRebuildingTheRegistry() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let host = Host(registry.resolve(layouts: "us,ca", activeGroup: 0))
        let input = DesktopInput(host: host)
        XCTAssertEqual(input.keyboardLanguage, "en")
        host.xkbLanguages = registry.resolve(layouts: "us,ca", activeGroup: 1)
        XCTAssertEqual(input.keyboardLanguage, "fr")
        XCTAssertEqual(input.keyboardLanguages, ["en", "fr"])
    }

    func testVariantOverrideAndInheritance() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let result = registry.resolve(layouts: "us,us,us", variants: ",ru,intl", activeGroup: 1)
        XCTAssertEqual(result.keyboardLanguages, ["en", "ru"])
        XCTAssertEqual(result.keyboardLanguage, "ru")
        XCTAssertEqual(registry.resolve(layouts: "us", variants: "intl", activeGroup: 0).keyboardLanguage, "en")
    }

    func testUnknownAndEmptyGroupsKeepTheirPositions() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let result = registry.resolve(layouts: "unknown,,ca,us", activeGroup: 2)
        XCTAssertEqual(result.keyboardLanguages, ["fr", "en"])
        XCTAssertEqual(result.keyboardLanguage, "fr")
        for index in [-1, 0, 1, 4, Int.max] {
            XCTAssertNil(registry.resolve(layouts: "unknown,,ca,us", activeGroup: index).keyboardLanguage)
        }
    }

    func testRejectsPartialOrUnrelatedRegistry() {
        XCTAssertNil(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.replacingOccurrences(of: "</layout>", with: "</variant>").utf8)))
        XCTAssertNil(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.dropLast(10).utf8)))
        XCTAssertNil(LinuxKeyboardLanguages.Registry(systemRules: Data("<rules/>".utf8)))
    }

    func testSkipsCommentsAndReadsAttributedItems() throws {
        let xml = rules.replacingOccurrences(of: "<configItem>", with: "<configItem popularity=\"standard\"><shortDescription/>")
            .replacingOccurrences(of: "<languageList>", with: "<languageList><!-- > <iso639Id>spa</iso639Id> -->")
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(xml.utf8)))
        XCTAssertEqual(registry.resolve(layouts: "us", activeGroup: 0).keyboardLanguages, ["en"])
    }

    func testCanonicalDuplicateAndCanonicalClosingTag() throws {
        let xml = """
        <xkbConfigRegistry><layoutList>
          <layout><configItem><name>é</name><languageList><iso639Id>eng</iso639Id></languageList></configItem></layout>
          <layout><configItem><name>e\u{301}</name><languageList><iso639Id>fra</iso639Id></languageList></configItem><é></e\u{301}></layout>
        </layoutList></xkbConfigRegistry>
        """
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(xml.utf8)))
        XCTAssertEqual(registry.resolve(layouts: "é", activeGroup: 0).keyboardLanguages, ["fr"])
        XCTAssertEqual(registry.resolve(layouts: "e\u{301}", activeGroup: 0).keyboardLanguage, "fr")
    }

    func testSystemRegistry() throws {
        guard FileManager.default.fileExists(atPath: "/usr/share/X11/xkb/rules/evdev.xml") else { throw XCTSkip("XKB rules unavailable") }
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry())
        let result = registry.resolve(layouts: "us,de,ru", variants: "intl,,phonetic", activeGroup: 2)
        XCTAssertEqual(result.keyboardLanguage, "ru")
        XCTAssertEqual(Array(result.keyboardLanguages.prefix(3)), ["en", "de", "ru"])
    }
}
