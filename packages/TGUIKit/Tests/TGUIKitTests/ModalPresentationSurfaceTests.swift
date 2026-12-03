import AppKit
import LoomUI
import XCTest
@testable import TGUIKit

final class ModalPresentationSurfaceTests: XCTestCase {
    private final class KeyWindow: Window {
        var fixtureMouseLocation: NSPoint?
        override var isKeyWindow: Bool { true }
        override var mouseLocationOutsideOfEventStream: NSPoint {
            fixtureMouseLocation ?? super.mouseLocationOutsideOfEventStream
        }
    }

    private final class FocusView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private class Controller: ModalViewController {
        let usesSurface: Bool
        let waitsForReady: Bool
        private(set) var events: [String] = []
        private(set) var resizeFrames: [NSSize] = []
        private(set) var resizeNotifications: [NSSize] = []

        init(usesSurface: Bool, waitsForReady: Bool = false) {
            self.usesSurface = usesSurface
            self.waitsForReady = waitsForReady
            super.init(frame: NSRect(x: 0, y: 0, width: 300, height: 190))
            bar = .init(height: 0)
        }

        override var shouldCloseAllTheSameModals: Bool { false }
        override var containerBackground: NSColor { .white }

        override func initializer() -> NSView {
            FocusView(frame: NSRect(x: 0, y: 0, width: 300, height: 190))
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            if !waitsForReady { readyOnce() }
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            events.append("willAppear:\(animated)")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            events.append("didAppear:\(animated)")
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            events.append("willDisappear:\(animated)")
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            events.append("didDisappear:\(animated)")
        }

        override func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
            super.updateFrame(frame, transition: transition)
            resizeFrames.append(frame.size)
        }

        override func didResizeView(_ size: NSSize, animated: Bool) {
            resizeNotifications.append(size)
        }

        override func returnKeyAction() -> KeyHandlerResult {
            events.append("return")
            return .invoked
        }

        override func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat) -> ModalPresentationSurface? {
            guard usesSurface else { return nil }
            let surface = LoomModalView.makeControllerSurface(
                view, size: bounds.size, in: parent,
                style: .init(dim: background.cgColor, background: containerBackground.cgColor, border: borderColor?.cgColor, cornerRadius: cornerRadius, inset: inset, closable: false)
            )
            surface.onBackgroundClick = { [weak self] in self?.modalBackgroundClick() }
            return .init(rootView: surface, containerView: surface.containerView, clippedContainerView: surface.clippedContainerView, resize: surface.resizeControllerSurface)
        }
    }

    private final class StandardController: Controller {
        private(set) var chrome: ModalStandardChrome?
        private(set) var interactionsAccepted = 0
        private(set) var closeButtonInvoked = 0
        private lazy var interactions = ModalInteractions(acceptTitle: "Apply", accept: { [weak self] in
            self?.interactionsAccepted += 1
        }, singleButton: true)

        override var dynamicSize: Bool { true }
        override var modalInteractions: ModalInteractions? { interactions }
        override var modalHeader: (left: ModalHeaderData?, center: ModalHeaderData?, right: ModalHeaderData?)? {
            (
                ModalHeaderData(handler: { [weak self] in
                    self?.closeButtonInvoked += 1
                    self?.close()
                }),
                ModalHeaderData(title: "Change Language?"),
                nil
            )
        }

        override func initializer() -> NSView {
            let view = super.initializer()
            view.wantsLayer = true
            return view
        }

        override func measure(size: NSSize) {
            modal?.resize(with: NSSize(width: min(size.width, 340), height: min(size.height - 190, 139)), animated: false)
        }

        override func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat, chrome: ModalStandardChrome) -> ModalPresentationSurface? {
            guard usesSurface else { return nil }
            self.chrome = chrome
            let surface = LoomModalView.makeControllerSurface(
                view, size: chrome.size, in: parent,
                style: .init(dim: background.cgColor, background: containerBackground.cgColor, border: borderColor?.cgColor, cornerRadius: cornerRadius, inset: inset, closable: false)
            )
            surface.onParentResize = chrome.parentResized
            return .init(rootView: surface, containerView: surface.containerView, clippedContainerView: surface.clippedContainerView, resize: surface.resizeControllerSurface)
        }
    }

    private final class FooterController: Controller {
        private lazy var interactions: ModalInteractions = {
            let value = ModalInteractions(acceptTitle: "OK", singleButton: true)
            value.shadowAsContentMask = false
            return value
        }()

        override var closable: Bool { false }
        override var modalInteractions: ModalInteractions? { interactions }

        override func initializer() -> NSView {
            let view = super.initializer()
            view.wantsLayer = true
            return view
        }

        override func makeModalPresentationSurface(in parent: NSView, borderColor: NSColor?, inset: CGFloat, chrome: ModalStandardChrome) -> ModalPresentationSurface? {
            guard usesSurface else { return nil }
            XCTAssertEqual(chrome.headerHeight, 0)
            XCTAssertEqual(chrome.footerHeight, 60)
            let surface = LoomModalView.makeControllerSurface(
                view, size: chrome.size, in: parent,
                style: .init(dim: background.cgColor, background: containerBackground.cgColor, border: borderColor?.cgColor, cornerRadius: cornerRadius, inset: inset, closable: false)
            )
            surface.mountControllerChrome(header: nil, footer: NSView())
            surface.onParentResize = chrome.parentResized
            return .init(rootView: surface, containerView: surface.containerView, clippedContainerView: surface.clippedContainerView, resize: surface.resizeControllerSurface)
        }
    }

    private final class SourceScalingController: Controller, ModalSourceScalingPresentation {
        override var containerBackground: NSColor { .clear }
        override var handleEvents: Bool { false }
        override func becomeFirstResponder() -> Bool? { nil }
    }

    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
    }

    override func tearDown() {
        ModalMorphContextSource.clear()
        super.tearDown()
    }

    func testSharedHostRetainsReadinessFocusKeysLookupAndDismissal() throws {
        let window = makeWindow()
        defer { window.close() }
        let controller = Controller(usesSurface: true, waitsForReady: true)
        showModal(with: controller, for: window, animated: false)
        let handle = try XCTUnwrap(controller.modal)
        XCTAssertTrue(handle.window === window)
        XCTAssertTrue(findModal(Controller.self) === controller)
        XCTAssertTrue(activeModalControllers(for: window).last === controller)
        XCTAssertTrue(controller.events.isEmpty)
        XCTAssertNil(handle.containerView.superview?.superview)

        controller.readyOnce()
        let root = try XCTUnwrap(handle.containerView.superview as? LoomModalView)
        XCTAssertTrue(root.superview === window.contentView)
        XCTAssertTrue(window.firstResponder === controller.view)
        XCTAssertEqual(controller.events, ["willAppear:true", "didAppear:false"])
        try sendKey(36, characters: "\r", to: window)
        try sendKey(76, characters: "\u{3}", to: window)
        XCTAssertEqual(controller.events.suffix(2), ["return", "return"])
        try sendKey(53, characters: "\u{1b}", to: window)
        waitForClose(controller)
        XCTAssertFalse(hasModals(window))
        XCTAssertNil(root.superview)
        XCTAssertEqual(controller.events.suffix(2), ["willDisappear:true", "didDisappear:true"])
        XCTAssertEqual(controller.events.filter { $0 == "didDisappear:true" }.count, 1)
    }

    func testControllerReleasesItsSurfaceAfterClose() throws {
        let window = makeWindow()
        defer { window.close() }
        let controller = Controller(usesSurface: true)
        weak var releasedSurface: LoomModalView?
        try autoreleasepool {
            showModal(with: controller, for: window, animated: false)
            let handle = try XCTUnwrap(controller.modal)
            releasedSurface = try XCTUnwrap(handle.containerView.superview as? LoomModalView)
            handle.close(animationType: .noneDelayed(duration: 0))
            waitForClose(controller)
        }
        XCTAssertNil(releasedSurface)
    }

    func testSourceScalingSurfaceMovesLiveContentAndPreservesCloseInterruption() throws {
        for interrupt in [false, true] {
            let window = makeWindow()
            defer { window.close() }
            let controller = SourceScalingController(usesSurface: true)
            let source = NSRect(x: 21, y: 48, width: 54, height: 36)
            showModal(with: controller, for: window, animationType: .scaleFrom(source))
            let handle = try XCTUnwrap(controller.modal)
            let container = handle.containerView
            let root = try XCTUnwrap(container.superview as? LoomModalView)
            XCTAssertTrue(root.superview === window.contentView)
            let motion = try XCTUnwrap(container.layer?.animation(forKey: "position") as? CASpringAnimation)
            XCTAssertEqual((motion.fromValue as? NSValue)?.pointValue, source.origin)
            XCTAssertEqual((motion.toValue as? NSValue)?.pointValue, container.frame.origin)
            XCTAssertEqual(motion.duration / Double(motion.speed), 0.30, accuracy: 0.001)

            let selected = View(frame: NSRect(x: 40, y: 10, width: 120, height: 70))
            controller.view.addSubview(selected)
            let original = selected.convert(selected.bounds, to: root)
            let target = NSRect(x: 376, y: 240, width: 80, height: 50)
            if interrupt {
                root.layer?.speed = 0
            }
            handle.close(animationType: .scaleToRect(target, selected))
            XCTAssertTrue(selected.superview === root)
            let landing = try XCTUnwrap(selected.layer?.animation(forKey: "position") as? CASpringAnimation)
            XCTAssertEqual((landing.fromValue as? NSValue)?.pointValue, original.origin)
            XCTAssertEqual((landing.toValue as? NSValue)?.pointValue, target.origin)
            XCTAssertEqual(landing.duration / Double(landing.speed), 0.25, accuracy: 0.001)

            if interrupt {
                XCTAssertTrue(root.superview === window.contentView)
                window.sendEvent(try mouseEvent(.leftMouseDown, at: NSPoint(x: 225, y: 160), in: window))
                XCTAssertNil(root.superview)
                XCTAssertNil(controller.modal)
            } else {
                waitForClose(controller)
                XCTAssertNil(root.superview)
            }
            XCTAssertEqual(controller.events.filter { $0 == "didDisappear:true" }.count, 1)
        }
    }

    func testLegacyAndLoomSurfacesShareDimAndPhysicalGeometry() throws {
        let window = makeWindow()
        defer { window.close() }
        let legacy = Controller(usesSurface: false)
        showModal(with: legacy, for: window, animated: false)
        let oldHandle = try XCTUnwrap(legacy.modal)
        let oldRoot = try XCTUnwrap(oldHandle.containerView.superview)
        let loom = Controller(usesSurface: true)
        showModal(with: loom, for: window, animated: false)
        let loomHandle = try XCTUnwrap(loom.modal)
        let loomRoot = try XCTUnwrap(loomHandle.containerView.superview as? LoomModalView)
        XCTAssertEqual(oldHandle.containerView.frame, loomHandle.containerView.frame)
        XCTAssertEqual(oldRoot.frame, loomRoot.frame)
        XCTAssertEqual(oldRoot.layer?.backgroundColor?.alpha ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(loomRoot.layer?.backgroundColor?.alpha ?? -1, 0.6, accuracy: 0.001)
        loomHandle.close(animationType: .noneDelayed(duration: 0))
        waitForClose(loom)
        XCTAssertEqual(oldRoot.layer?.backgroundColor?.alpha ?? -1, 0.6, accuracy: 0.001)

        let next = Controller(usesSurface: true)
        showModal(with: next, for: window, animated: false)
        let nextRoot = try XCTUnwrap(next.modal?.containerView.superview)
        let upper = Controller(usesSurface: false)
        showModal(with: upper, for: window, animated: false)
        XCTAssertEqual(nextRoot.layer?.backgroundColor?.alpha ?? -1, 0, accuracy: 0.001)
        upper.modal?.close(animationType: .noneDelayed(duration: 0))
        waitForClose(upper)
        XCTAssertEqual(nextRoot.layer?.backgroundColor?.alpha ?? -1, 0.6, accuracy: 0.001)
        closeAllModals(window: window)
        waitForClose(next)
        waitForClose(legacy)
    }

    func testPointerDismissalMatchesLegacyForControlRightDragAndOutsideClick() throws {
        for usesSurface in [false, true] {
            let window = makeWindow()
            defer { window.close() }
            let controller = Controller(usesSurface: usesSurface)
            showModal(with: controller, for: window, animated: false)
            let root = try XCTUnwrap(controller.modal?.containerView.superview)
            let outside = NSPoint(x: 30, y: 30)
            let inside = NSPoint(x: 250, y: 200)
            for (downFlags, upFlags): (NSEvent.ModifierFlags, NSEvent.ModifierFlags) in [(.control, .control), ([], .control)] {
                let down = try mouseEvent(.leftMouseDown, at: outside, modifiers: downFlags, in: window)
                root.mouseDown(with: down)
                let up = try mouseEvent(.leftMouseUp, at: outside, modifiers: upFlags, in: window)
                root.mouseUp(with: up)
                XCTAssertNotNil(controller.modal)
            }

            root.rightMouseDown(with: try mouseEvent(.rightMouseDown, at: outside, in: window))
            root.rightMouseUp(with: try mouseEvent(.rightMouseUp, at: outside, in: window))
            XCTAssertNotNil(controller.modal)

            root.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: window))
            root.mouseUp(with: try mouseEvent(.leftMouseUp, at: inside, in: window))
            XCTAssertNotNil(controller.modal)

            root.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: window))
            let originalOrigin = window.frame.origin
            window.setFrameOrigin(NSPoint(x: originalOrigin.x + 10, y: originalOrigin.y))
            root.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: window))
            XCTAssertNotNil(controller.modal)
            window.setFrameOrigin(originalOrigin)

            root.mouseDown(with: try mouseEvent(.leftMouseDown, at: outside, in: window))
            root.mouseUp(with: try mouseEvent(.leftMouseUp, at: outside, in: window))
            waitForClose(controller)
        }
    }

    func testResizePreservesControllerFrameAndNotifications() throws {
        for usesSurface in [false, true] {
            let window = makeWindow()
            defer { window.close() }
            let controller = Controller(usesSurface: usesSurface)
            showModal(with: controller, for: window, animated: false)
            let handle = try XCTUnwrap(controller.modal)
            let size = NSSize(width: 320, height: 200)
            let shellOnlySize = NSSize(width: 330, height: 210)
            handle.resize(with: size, animated: false)
            handle.resize(with: size, animated: false)
            handle.resize(with: shellOnlySize, animated: false, ignoreContainer: true)
            XCTAssertEqual(controller.resizeFrames, [size])
            XCTAssertEqual(controller.resizeNotifications, [size, size, shellOnlySize])
            XCTAssertEqual(handle.containerView.frame.size, NSSize(width: 332, height: 212))
            handle.close(animationType: .noneDelayed(duration: 0))
            waitForClose(controller)
        }
    }

    func testStandardChromeRetainsDynamicSizeAndNativeActions() throws {
        if NSImage(named: "Icon_Pip_Close") == nil {
            _ = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { _ in true }.setName("Icon_Pip_Close")
        }
        let window = makeWindow()
        defer { window.close() }
        let legacy = StandardController(usesSurface: false)
        let loom = StandardController(usesSurface: true)
        showModal(with: legacy, for: window, animated: false)
        showModal(with: loom, for: window, animated: false)
        let nativeHandle = try XCTUnwrap(legacy.modal)
        let loomHandle = try XCTUnwrap(loom.modal)
        let chrome = try XCTUnwrap(loom.chrome)
        XCTAssertNil(legacy.chrome)
        XCTAssertTrue(loomHandle.containerView.superview is LoomModalView)
        XCTAssertEqual(chrome.size, NSSize(width: 340, height: 255))
        XCTAssertEqual(chrome.headerHeight, 56)
        XCTAssertEqual(chrome.footerHeight, 60)

        window.setContentSize(NSSize(width: 335, height: 310))
        XCTAssertEqual(nativeHandle.containerView.frame, loomHandle.containerView.frame)
        XCTAssertEqual(legacy.view.frame, loom.view.frame)
        XCTAssertEqual(loom.resizeNotifications.last, NSSize(width: 335, height: 120))
        XCTAssertEqual(loom.view.frame.size, NSSize(width: 335, height: 236))
        XCTAssertNotNil(loom.view.layer?.mask)

        try sendKey(36, characters: "\r", to: window)
        try sendKey(76, characters: "\u{3}", to: window)
        XCTAssertEqual(loom.events.suffix(2), ["return", "return"])
        XCTAssertEqual(loom.interactionsAccepted, 0)
        chrome.accept()
        XCTAssertEqual(loom.interactionsAccepted, 1)
        chrome.close()
        waitForClose(loom)
        XCTAssertEqual(loom.closeButtonInvoked, 1)
        XCTAssertTrue(legacy.modal === nativeHandle)
        try sendKey(53, characters: "\u{1b}", to: window)
        waitForClose(legacy)
    }

    func testStandardFooterKeepsFixedBodyAndVisibleEdgeWithoutMask() throws {
        let window = makeWindow()
        defer { window.close() }
        let legacy = FooterController(usesSurface: false)
        let loom = FooterController(usesSurface: true)
        showModal(with: legacy, for: window, animated: false)
        showModal(with: loom, for: window, animated: false)
        let nativeHandle = try XCTUnwrap(legacy.modal)
        let loomHandle = try XCTUnwrap(loom.modal)
        let surface = try XCTUnwrap(loomHandle.containerView.superview as? LoomModalView)
        let edge = try XCTUnwrap(surface.clippedContainerView.subviews.first { $0 is EdgeEffectView })
        let bodySize = NSSize(width: 300, height: 190)
        XCTAssertEqual(loom.view.frame, legacy.view.frame)
        XCTAssertEqual(loom.view.frame.size, bodySize)
        XCTAssertEqual(loomHandle.containerView.frame, nativeHandle.containerView.frame)
        XCTAssertEqual(edge.frame, NSRect(x: 0, y: 180, width: 300, height: 70))
        XCTAssertFalse(edge.isHidden)
        XCTAssertNil(loom.view.layer?.mask)

        window.setContentSize(NSSize(width: 440, height: 360))
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(loomHandle.containerView.frame, nativeHandle.containerView.frame)
        XCTAssertEqual(loom.view.frame.size, bodySize)
        try sendKey(53, characters: "\u{1b}", to: window)
        XCTAssertNotNil(loom.modal)

        loomHandle.close(animationType: .noneDelayed(duration: 0))
        waitForClose(loom)
        nativeHandle.close(animationType: .noneDelayed(duration: 0))
        waitForClose(legacy)
    }

    func testPendingNativeMenuSnapshotKeepsTheNativeMorphPath() throws {
        let window = makeWindow()
        defer { window.close() }
        let controller = Controller(usesSurface: true, waitsForReady: true)
        showModal(with: controller, for: window)
        let colors = CGColorSpace(name: CGColorSpace.sRGB)!
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: colors, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        let image = try XCTUnwrap(pixels.makeImage())
        ModalMorphContextSource.register(image: image, screenRect: NSRect(x: 150, y: 150, width: 40, height: 40))
        controller.readyOnce()
        let root = try XCTUnwrap(controller.modal?.containerView.superview)
        XCTAssertFalse(root is LoomModalView)
        XCTAssertNil(ModalMorphContextSource.captureSnapshot())
        controller.modal?.close(animationType: .noneDelayed(duration: 0))
        waitForClose(controller)
    }

    private func makeWindow() -> KeyWindow {
        let window = KeyWindow(contentRect: NSRect(x: 130, y: 130, width: 501, height: 401), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        return window
    }

    private func mouseEvent(_ type: NSEvent.EventType, at location: NSPoint, modifiers: NSEvent.ModifierFlags = [], in window: KeyWindow) throws -> NSEvent {
        window.fixtureMouseLocation = location
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func sendKey(_ code: UInt16, characters: String, to window: Window) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        window.sendEvent(event)
    }

    private func waitForClose(_ controller: Controller, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(2)
        while controller.modal != nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(controller.modal, file: file, line: line)
    }
}
