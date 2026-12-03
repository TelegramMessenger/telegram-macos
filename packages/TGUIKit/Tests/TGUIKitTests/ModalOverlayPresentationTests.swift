import XCTest
import AppKit
import LoomUI
@testable import TGUIKit
@testable import LoomAppKit

final class ModalOverlayPresentationTests: XCTestCase {
    private final class Dialog: ModalViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            readyOnce()
        }
    }

    private var windows: [Window] = []

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    override func tearDown() {
        LoomModalView.resolveWindowTarget = nil
        LoomModalView.isExternalOverlayRoot = nil
        modalExternalOverlayRoot = nil
        for window in windows {
            closeAllModals(window: window)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.4))
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        super.tearDown()
    }

    private func makeWindow(_ size: NSSize) -> Window {
        let window = Window(contentRect: NSRect(origin: NSPoint(x: -2400, y: 100), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        windows.append(window)
        return window
    }

    private func dialog(in window: Window, isOverlay: Bool = false) -> Dialog {
        let controller = Dialog(frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        showModal(with: controller, for: window, isOverlay: isOverlay, animated: false)
        return controller
    }

    private func waitForClose(_ controller: Dialog, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(2)
        while controller.modal != nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(controller.modal, file: file, line: line)
    }

    func testSourceRetainsItsViewAndFullWindowOverlayClosesIndependently() throws {
        let main = makeWindow(NSSize(width: 900, height: 800))
        let source = makeWindow(NSSize(width: 420, height: 600))
        source.modalPresentationParent = main
        let content = source.contentView
        let frame = source.frame
        let controller = dialog(in: source)
        let retainedModal = try XCTUnwrap(controller.modal)
        let overlay = retainedModal.window
        XCTAssertFalse(overlay === main)
        XCTAssertFalse(overlay === source)
        XCTAssertTrue(overlay.parent === source)
        XCTAssertFalse(overlay.isOpaque)
        XCTAssertEqual(overlay.frame.size, main.contentView!.bounds.size)
        XCTAssertTrue(hasModals(main) && hasModals(source))
        controller.close()
        waitForClose(controller)
        XCTAssertNil(overlay.parent)
        XCTAssertFalse(overlay.isVisible)
        XCTAssertTrue(source.isVisible)
        XCTAssertTrue(source.contentView === content)
        XCTAssertEqual(source.frame, frame)
        XCTAssertFalse(hasModals(source))
    }

    func testSameTypeNestedDialogsKeepRemainingDialogInEitherCloseOrder() throws {
        for closeLowerFirst in [false, true] {
            let main = makeWindow(NSSize(width: 900, height: 800))
            let source = makeWindow(NSSize(width: 420, height: 600))
            source.modalPresentationParent = main
            let lower = dialog(in: source)
            let overlay = try XCTUnwrap(lower.modal).window
            let upper = dialog(in: main)
            XCTAssertTrue(upper.modal?.window === overlay)
            XCTAssertNotNil(lower.modal)
            let first = closeLowerFirst ? lower : upper
            let remaining = closeLowerFirst ? upper : lower
            first.close()
            waitForClose(first)
            XCTAssertNotNil(remaining.modal)
            XCTAssertTrue(overlay.isVisible)
            XCTAssertTrue(overlay.parent === source)
            remaining.close()
            waitForClose(remaining)
            XCTAssertFalse(overlay.isVisible)
            XCTAssertNil(overlay.parent)
        }
    }

    func testSourceCleanupAndUnrelatedSameTypeDialogsAreIsolated() throws {
        let main = makeWindow(NSSize(width: 900, height: 800))
        let source = makeWindow(NSSize(width: 420, height: 600))
        source.modalPresentationParent = main
        let lower = dialog(in: source)
        let upper = dialog(in: main)
        let overlay = try XCTUnwrap(lower.modal).window
        let unrelated = makeWindow(NSSize(width: 600, height: 600))
        let other = dialog(in: unrelated)
        XCTAssertTrue(other.modal?.window === unrelated)
        XCTAssertNotNil(lower.modal)
        XCTAssertNotNil(upper.modal)
        closeAllModals(window: source)
        waitForClose(lower)
        waitForClose(upper)
        XCTAssertFalse(overlay.isVisible)
        XCTAssertNotNil(other.modal)
        other.close()
        waitForClose(other)
    }

    func testSourceCloseDismissesLoomNoticeAndLegacyDialogInSharedOverlay() throws {
        let main = makeWindow(NSSize(width: 900, height: 800))
        let source = makeWindow(NSSize(width: 420, height: 600))
        source.modalPresentationParent = main
        LoomModalView.resolveWindowTarget = { requested in
            guard let requested = requested as? Window else { return nil }
            let native = ModalOverlayPresentation.resolve(for: requested)
            let target = native?.window ?? requested
            let overlay = native.map {
                LoomModalOverlayPresentation.adopt(
                    window: $0.window,
                    main: $0.mainWindow,
                    source: $0.sourceWindow,
                    retaining: $0,
                    observeClosing: $0.observeClosing
                )
            }
            return .init(window: target, parent: nil, inset: target.modalInset, overlay: overlay)
        }
        let notice = try XCTUnwrap(LoomModalView.present(NSView(), size: NSSize(width: 80, height: 80), for: source, animated: false, options: .contentBelowBackground))
        defer { notice.close(.noneDelayed(0)) }
        let legacy = dialog(in: main)
        let overlay = try XCTUnwrap(legacy.modal?.window)
        XCTAssertTrue(notice.window === overlay)
        XCTAssertTrue(overlay.parent === source)
        XCTAssertEqual(source.childWindows?.count, 1)
        XCTAssertTrue(notice.isPresented(in: main))
        XCTAssertTrue(notice.isPresented(in: source))

        var disappearCount = 0
        notice.onDisappear = { disappearCount += 1 }
        source.close()
        waitForClose(legacy)
        XCTAssertEqual(disappearCount, 1)
        XCTAssertNil(notice.superview)
        XCTAssertNil(overlay.parent)
    }

    func testOrdinaryModalsStayBelowAnExistingOverlayFromEitherFramework() throws {
        LoomModalView.isExternalOverlayRoot = isNativeModalOverlayRoot
        modalExternalOverlayRoot = LoomModalView.isOverlayRoot

        let nativeWindow = makeWindow(NSSize(width: 900, height: 800))
        let nativeOverlay = dialog(in: nativeWindow, isOverlay: true)
        let nativeRoot = try XCTUnwrap(nativeOverlay.modal?.containerView.superview)
        let notice = try XCTUnwrap(LoomModalView.present(NSView(), size: NSSize(width: 80, height: 80), for: nativeWindow, animated: false, options: .contentBelowBackground))
        defer { notice.close(.noneDelayed(0)) }
        let nativeSubviews = nativeWindow.contentView!.subviews
        let nativeOverlayIndex = try XCTUnwrap(nativeSubviews.firstIndex(of: nativeRoot))
        XCTAssertLessThan(try XCTUnwrap(nativeSubviews.firstIndex(of: notice.content)), nativeOverlayIndex)
        XCTAssertLessThan(try XCTUnwrap(nativeSubviews.firstIndex(of: notice)), nativeOverlayIndex)

        let loomWindow = makeWindow(NSSize(width: 900, height: 800))
        let loomOverlay = try XCTUnwrap(LoomModalView.present(NSView(), size: NSSize(width: 80, height: 80), for: loomWindow, animated: false, options: .overlay))
        defer { loomOverlay.close(.noneDelayed(0)) }
        let native = dialog(in: loomWindow)
        let nativeModalRoot = try XCTUnwrap(native.modal?.containerView.superview)
        let loomSubviews = loomWindow.contentView!.subviews
        XCTAssertLessThan(try XCTUnwrap(loomSubviews.firstIndex(of: nativeModalRoot)), try XCTUnwrap(loomSubviews.firstIndex(of: loomOverlay)))
    }

    func testOrdinaryWindowKeepsItsExistingReplacementBehavior() throws {
        let window = makeWindow(NSSize(width: 900, height: 800))
        let first = dialog(in: window)
        XCTAssertTrue(first.modal?.window === window)
        let second = dialog(in: window)
        waitForClose(first)
        XCTAssertTrue(second.modal?.window === window)
        second.close()
        waitForClose(second)
    }

}
