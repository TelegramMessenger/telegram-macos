import XCTest
import ObjectiveC
import AppKit
import TGUIKit
import Localization
import CurrencyFormat
@testable import TelegramCore
@testable import PaymentsUI

final class PaymentsRowAccessibilityTests: XCTestCase {
    private let width: CGFloat = 400
    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        _ = TestStrings.loaded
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

    private func host(_ item: TableRowItem) -> TableRowView {
        _ = item.makeSize(width, oldWidth: 0)
        let viewClass = item.viewClass() as! TableRowView.Type
        let row = viewClass.init(frame: NSMakeRect(0, 0, width, item.height))
        row.set(item: item, animated: false)
        row.layout()
        let window = NSWindow(contentRect: row.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = row
        windows.append(window)
        return row
    }

    private func controls(in view: NSView) -> [Control] {
        return view.subviews.flatMap { subview -> [Control] in
            if let control = subview as? Control, control.isAccessibilityElement() {
                return [control]
            }
            return controls(in: subview)
        }
    }

    func testPriceRowReadsTitleAndAmount() {
        let item = PaymentsCheckoutPriceItem(NSMakeSize(width, 40), stableId: 0, title: "Total", price: "$10.00", font: .normal(.text), color: .black, viewType: .singleItem)
        _ = host(item)
        XCTAssertEqual(item.accessibilityLabel, "Total")
        XCTAssertEqual(item.accessibilityValue, "$10.00")
    }

    func testRecurrentConsentIsACheckboxThatToggles() {
        var toggled = 0
        let item = PaymentsCheckoutRecurrentRowItem(NSMakeSize(width, 40), stableId: 0, termsUrl: "https://example.com", botName: "Shop", accept: false, isReccurent: true, toggle: { toggled += 1 })
        _ = host(item)
        XCTAssertEqual(item.accessibilityRole, .checkBox)
        XCTAssertEqual(item.accessibilityToggleState, false)
        XCTAssertFalse((item.accessibilityLabel ?? "").isEmpty)
        XCTAssertTrue((item.accessibilityLabel ?? "").contains("Shop"), item.accessibilityLabel ?? "")
        XCTAssertTrue(item.accessibilityPerformPress())
        XCTAssertEqual(toggled, 1)

        let accepted = PaymentsCheckoutRecurrentRowItem(NSMakeSize(width, 40), stableId: 1, termsUrl: "https://example.com", botName: "Shop", accept: true, isReccurent: true, toggle: {})
        XCTAssertEqual(accepted.accessibilityToggleState, true)
    }

    func testTipsRowNamesEveryAmountAndMarksTheChosenOne() {
        TestCurrencies.install()
        XCTAssertNotNil(Bundle.main.path(forResource: "currencies", ofType: "json"))
        var selected: [Int64?] = []
        let tips = BotPaymentInvoice.Tip(max: 10000, suggested: [100, 500, 1000])
        let item = PaymentsTipsRowItem(NSMakeSize(width, 40), stableId: 0, viewType: .singleItem, currency: "USD", tips: tips, current: 500, select: { selected.append($0) })
        let row = host(item)

        XCTAssertEqual(item.accessibilityLabel, strings().paymentsTipLabel)
        XCTAssertEqual(item.accessibilityValue, formatCurrencyAmount(500, currency: "USD"))

        let buttons = controls(in: row)
        XCTAssertEqual(buttons.count, 3)
        let labels = buttons.map { $0.accessibilityLabel() ?? "" }
        XCTAssertEqual(labels.filter { $0.hasSuffix(strings().voiceOverCommonSelected) }.count, 1, "\(labels)")
        for (label, amount) in zip(labels, [Int64(100), 500, 1000]) {
            XCTAssertTrue(label.hasPrefix(formatCurrencyAmount(amount, currency: "USD")), label)
        }
        for button in buttons {
            XCTAssertEqual(button.accessibilityRole(), .button)
        }
        XCTAssertTrue(buttons[0].accessibilityPerformPress())
        XCTAssertEqual(selected, [100])
    }
}

enum TestStrings {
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
        return true
    }()
}

extension Bundle {
    @objc fileprivate func test_path(forResource name: String?, ofType ext: String?) -> String? {
        if self == Bundle.main, name == "currencies", ext == "json" {
            return TestCurrencies.url.path
        }
        return test_path(forResource: name, ofType: ext)
    }
}

enum TestCurrencies {
    static let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Resources/data/currencies.json")

    private static let installed: Void = {
        let original = class_getInstanceMethod(Bundle.self, #selector(Bundle.path(forResource:ofType:)))!
        let replacement = class_getInstanceMethod(Bundle.self, #selector(Bundle.test_path(forResource:ofType:)))!
        method_exchangeImplementations(original, replacement)
    }()

    static func install() {
        _ = installed
    }
}
