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
        var currentEvent: LinuxInputEvent?
        let mouseLocation = CGPoint.zero
        let pressedMouseButtons = 0
        let idleTime: TimeInterval = 0
        let keyboardSelectionDidChange = Notification.Name("LinuxKeyboardLanguagesTests.changed")

        init(_ languages: LinuxKeyboardLanguages) { xkbLanguages = languages }
        func postEvent(_ event: LinuxInputEvent, atStart: Bool) { currentEvent = event }
    }

    func testInputReadsNewGroupWithoutRebuildingTheRegistry() throws {
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(systemRules: Data(rules.utf8)))
        let host = Host(registry.resolve(layouts: "us,ca", activeGroup: 0))
        let input = LinuxInput(host: host)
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

    func testConfiguredRegistry() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("XKB 🎨 " + UUID().uuidString)
        let rulesDirectory = root.appendingPathComponent("rules")
        try FileManager.default.createDirectory(at: rulesDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(LinuxKeyboardLanguages.Registry(configRoot: root.path))
        let custom = rules.replacingOccurrences(of: "<name>us</name>", with: "<name>telegram-test</name>")
        try Data(custom.utf8).write(to: rulesDirectory.appendingPathComponent("evdev.xml"))
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry(configRoot: root.path))
        let result = registry.resolve(layouts: "telegram-test", variants: "ru", activeGroup: 0)
        XCTAssertEqual(result.keyboardLanguage, "ru")
        XCTAssertEqual(result.keyboardLanguages, ["ru"])
    }

    func testSystemRegistry() throws {
        guard FileManager.default.fileExists(atPath: "/usr/share/X11/xkb/rules/evdev.xml") else { throw XCTSkip("XKB rules unavailable") }
        let registry = try XCTUnwrap(LinuxKeyboardLanguages.Registry())
        let result = registry.resolve(layouts: "us,de,ru", variants: "intl,,phonetic", activeGroup: 2)
        XCTAssertEqual(result.keyboardLanguage, "ru")
        XCTAssertEqual(Array(result.keyboardLanguages.prefix(3)), ["en", "de", "ru"])
    }
}
