import XCTest
import AppKit
import TGUIKit
import Localization
import TelegramCore
import TelegramUtils
@testable import AuthUI

final class AuthAccessibilityTests: XCTestCase {
    private struct Element {
        let role: String
        let label: String
        let value: String
        let depth: Int
        let kind: String
    }

    private let namedRoles: Set<String> = [NSAccessibility.Role.button.rawValue, NSAccessibility.Role.checkBox.rawValue, NSAccessibility.Role.radioButton.rawValue, NSAccessibility.Role.popUpButton.rawValue, NSAccessibility.Role.textField.rawValue, NSAccessibility.Role.link.rawValue, NSAccessibility.Role.image.rawValue, NSAccessibility.Role.menuButton.rawValue]

    private var windows: [NSWindow] = []

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        _ = TestStrings.loaded
        LinkHooks.install(LinkHooks(callbackLink: { link, _ in link }, globalLinkExecutor: { TextViewInteractions() }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { link, _ in link }, linkPayload: { $0 as? String }, openAnyLink: { _ in }, detectLinks: { _, _ in }))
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

    private func host<T: NSView>(_ view: T) -> T {
        view.frame = NSMakeRect(0, 0, 420, 640)
        let window = NSWindow(contentRect: view.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.layout()
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func elements(of root: NSView) -> [Element] {
        var result: [Element] = []
        func visit(_ object: Any, depth: Int) {
            guard depth < 40, let node = object as? NSAccessibilityProtocol else { return }
            if node.isAccessibilityElement() {
                let role = node.accessibilityRole()?.rawValue ?? "?"
                let label = node.accessibilityLabel() ?? ""
                let value = node.accessibilityValue().map { "\($0)" } ?? ""
                result.append(Element(role: role, label: label, value: value, depth: depth, kind: String(describing: type(of: node))))
            }
            for child in node.accessibilityChildren() ?? [] {
                visit(child, depth: depth + 1)
            }
        }
        visit(root, depth: 0)
        return result
    }

    @discardableResult
    private func audit(_ name: String, _ view: NSView, file: StaticString = #filePath, line: UInt = #line) -> [Element] {
        let tree = elements(of: view)
        print("AXDUMP \(name)")
        for element in tree {
            print("AXDUMP   \(String(repeating: "  ", count: element.depth))\(element.role) \(element.kind) «\(element.label)» value«\(element.value)»")
        }
        XCTAssertFalse(tree.isEmpty, "\(name): nothing exposed", file: file, line: line)
        for element in tree {
            let text = (element.label + (element.role == NSAccessibility.Role.textField.rawValue ? "" : element.value)).trimmingCharacters(in: .whitespacesAndNewlines)
            if namedRoles.contains(element.role) {
                XCTAssertFalse(text.isEmpty, "\(name): unnamed \(element.role)", file: file, line: line)
            }
            if element.role == NSAccessibility.Role.staticText.rawValue {
                XCTAssertFalse((element.label + element.value).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(name): empty text", file: file, line: line)
            }
        }
        return tree
    }

    private func buttons(_ tree: [Element]) -> [String] {
        return tree.filter { $0.role == NSAccessibility.Role.button.rawValue }.map { $0.label }
    }

    func testPhoneNumberScreen() {
        let view = host(Auth_PhoneNumberView(frame: .zero))
        view.update(false, state: .empty, countries: [], error: nil, qrEnabled: true, passkeyAvailable: false, animated: false, takeToken: {}, takeNext: { _ in }, loginWithPasskey: {})
        let fields = audit("phone", view).filter { $0.role == NSAccessibility.Role.textField.rawValue }
        XCTAssertEqual(fields.map { $0.label }, [strings().voiceOverLoginPhoneCountryCode, strings().voiceOverLoginPhoneNumber])
    }

    func testCodeEntryScreen() {
        let view = host(Auth_CodeEntryView(frame: .zero))
        view.update(locked: false, error: nil, number: "+1 555 0100", type: .sms(length: 5), timeout: 60, nextType: .call, takeEdit: {}, takeNext: { _ in }, takeResend: {}, takeError: {})
        let digits = audit("code", view).filter { $0.kind == "CodeEntryElement" }
        XCTAssertEqual(digits.map { $0.label }, (1...5).map { "Digit \($0) of 5" })
        XCTAssertTrue(digits.allSatisfy { $0.role == NSAccessibility.Role.textField.rawValue })
    }

    func testPasswordScreen() {
        let view = host(Auth_PasswordEntryView(frame: .zero))
        view.update(locked: false, error: nil, hint: "pet", takeNext: { _ in }, takeError: {}, takeForgot: { _, _ in })
        let fields = audit("password", view).filter { $0.role == NSAccessibility.Role.textField.rawValue }
        XCTAssertEqual(fields.map { $0.label }, [strings().voiceOverLoginPassword])
    }

    func testEmailRecoveryScreen() {
        let view = host(Auth_EmailView(frame: .zero))
        view.update(locked: false, error: nil, pattern: "a***@example.com", takeNext: { _ in }, takeError: {}, takeReset: {})
        audit("email", view)
    }

    func testEmailSetupScreen() {
        let view = host(Auth_EmailSetupView(frame: .zero))
        view.update(locked: false, error: nil, takeNext: { _ in }, takeError: {})
        audit("emailSetup", view)
    }

    func testAwaitingResetScreen() {
        let view = host(Auth_AwaitingResetView(frame: .zero))
        view.update(locked: false, protectedUntil: Int32(Date().timeIntervalSince1970) + 3600, number: "+1 555 0100", takeReset: {})
        audit("awaitingReset", view)
    }

    func testSignupScreen() {
        let view = host(Auth_SignupView(frame: .zero))
        audit("signup", view)
    }

    func testFragmentWordScreen() {
        let view = host(Auth_WordView(frame: .zero))
        view.update(locked: false, error: nil, phonenumber: "+1 555 0100", timeout: 60, codeType: .word(startsWith: "a"), nextType: .sms, takeNext: { _ in }, takeError: {}, makeError: { _ in }, takeReset: {}, takeResend: {}, takeNextType: {})
        audit("word", view)
    }

    func testQRTokenScreen() {
        let view = host(Auth_TokenView(frame: .zero))
        view.update(state: .qr(NSImage(size: NSMakeSize(10, 10)).cgImage(forProposedRect: nil, context: nil, hints: nil) ?? generateImage(NSMakeSize(10, 10), rotatedContext: { _, _ in })!), isLoading: false)
        audit("token", view)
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
        uiLocalizationFunc = { dict[$0] ?? $0 }
        return true
    }()
}
