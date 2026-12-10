import XCTest
import AppKit
import InputTextView
import LoomCore
import LoomUI
import TGModernGrowingTextView
import TGUIKit

final class LoomSecretInputAgentScreenTests: XCTestCase {
    private let secret = "CANARY-PROXY-SECRET"

    private func makeControl(secretField: String) throws -> (LoomInputControl, Element) {
        UITestBootstrap.install()
        var props = [Prop(.placeholder, .constant("Secret"))]
        if !secretField.isEmpty {
            props.append(Prop(.secretField, .constant(.string(secretField))))
        }
        let element = try XCTUnwrap(LoomRuntime(document: Document(nodes: [Node(kind: .textField, props: props)])).root)
        let control = LoomInputControl(element, changed: { _ in })
        control.update(element, theme: .light, animated: false)
        return (control, element)
    }

    private func visibleTexts(of control: LoomInputControl) throws -> [String] {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200))
        control.view.frame = NSRect(x: 10, y: 10, width: 300, height: 40)
        root.addSubview(control.view)
        let growing = try XCTUnwrap(control.view.subviews.compactMap { $0 as? TGModernGrowingTextView }.first)
        growing.frame = control.view.bounds
        control.setSecretText(secret)
        growing.inputView.string = secret
        return AgentScreen.visibleTexts(in: root)
    }

    func testTextTypedIntoASecretLoomFieldIsNotVisibleToTheAgent() throws {
        let (control, _) = try makeControl(secretField: "proxy.secret")
        let texts = try visibleTexts(of: control)
        XCTAssertFalse(texts.joined().contains(secret), "\(texts)")
    }

    func testOnlyASecretLoomFieldReportsASecureSubrole() throws {
        let (secretControl, _) = try makeControl(secretField: "proxy.secret")
        XCTAssertEqual(secretControl.view.accessibilitySubrole(), .secureTextField)
        let (ordinaryControl, _) = try makeControl(secretField: "")
        XCTAssertNotEqual(ordinaryControl.view.accessibilitySubrole(), .secureTextField)
    }
}
