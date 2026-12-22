import Foundation
import PlatformLinux
import XCTest

final class LinuxKeyboardLanguagesTests: XCTestCase {
    private let fixture = """
    <?xml version="1.0" encoding="UTF-8"?>
    <xkbConfigRegistry version="1.1">
      <layoutList>
        <layout>
          <configItem>
            <name>us</name>
            <shortDescription>en</shortDescription>
            <description>English (US)</description>
            <languageList>
              <iso639Id>eng</iso639Id>
            </languageList>
          </configItem>
          <variantList>
            <variant>
              <configItem>
                <name>rus</name>
                <description>Russian (US, phonetic)</description>
                <languageList>
                  <iso639Id>rus</iso639Id>
                </languageList>
              </configItem>
            </variant>
            <variant>
              <configItem>
                <name>intl</name>
                <description>English (intl.)</description>
              </configItem>
            </variant>
          </variantList>
        </layout>
        <layout>
          <configItem>
            <name>ara</name>
            <description>Arabic</description>
            <languageList>
              <iso639Id>ara</iso639Id>
              <iso639Id>kur</iso639Id>
            </languageList>
          </configItem>
        </layout>
        <layout>
          <configItem>
            <name>empty</name>
            <description>Languageless</description>
          </configItem>
        </layout>
      </layoutList>
    </xkbConfigRegistry>
    """.data(using: .utf8)!

    private func registry() -> LinuxKeyboardLanguages.Registry? {
        LinuxKeyboardLanguages.Registry(parsingRules: fixture)
    }

    func testParsesLayoutAndVariantLanguages() {
        let registry = registry()
        XCTAssertNotNil(registry)
        XCTAssertEqual(registry?.languages(forLayout: "us"), ["en"])
        XCTAssertEqual(registry?.languages(forLayout: "us", variant: "rus"), ["ru"])
        XCTAssertEqual(registry?.languages(forLayout: "ara"), ["ar", "ku"])
    }

    func testVariantWithoutLanguagesInheritsTheLayoutList() {
        XCTAssertEqual(registry()?.languages(forLayout: "us", variant: "intl"), ["en"])
    }

    func testUnknownLayoutsAndVariantsFallBackCleanly() {
        let registry = registry()
        XCTAssertEqual(registry?.languages(forLayout: "xx"), [])
        XCTAssertEqual(registry?.languages(forLayout: "us", variant: "nope"), ["en"])
        XCTAssertEqual(registry?.languages(forLayout: "empty"), [])
    }

    func testResolvePreservesGroupPositionsAndDeduplicatesInSourceOrder() {
        let resolution = registry()?.resolve(groups: [
            LinuxKeyboardLanguages.Group(layout: "us"),
            LinuxKeyboardLanguages.Group(layout: "ara"),
            LinuxKeyboardLanguages.Group(layout: "us", variant: "rus"),
        ], activeGroup: 2)
        XCTAssertEqual(resolution?.keyboardLanguages, ["en", "ar", "ku", "ru"])
        XCTAssertEqual(resolution?.keyboardLanguage, "ru")
    }

    func testResolveSelectsTheActiveGroupFirstLanguage() {
        let resolution = registry()?.resolve(groups: [
            LinuxKeyboardLanguages.Group(layout: "us"),
            LinuxKeyboardLanguages.Group(layout: "ara"),
        ], activeGroup: 1)
        XCTAssertEqual(resolution?.keyboardLanguage, "ar")
    }

    func testRepeatedGroupsKeepSourceOrderPositions() {
        let resolution = registry()?.resolve(groups: [
            LinuxKeyboardLanguages.Group(layout: "us"),
            LinuxKeyboardLanguages.Group(layout: "us"),
        ], activeGroup: 1)
        XCTAssertEqual(resolution?.keyboardLanguages, ["en"])
        XCTAssertEqual(resolution?.keyboardLanguage, "en")
    }

    func testUnknownAndOutOfRangeGroupsProduceNoActiveLanguage() {
        let registry = registry()
        let outOfRange = registry?.resolve(groups: [LinuxKeyboardLanguages.Group(layout: "us")], activeGroup: 5)
        XCTAssertEqual(outOfRange?.keyboardLanguages, ["en"])
        XCTAssertNil(outOfRange?.keyboardLanguage)
        let unknown = registry?.resolve(groups: [LinuxKeyboardLanguages.Group(layout: "zz")], activeGroup: 0)
        XCTAssertEqual(unknown?.keyboardLanguages, [])
        XCTAssertNil(unknown?.keyboardLanguage)
        XCTAssertNil(registry?.resolve(groups: [], activeGroup: 0))
    }

    func testMalformedAndEmptyRulesFailToParse() {
        XCTAssertNil(LinuxKeyboardLanguages.Registry(parsingRules: Data("<layoutList><layout>".utf8)))
        XCTAssertNil(LinuxKeyboardLanguages.Registry(parsingRules: Data("not xml at all".utf8)))
        XCTAssertNil(LinuxKeyboardLanguages.Registry(parsingRules: Data("<xkbConfigRegistry><layoutList></layoutList></xkbConfigRegistry>".utf8)))
    }

    func testInstalledLinuxRulesResolveRealLayouts() throws {
        let url = URL(fileURLWithPath: "/usr/share/X11/xkb/rules/evdev.xml")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("xkeyboard-config rules are not installed here")
        }
        let registry = LinuxKeyboardLanguages.Registry(rulesAt: url)
        XCTAssertNotNil(registry)
        XCTAssertEqual(registry?.languages(forLayout: "us"), ["en"])
        XCTAssertEqual(registry?.languages(forLayout: "ru"), ["ru"])
        let resolution = registry?.resolve(groups: [
            LinuxKeyboardLanguages.Group(layout: "us"),
            LinuxKeyboardLanguages.Group(layout: "ru"),
        ], activeGroup: 1)
        XCTAssertEqual(resolution?.keyboardLanguage, "ru")
        XCTAssertEqual(resolution?.keyboardLanguages, ["en", "ru"])
    }
}

private final class XKBHost: LinuxXKBInputHost {
    var keyboardGroups: [LinuxKeyboardLanguages.Group]
    var activeKeyboardGroup: Int
    var keyboardLanguagesRegistry: LinuxKeyboardLanguages.Registry?
    var currentEvent: LinuxInputEvent?
    var mouseLocation: CGPoint = .zero
    var pressedMouseButtons: Int = 0
    var keyboardSelectionDidChange = Notification.Name("LinuxKeyboardLanguagesTests.selection")
    var idleTime: TimeInterval = 0

    init(groups: [LinuxKeyboardLanguages.Group], activeGroup: Int, registry: LinuxKeyboardLanguages.Registry?) {
        keyboardGroups = groups
        activeKeyboardGroup = activeGroup
        keyboardLanguagesRegistry = registry
    }

    func postEvent(_ event: LinuxInputEvent, atStart: Bool) {}
}

extension LinuxKeyboardLanguagesTests {
    func testXKBHostRefinementSuppliesLanguagesThroughTheInputFacade() throws {
        let registry = try XCTUnwrap(registry())
        let groups = [
            LinuxKeyboardLanguages.Group(layout: "us"),
            LinuxKeyboardLanguages.Group(layout: "ara"),
        ]
        let host = XKBHost(groups: groups, activeGroup: 1, registry: registry)
        let input = LinuxInput(host: host)
        XCTAssertEqual(input.keyboardLanguages, ["en", "ar", "ku"])
        XCTAssertEqual(input.keyboardLanguage, "ar")
        host.activeKeyboardGroup = 0
        XCTAssertEqual(input.keyboardLanguage, "en")

        let unresolved = XKBHost(groups: groups, activeGroup: 0, registry: nil)
        XCTAssertEqual(LinuxInput(host: unresolved).keyboardLanguages, [])
        XCTAssertNil(LinuxInput(host: unresolved).keyboardLanguage)
    }
}
