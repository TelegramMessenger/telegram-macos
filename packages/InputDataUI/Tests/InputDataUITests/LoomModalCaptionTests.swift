import AppKit
import InputDataUI
import LoomCore
import LoomUI
import TGUIKit
import XCTest

final class LoomModalCaptionTests: XCTestCase {
    private final class ExplicitFooterModal: LoomModalController, ModalAcceptButtonProviding, ModalCancelButtonProviding {
        let acceptButton = TextButton()
        let cancelButton = TextButton()

        func makeModalAcceptButton() -> TextButton { acceptButton }
        func makeModalCancelButton() -> TextButton { cancelButton }
    }

    private func makeScreen() throws -> LoomScreenController {
        let document = Document(
            state: [StateSlot(name: "button", initial: .null)],
            nodes: [Node(kind: .text, props: [Prop(.text, .constant(.string("Body")))])],
            meta: ["presentation": .string("modal"), "size": .string("fixed"), "header": .bool(true), "buttonState": .string("button")]
        )
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        return try LoomScreenController(.binary(document.encoded()), environment: environment, titleKey: "Auction")
    }

    private func makeWindow() -> Window {
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 420, height: 460), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    private func present(_ modal: LoomModalController, in window: Window) {
        let appeared = expectation(description: "Modal appeared")
        modal.onAppear = {
            $0.onAppear = nil
            appeared.fulfill()
        }
        showModal(with: modal, for: window, animated: false)
        wait(for: [appeared], timeout: 2)
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    func testDefaultCaptionsFollowFooterStateAndKeepButtonAccessibility() throws {
        UITestBootstrap.install()
        let wasEnabled = TGUIKitAccessibility.isEnabled
        TGUIKitAccessibility.isEnabled = true
        defer { TGUIKitAccessibility.isEnabled = wasEnabled }
        let window = makeWindow()
        defer {
            closeAllModals(window: window)
            window.close()
        }
        var accepts = 0
        let footer = ModalInteractions(acceptTitle: "Join", accept: { accepts += 1 }, cancelTitle: "Cancel")
        let screen = try makeScreen()
        let modal = LoomModalController(screen, modalInteractions: footer, size: NSSize(width: 340, height: 180))
        present(modal, in: window)

        XCTAssertTrue(modal.makeModalHeaderCaption()?.view.subviews.contains { $0 is LoomAttributedText } == true)
        var accept: TextButton?
        var cancel: TextButton?
        footer.updateDone { accept = $0 }
        footer.updateCancel { cancel = $0 }
        let button = try XCTUnwrap(accept)
        let cancelButton = try XCTUnwrap(cancel)
        XCTAssertTrue(button.subviews.contains { $0 is LoomAttributedText })
        XCTAssertTrue(cancelButton.subviews.contains { $0 is LoomAttributedText })
        XCTAssertEqual(button.accessibilityRole(), .button)
        XCTAssertEqual(button.accessibilityLabel(), "Join")
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertEqual(accepts, 1)

        screen.set("button", .record(["title": .string("Bid"), "subtitle": .string("Starts soon"), "enabled": .bool(false)]))
        screen.loomView?.updateNow()

        XCTAssertEqual(descendants(button).filter { $0 is LoomAttributedText }.count, 2)
        XCTAssertFalse(descendants(button).contains { $0 is TextView })
        XCTAssertEqual(button.accessibilityLabel(), "Bid")
        XCTAssertEqual(button.accessibilityValue() as? String, "Starts soon")
        XCTAssertFalse(button.accessibilityPerformPress())
        XCTAssertEqual(accepts, 1)

        screen.set("button", .record(["title": .string("Join")]))
        screen.loomView?.updateNow()

        XCTAssertEqual(descendants(button).filter { $0 is LoomAttributedText }.count, 1)
        XCTAssertNil(button.accessibilityValue())
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertEqual(accepts, 2)
    }

    func testSpecificFooterProvidersHavePrecedence() throws {
        UITestBootstrap.install()
        let window = makeWindow()
        defer {
            closeAllModals(window: window)
            window.close()
        }
        let footer = ModalInteractions(acceptTitle: "Join", cancelTitle: "Cancel")
        let modal = ExplicitFooterModal(try makeScreen(), modalInteractions: footer)
        present(modal, in: window)

        var accept: TextButton?
        var cancel: TextButton?
        footer.updateDone { accept = $0 }
        footer.updateCancel { cancel = $0 }
        XCTAssertIdentical(accept, modal.acceptButton)
        XCTAssertIdentical(cancel, modal.cancelButton)
    }
}
