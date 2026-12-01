import XCTest
import AppKit
import TGUIKit
import Localization
import TelegramCore
import InputDataUI
@testable import SettingsUI

final class LogoutAccessibilityTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        _ = LogoutTestStrings.loaded
        TGUIKitAccessibility.isEnabled = true
    }

    override func tearDown() {
        for window in windows {
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        super.tearDown()
    }

    func testEveryLogOutOptionIsANamedButtonWithItsDescription() {
        var pressed: [String] = []
        let arguments = LogoutControllerArguments(addAccount: { pressed.append("add") }, setPasscode: { pressed.append("passcode") }, clearCache: { pressed.append("cache") }, changePhoneNumber: { pressed.append("phone") }, contactSupport: { pressed.append("support") }, logout: { pressed.append("logout") })
        let entries = logoutEntries(state: LogoutControllerState(), activeAccounts: [], arguments: arguments)
        let inputArguments = InputDataArguments(select: { _ in }, dataUpdated: {})

        let expected: [(String, String)] = [
            (strings().logoutOptionsAddAccountTitle, strings().logoutOptionsAddAccountText),
            (strings().logoutOptionsSetPasscodeTitle, strings().logoutOptionsSetPasscodeText),
            (strings().logoutOptionsClearCacheTitle, strings().logoutOptionsClearCacheText),
            (strings().logoutOptionsChangePhoneNumberTitle, strings().logoutOptionsChangePhoneNumberText),
            (strings().logoutOptionsContactSupportTitle, strings().logoutOptionsContactSupportText),
        ]

        var buttons: [TableRowView] = []
        for entry in entries {
            let item = entry.item(arguments: inputArguments, initialSize: NSMakeSize(400, 600))
            _ = item.makeSize(400, oldWidth: 0)
            guard let viewClass = item.viewClass() as? TableRowView.Type else { continue }
            let row = viewClass.init(frame: NSMakeRect(0, 0, 400, max(item.height, 1)))
            row.set(item: item, animated: false)
            row.layout()
            let window = NSWindow(contentRect: row.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = row
            windows.append(window)
            if row.isAccessibilityElement(), row.accessibilityRole() == .button {
                buttons.append(row)
            }
        }

        XCTAssertEqual(buttons.count, expected.count)
        for (row, (title, description)) in zip(buttons, expected) {
            let spoken = [row.accessibilityLabel(), row.accessibilityValue() as? String, row.accessibilityHelp()].compactMap { $0 }.joined(separator: " ")
            XCTAssertTrue(spoken.contains(title), "\(spoken)")
            XCTAssertTrue(spoken.contains(description), "\(spoken)")
        }
        XCTAssertEqual(strings().logoutOptionsLogOut.isEmpty, false)
        XCTAssertTrue(pressed.isEmpty)
    }
}

enum LogoutTestStrings {
    static let loaded: Bool = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings")
        guard let dict = NSDictionary(contentsOf: url) as? [String: String] else {
            return false
        }
        let entries = dict.map { LocalizationEntry.string(key: $0.key, value: $0.value) }
        let localization = TelegramCore.Localization(version: 0, entries: entries)
        let component = LocalizationComponent(languageCode: "en", localizedName: "English", localization: localization, customPluralizationCode: nil)
        applyUILocalization(LocalizationSettings(primaryComponent: component, secondaryComponent: nil))
        uiLocalizationFunc = { dict[$0] ?? $0 }
        return true
    }()
}
