import AppKit
import InputDataUI
import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit
import XCTest
@testable import PreviewSenderUI

final class PreviewSenderCaptionPasteTests: XCTestCase {
    private final class CaptionControl: LoomNativeControl {
        let textView = UITextView(frame: NSRect(x: 0, y: 0, width: 280, height: 40))
        var view: NSView { textView }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private final class SessionState {
        var initial: Value = .null
    }

    private var window: Window?
    private var caption: CaptionControl?
    private var pastes = 0

    override func tearDown() {
        if let window {
            closeAllModals(window: window)
            window.close()
        }
        window = nil
        caption = nil
        pastes = 0
        super.tearDown()
    }

    private func presentPreviewSender() throws -> (Window, LoomModalController, NSTextView) {
        UITestBootstrap.install()
        let caption = CaptionControl()
        caption.textView.interactions.processPaste = { [weak self] _ in
            self?.pastes += 1
            return true
        }
        self.caption = caption

        let state = SessionState()
        let libraries = LoomLibraries([LoomTelegramLibraries.previewSender])
        libraries.implementSource("previewSender.state") { _, _, update in
            DispatchQueue.main.async {
                guard case var .record(fields) = state.initial else { return }
                fields["ready"] = .bool(true)
                fields["isPreparing"] = .bool(false)
                fields["mode"] = .string("media")
                fields["totalCount"] = .int(1)
                update(.record(fields))
            }
            return {}
        }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let made = LoomScreens.make(
            .bundled(id: "media.preview_sender", bundle: .module),
            environment: environment,
            account: nil,
            libraries: libraries,
            media: { element, _ in element.style.image == "previewSender.caption" ? caption : nil },
            modal: PreviewSenderLoomLibrary.makeModal(caption: { [weak caption] in caption?.textView.inputView }, configure: { _, _ in })
        )
        let modal = try XCTUnwrap(made as? LoomModalController)
        state.initial = try XCTUnwrap(modal.screen.document.state.first { $0.name == "session" }).initial

        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 420, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        self.window = window
        let appeared = expectation(description: "preview sender appeared")
        modal.onAppear = {
            $0.onAppear = nil
            appeared.fulfill()
        }
        showModal(with: modal, for: window, animated: false)
        wait(for: [appeared], timeout: 2)
        modal.screen.loomView?.updateNow()

        let input = caption.textView.inputView
        XCTAssertTrue(input.window === window, "the caption must be mounted in the preview sender")
        return (window, modal, input)
    }

    private func commandV(_ window: Window) {
        window.pasteToFirstResponder(NSApp as Any)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testCommandVInTheFocusedCaptionReachesTheCaptionPasteHandler() throws {
        let (window, modal, input) = try presentPreviewSender()
        XCTAssertTrue(window.makeFirstResponder(input))
        XCTAssertTrue(modal.firstResponder() === input)

        commandV(window)

        XCTAssertEqual(pastes, 1, "Cmd+V must reach the caption, which adds pasted images to the album and pastes text")
        XCTAssertTrue(window.firstResponder === input, "Cmd+V must not move focus off the caption")

        commandV(window)
        XCTAssertEqual(pastes, 2)
        XCTAssertTrue(window.firstResponder === input)
    }

    func testCommandVWithNothingFocusedGoesToTheCaption() throws {
        let (window, _, input) = try presentPreviewSender()
        _ = window.makeFirstResponder(nil)
        XCTAssertFalse(window.firstResponder === input)

        commandV(window)

        XCTAssertEqual(pastes, 1)
        XCTAssertTrue(window.firstResponder === input)
    }
}
