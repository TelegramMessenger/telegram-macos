import XCTest
import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramTheme
@testable import InputDataUI
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI

final class InputDataModalNavigationTests: XCTestCase {
    private final class FormModal: LoomModalController {
        override var usesActivePageChrome: Bool { true }
        override var headerContentInset: CGFloat { 56 }
    }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private final class ObservingLoomPage: LoomScreenController {
        var onAppearanceEvent: ((String) -> Void)?

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            onAppearanceEvent?("willAppear")
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onAppearanceEvent?("didAppear")
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            onAppearanceEvent?("willDisappear")
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            onAppearanceEvent?("didDisappear")
        }
    }

    func testPushAndPopTransferAppearanceCallbacksToTheVisibleForm() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        func page(_ title: String) throws -> ObservingLoomPage {
            let document = try LoomCompiler.compile("title \"\(title)\"\nScreen { Text(\"Page\") }", prelude: LoomPrelude.telegram)
            return try ObservingLoomPage(.binary(document.encoded()), environment: environment)
        }
        var events: [String] = []
        let root = try page("Providers")
        let child = try page("API Key")
        root.onAppearanceEvent = { events.append("root.\($0)") }
        let modal = LoomModalController(root)
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)
        events.removeAll()

        let appeared = expectation(description: "Child page appeared")
        child.onAppearanceEvent = { event in
            events.append("child.\(event)")
            if event == "didAppear" {
                appeared.fulfill()
            }
        }
        modal.push(child, animated: false)
        wait(for: [appeared], timeout: 2)
        XCTAssertTrue(modal.currentPage === child)
        XCTAssertEqual(events, ["root.willDisappear", "child.willAppear", "root.didDisappear", "child.didAppear"])

        events.removeAll()
        child.onAppearanceEvent = { events.append("child.\($0)") }
        modal.pop(animated: false)
        XCTAssertTrue(modal.currentPage === root)
        XCTAssertEqual(events, ["child.willDisappear", "root.willAppear", "child.didDisappear", "root.didAppear"])
    }

    private func makeLoomPage(_ title: String, waitsForReady: Bool = false, buttonKey: String? = nil) throws -> LoomScreenController {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let source = """
        title "\(title)"
        \(waitsForReady ? "meta ready = \"loaded\"" : "")
        \(buttonKey.map { "meta button = \"\($0)\"" } ?? "")
        state loaded = false
        state activations = 0
        on primary() { activations = activations + 1 }
        Screen { Text("Page") }
        """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        return try LoomScreenController(.binary(document.encoded()), environment: environment)
    }

    func testLoomModalPushAndPopReleaseTheChild() throws {
        let root = try makeLoomPage("Root")
        let modal = LoomModalController(root, size: NSMakeSize(400, 300))
        _ = modal.view
        XCTAssertTrue(root.view.superview === modal.view)
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)

        weak var released: LoomScreenController?
        var closed = 0
        try autoreleasepool {
            let child = try makeLoomPage("Child")
            child.onClose = { closed += 1 }
            released = child
            modal.push(child, animated: false)
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            XCTAssertTrue(modal.currentPage === child)
            XCTAssertEqual(modal.modalHeader?.center?.title, "Child")
            modal.handlePrimary()
            XCTAssertEqual(child.loomView?.runtime.value(of: "activations"), .int(1))
            XCTAssertEqual(root.loomView?.runtime.value(of: "activations"), .int(0))
            modal.pop(animated: false)
            XCTAssertTrue(modal.currentPage === root)
            XCTAssertNil(child.view.superview)
        }
        XCTAssertEqual(closed, 1)
        XCTAssertNil(released)
    }

    func testEscapingAnUnreadyPageKeepsTheVisiblePageAndCancelsThePush() throws {
        let root = try makeLoomPage("Root")
        let modal = LoomModalController(root)
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)

        let child = try makeLoomPage("Child", waitsForReady: true)
        var closed = 0
        child.onClose = { closed += 1 }
        modal.push(child, animated: false)
        XCTAssertTrue(modal.currentPage === root)
        modal.handlePrimary()
        XCTAssertEqual(root.loomView?.runtime.value(of: "activations"), .int(0))
        _ = modal.escapeKeyAction()
        child.set("loaded", .bool(true))
        RunLoop.main.run(until: Date().addingTimeInterval(0.55))
        XCTAssertTrue(modal.currentPage === root)
        XCTAssertNil(child.view.superview)
        XCTAssertEqual(closed, 1)
    }

    func testFinishingAPushedPageReturnsItsResultAndRevealsTheRoot() throws {
        let root = try makeLoomPage("Profile")
        let modal = LoomModalController(root)
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)

        let editor = try makeLoomPage("Instructions")
        var results: [Value] = []
        editor.onResult = { results.append($0) }
        modal.push(editor, animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertTrue(modal.currentPage === editor)

        editor.finish(.string("Updated"))
        XCTAssertEqual(results, [.string("Updated")])
        XCTAssertTrue(modal.currentPage === root)
    }

    func testPushedFormOwnsTheSharedModalChromeUntilBack() throws {
        let environment = LoomUIEnvironment {
            var palette = LoomTheme.light
            palette.images = { _ in theme.icons.chatActionsActive }
            return LoomUIContext(theme: palette, localize: { $0 })
        }
        func form(_ title: String, button: String, usesDynamicTitle: Bool = true) throws -> LoomScreenController {
            let buttonSource = usesDynamicTitle ? """
            meta buttonState = "button"
            state button = ["title": "\(button)", "enabled": false]
            """ : ""
            let source = """
            title "\(title)"
            meta button = "\(button)"
            meta rightButton = "more"
            \(buttonSource)
            state more = ["image": "more", "label": "\(title) Options"]
            state action = ""
            on primary() { action = "primary" }
            on rightButton() { action = "more" }
            on close() { action = "close" }
            Screen { Text("Page") }
            """
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
            return try LoomScreenController(.binary(document.encoded()), environment: environment)
        }

        let recipient = try form("Choose Recipient", button: "Continue")
        let interactions = ModalInteractions(acceptTitle: "Continue", singleButton: true)
        let modal = FormModal(recipient, modalInteractions: interactions)
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)

        let amount = try form("Send Money", button: "Send Grams")
        let amountInput = NSTextView()
        amount.hostedTextInputResponder = { amountInput }
        modal.push(amount, animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))

        XCTAssertTrue(modal.currentPage === amount)
        XCTAssertTrue(modal.firstResponder() === amountInput)
        XCTAssertEqual(amount.becomeFirstResponder(), true)
        XCTAssertEqual(amount.modalTopInset, 56)
        XCTAssertEqual(recipient.modalTopInset, 56)
        XCTAssertEqual(interactions.acceptTitle, "Send Grams")
        XCTAssertEqual(modal.modalHeader?.center?.title, "Send Money")
        XCTAssertEqual(modal.modalHeader?.right?.accessibilityLabel, "Send Money Options")
        modal.modalHeader?.right?.handler?()
        XCTAssertEqual(amount.loomView?.runtime.value(of: "action"), .string("more"))
        modal.handlePrimary()
        XCTAssertEqual(amount.loomView?.runtime.value(of: "action"), .string("primary"))
        modal.close()
        XCTAssertEqual(amount.loomView?.runtime.value(of: "action"), .string("close"))
        XCTAssertEqual(recipient.loomView?.runtime.value(of: "action"), .string(""))

        amount.set("button", .record(["title": .string("Send 2 Grams"), "enabled": .bool(true)]))
        amount.loomView?.updateNow()
        XCTAssertEqual(interactions.acceptTitle, "Send 2 Grams")

        _ = modal.escapeKeyAction()
        XCTAssertTrue(modal.currentPage === recipient)
        XCTAssertFalse(modal.firstResponder() === amountInput)
        XCTAssertEqual(interactions.acceptTitle, "Continue")
        XCTAssertEqual(modal.modalHeader?.right?.accessibilityLabel, "Choose Recipient Options")
        XCTAssertEqual(modal.modalHeader?.center?.title, "Choose Recipient")

        let words = try form("Secret Phrase", button: "Done", usesDynamicTitle: false)
        modal.push(words, animated: false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertTrue(modal.currentPage === words)
        XCTAssertEqual(interactions.acceptTitle, "Done")
        modal.pop(animated: false)
        XCTAssertTrue(modal.currentPage === recipient)
        XCTAssertEqual(interactions.acceptTitle, "Continue")
    }

    func testButtonlessModalWithFullHeaderInsetKeepsTheFullContentHeight() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let source = """
        title "Wallet"
        ScrollView { Spacer().frame(height: 240) }
        """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let binary = try document.encoded()
        let frame = NSMakeRect(0, 0, 500, 800)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = View(frame: frame)
        defer { window.close() }

        let standardScreen = try LoomScreenController(.binary(binary), environment: environment)
        let standard = LoomModalController(standardScreen)
        let standardPresentation = Modal(controller: standard, for: window, animated: false, isOverlay: false, animationType: .bottomToCenter)
        standardScreen.loomView?.updateNow()
        standard.measure(size: frame.size)
        XCTAssertEqual(standardScreen.modalTopInset, 46)
        XCTAssertEqual(standardScreen.listHeight, 240)
        XCTAssertEqual(standardPresentation.containerView.frame.height, 286)

        let walletScreen = try LoomScreenController(.binary(binary), environment: environment)
        let wallet = FormModal(walletScreen)
        let walletPresentation = Modal(controller: wallet, for: window, animated: false, isOverlay: false, animationType: .bottomToCenter)
        walletScreen.loomView?.updateNow()
        wallet.measure(size: frame.size)
        XCTAssertEqual(walletScreen.modalTopInset, 56)
        XCTAssertEqual(walletScreen.listHeight, 240)
        XCTAssertEqual(walletPresentation.containerView.frame.height, 296)
    }

    func testModalHeaderBlurFollowsScrollWithAScreenCallbackInstalled() throws {
        let blurEnabled = System.blurEnabled
        System.blurEnabled = true
        defer { System.blurEnabled = blurEnabled }

        for (header, hasBlur, hidesInactiveHeaderTitle) in [
            ("title \"Options\"", true, false),
            ("title \"Gifting.Title\"\nmeta closeButton = true", true, true),
            ("meta closeButton = true", true, false),
            ("meta header = false", false, false)
        ] {
            let source = """
            meta presentation = "modal"
            \(header)
            ScrollView { Spacer().frame(height: 800) }.fillHeight()
            """
            let binary = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded()
            let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
            let modal = try XCTUnwrap(LoomScreens.make(.binary(binary), environment: environment, account: nil, hidesInactiveHeaderTitle: hidesInactiveHeaderTitle) as? LoomModalController)
            let frame = NSMakeRect(0, 0, 500, 500)
            let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = View(frame: frame)
            defer { window.close() }

            let presentation = Modal(controller: modal, for: window, animated: false, isOverlay: false, animationType: .bottomToCenter)
            defer { presentation.close(animationType: .noneDelayed(duration: 0)) }
            presentation.show()
            modal.measure(size: frame.size)
            let view = try XCTUnwrap(modal.screen.loomView)
            view.updateNow()
            let scroll = try XCTUnwrap(view.firstScroll())

            func firstView<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
                (view as? T) ?? view.subviews.lazy.compactMap { firstView(type, in: $0) }.first
            }
            if !hasBlur {
                view.scroll(scroll, by: 1)
                XCTAssertNil(firstView(EdgeEffectView.self, in: presentation.containerView))
                continue
            }
            let blur = try XCTUnwrap(firstView(EdgeEffectView.self, in: presentation.containerView))
            let layer = try XCTUnwrap(blur.layer)
            let title = try XCTUnwrap(firstView(LoomAttributedText.self, in: presentation.containerView)?.superview)
            let titleLayer = try XCTUnwrap(title.layer)
            let mask = try XCTUnwrap(modal.view.layer?.mask as? CAGradientLayer)
            let idleTitleOpacity: Float = hidesInactiveHeaderTitle ? 0 : 1
            if hidesInactiveHeaderTitle {
                XCTAssertEqual(title.accessibilityValue() as? String, "Gifting.Title")
            }
            XCTAssertFalse(blur.isHidden)
            XCTAssertEqual(blur.frame.height, 56)
            XCTAssertEqual(scroll.contentInsetTop, 46)
            XCTAssertEqual(scroll.scrollOffset.y, 0)
            XCTAssertEqual(layer.opacity, 0.02)
            XCTAssertEqual(titleLayer.opacity, idleTitleOpacity)
            XCTAssertEqual(mask.locations?[1], 0)

            var observedOffset: CGFloat?
            modal.screen.onScroll = { offset, _ in observedOffset = offset }
            view.scroll(scroll, by: scroll.contentInsetTop)
            XCTAssertEqual(layer.opacity, 0.02)
            XCTAssertEqual(titleLayer.opacity, idleTitleOpacity)
            XCTAssertEqual(mask.locations?[1], 0)

            view.scroll(scroll, by: 1)
            XCTAssertEqual(observedOffset, scroll.contentInsetTop + 1)
            XCTAssertEqual(layer.opacity, 1)
            XCTAssertEqual(titleLayer.opacity, 1)
            XCTAssertGreaterThan(mask.locations?[1].doubleValue ?? 0, 0)
            XCTAssertTrue(layer.sublayers?.contains { $0.filters?.isEmpty == false } == true)
            XCTAssertEqual(layer.animation(forKey: "opacity")?.duration, 0.2)
            if hidesInactiveHeaderTitle {
                XCTAssertEqual(titleLayer.animation(forKey: "opacity")?.duration, 0.2)
            }

            view.scroll(scroll, by: -scroll.scrollOffset.y)
            XCTAssertEqual(layer.opacity, 0.02)
            XCTAssertEqual(titleLayer.opacity, idleTitleOpacity)
            XCTAssertEqual(mask.locations?[1], 0)
        }
    }

    func testGiftRecipientSearchStartsBelowHeaderAndScrollsWithResults() throws {
        try assertGiftRecipientHeaderStaysActive(limit: 1, blurEnabled: true)
    }

    func testMultiSelectGiftRecipientHeaderStaysActive() throws {
        try assertGiftRecipientHeaderStaysActive(limit: 10, blurEnabled: true)
    }

    func testGiftRecipientHeaderKeepsItsMaskWithBlurDisabled() throws {
        try assertGiftRecipientHeaderStaysActive(limit: 1, blurEnabled: false)
    }

    private func assertGiftRecipientHeaderStaysActive(limit: Int, blurEnabled: Bool) throws {
        let previousBlurEnabled = System.blurEnabled
        System.blurEnabled = blurEnabled
        defer { System.blurEnabled = previousBlurEnabled }

        var packages = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { packages.deleteLastPathComponent() }
        let binary = packages.appendingPathComponent("SelectPeersUI/Sources/SelectPeersUI/Loom/app.peer_picker.loomb")
        let bundleURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).bundle")
        defer { try? FileManager.default.removeItem(at: bundleURL) }
        let resources = bundleURL.appendingPathComponent("Contents/Resources/Loom")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "test.loom.\(UUID().uuidString)", "CFBundlePackageType": "BNDL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        try FileManager.default.copyItem(at: binary, to: resources.appendingPathComponent(binary.lastPathComponent))
        let bundle = try XCTUnwrap(Bundle(url: bundleURL))
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record(["ready": .bool(true), "selected": .list([]), "limit": .int(limit), "okTitle": .string("OK")]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            let rows: [Value] = (0..<40).map { .record(["id": .string("row-\($0)"), "kind": .string("separator"), "title": .string("Contact \($0)")]) }
            update(.record(["ready": .bool(true), "revision": .int(1), "items": .list(rows)]))
            return {}
        }
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let single = limit == 1
        let title = single ? "Send a Gift" : "Gift Telegram Premium"
        let modal = try XCTUnwrap(LoomScreens.make(.bundled(id: "app.peer_picker", bundle: bundle), environment: environment, account: nil, title: title, libraries: libraries, meta: single ? ["button": .null] : [:]) as? LoomModalController)
        let frame = NSMakeRect(0, 0, 500, 500)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = View(frame: frame)
        defer { window.close() }

        let presentation = Modal(controller: modal, for: window, animated: true, isOverlay: false, animationType: .bottomToCenter)
        defer { presentation.close(animationType: .noneDelayed(duration: 0)) }
        presentation.show()
        modal.measure(size: frame.size)
        let view = try XCTUnwrap(modal.screen.loomView)
        view.updateNow()

        func headerBlur(in view: NSView) -> EdgeEffectView? {
            (view as? EdgeEffectView) ?? view.subviews.lazy.compactMap { headerBlur(in: $0) }.first
        }
        let scroll = try XCTUnwrap(view.firstScroll())
        let search = try XCTUnwrap(view.element(id: "search"))
        let searchView = try XCTUnwrap(view.nativeView(for: search))
        let blur = try XCTUnwrap(headerBlur(in: presentation.containerView))
        let blurLayer = try XCTUnwrap(blur.layer)
        XCTAssertEqual(modal.modalHeader?.center?.title, title)
        XCTAssertEqual(modal.modalInteractions == nil, single)
        XCTAssertEqual(scroll.contentInsetTop, 46)
        XCTAssertEqual(blurLayer.sublayers?.contains { $0.filters?.isEmpty == false } == true, blurEnabled)

        for offset: CGFloat in [0, 4, 46, 47, 0] {
            view.scroll(scroll, by: offset - scroll.scrollOffset.y)
            XCTAssertEqual(scroll.scrollOffset.y, offset)
            let searchFrame = CGRect(x: 10, y: 60 - offset, width: 340, height: 30)
            XCTAssertEqual(view.absoluteFrame(search), searchFrame)
            XCTAssertEqual(view.convert(searchView.bounds, from: searchView), searchFrame)
            XCTAssertFalse(blur.isHidden)
            XCTAssertEqual(blur.frame.height, 56)
            XCTAssertEqual(blurLayer.opacity, 1, "Scroll offset \(offset)")
            XCTAssertNil(blurLayer.animation(forKey: "opacity"), "Scroll offset \(offset)")
            let mask = try XCTUnwrap(modal.view.layer?.mask as? CAGradientLayer)
            let locations = try XCTUnwrap(mask.locations)
            XCTAssertEqual(locations.first?.doubleValue, 0)
            XCTAssertEqual(try XCTUnwrap(locations.dropFirst().first).doubleValue * Double(mask.bounds.height), 56, accuracy: 0.001, "Scroll offset \(offset)")
            XCTAssertNil(mask.animation(forKey: "locations"))
        }
    }

    func testWithdrawalPasswordUsesTheSharedButtonAndRestoresItOnBack() throws {
        let root = try makeLoomPage("Withdraw")
        let interactions = ModalInteractions(acceptTitle: "Withdraw", accept: {}, singleButton: true)
        let modal = LoomModalController(root, modalInteractions: interactions)
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)

        let buttonKey = "Modal.OK"
        let password = try makeLoomPage("Password", buttonKey: buttonKey)
        InputPasswordLoomLibrary.push(password, in: modal)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        XCTAssertTrue(modal.currentPage === password)
        XCTAssertEqual(interactions.acceptTitle, password.localize(buttonKey))

        modal.handlePrimary()
        XCTAssertEqual(password.loomView?.runtime.value(of: "activations"), .int(1))
        XCTAssertEqual(root.loomView?.runtime.value(of: "activations"), .int(0))
        modal.pop(animated: false)
        XCTAssertEqual(interactions.acceptTitle, "Withdraw")

        modal.handlePrimary()
        XCTAssertTrue(modal.currentPage === root)
        XCTAssertEqual(root.loomView?.runtime.value(of: "activations"), .int(1))
    }

    func testClosingReleasesVisibleHiddenAndPendingPages() throws {
        weak var releasedRoot: LoomScreenController?
        weak var releasedModal: LoomModalController?
        weak var first: LoomScreenController?
        weak var second: LoomScreenController?
        weak var pending: LoomScreenController?
        var closed: [String] = []
        try autoreleasepool {
            let root = try makeLoomPage("Root")
            let modal = LoomModalController(root)
            releasedRoot = root
            releasedModal = modal
            root.onClose = { closed.append("root") }
            _ = modal.view
            modal.viewWillAppear(false)
            modal.viewDidAppear(false)
            for title in ["first", "second", "pending"] {
                let page = try makeLoomPage(title, waitsForReady: title == "pending")
                page.onClose = { closed.append(title) }
                switch title {
                case "first": first = page
                case "second": second = page
                default: pending = page
                }
                modal.push(page, animated: false)
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
            }
            XCTAssertTrue(modal.currentPage === second)
            modal.viewWillDisappear(false)
            modal.viewDidDisappear(false)
            XCTAssertTrue(modal.currentPage === root)
        }
        XCTAssertEqual(closed, ["pending", "second", "first", "root"])
        XCTAssertNil(releasedModal)
        XCTAssertNil(releasedRoot)
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertNil(pending)
    }

    func testScrollStateAndScrollEndDistanceFollowTableViewOffsets() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let source = """
        meta scrollState = "offset"
        meta scrollEndDistance = 240
        state offset = 0
        state ends = 0
        on scrollEnd() { ends = ends + 1 }
        ScrollView { VStack(spacing: 0) { for i in range(40) { Text("Row \\(i)").frame(height: 50) } } }
        """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        let screen = try LoomScreenController(.binary(document.encoded()), environment: environment)
        let modal = LoomModalController(screen, size: NSMakeSize(300, 400))
        _ = modal.view
        modal.viewWillAppear(false)
        modal.viewDidAppear(false)
        let view = try XCTUnwrap(screen.loomView)
        let scroll = try XCTUnwrap(view.firstScroll())
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "offset"), .double(Double(scroll.scrollOffset.y - scroll.contentInsetTop)))
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 0)
        view.scroll(scroll, by: 100)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "offset"), .double(Double(scroll.scrollOffset.y - scroll.contentInsetTop)))
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 0)
        let end = scroll.contentSize.height - scroll.contentInsetBottom - scroll.frame.height
        view.scroll(scroll, by: end - 200 - scroll.scrollOffset.y)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 1, "within 240 pt of the end")
        view.scroll(scroll, by: -10)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "ends")?.asInt, 2, "any scroll near the end asks again, as legacy loadMoreIfNeeded")
    }

    func testFixedPresentationReachesTheModalAndCustomModals() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let binary = try LoomScreenBuild.binary(at: URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/InputDataUI/Loom/input.options.loomb"), profile: .telegram)
        let presentation = theme
        let plain = try XCTUnwrap(LoomScreens.make(.binary(binary), environment: environment, account: nil, title: "Options") as? LoomModalController)
        XCTAssertNil(plain.presentation)
        XCTAssertTrue(plain.headerEdgeOnlyWhenActive)
        let persistentEdge = LoomModalController(try makeLoomPage("Options"), keepsHeaderEdgeVisible: true)
        XCTAssertFalse(persistentEdge.headerEdgeOnlyWhenActive)
        let fixed = try XCTUnwrap(LoomScreens.make(.binary(binary), environment: environment, account: nil, title: "Options", presentation: presentation) as? LoomModalController)
        XCTAssertTrue(fixed.presentation === presentation)
        XCTAssertNotNil(fixed.leftModalHeader)
        _ = fixed.view
        fixed.updateLocalizationAndTheme(theme: presentation)
        var made: LoomModalController?
        let custom = LoomScreens.make(.binary(binary), environment: environment, account: nil, title: "Options", modal: { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            made = modal
            return modal
        }, presentation: presentation) as? LoomModalController
        XCTAssertTrue(custom === made)
        XCTAssertTrue(custom?.presentation === presentation)
    }

    func testDocumentCanOptIntoAFullModalHeaderInset() throws {
        let root = try makeLoomPage("Settings")
        let modal = LoomModalController(root)
        XCTAssertEqual(root.modalTopInset, 46)

        modal.meta["headerContentInset"] = .int(56)
        XCTAssertEqual(root.modalTopInset, 56)

        for invalid in [Value.int(-1), .double(.infinity), .bool(true), .string("56")] {
            modal.meta["headerContentInset"] = invalid
            XCTAssertEqual(root.modalTopInset, 46)
        }

        let custom = FormModal(try makeLoomPage("Custom"))
        custom.meta["headerContentInset"] = .int(60)
        XCTAssertEqual(custom.screen.modalTopInset, 56)

        modal.meta["header"] = .bool(false)
        modal.meta["headerContentInset"] = .double(56)
        XCTAssertEqual(root.modalTopInset, 0)
    }

    func testDocumentCanPositionThePrimaryButtonWithinItsFooter() throws {
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let source = """
        title "Price"
        meta presentation = "modal"
        meta button = "OK"
        meta buttonHeight = 70
        meta buttonInset = 10
        ScrollView { Spacer().frame(height: 120) }
        """
        let binary = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram).encoded()
        let modal = try XCTUnwrap(LoomScreens.make(.binary(binary), environment: environment, account: nil) as? LoomModalController)
        let frame = NSMakeRect(0, 0, 500, 700)
        let window = Window(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = View(frame: frame)
        defer { window.close() }
        let presentation = Modal(controller: modal, for: window, animated: false, isOverlay: false, animationType: .bottomToCenter)
        modal.screen.loomView?.updateNow()
        modal.measure(size: frame.size)
        presentation.containerView.layoutSubtreeIfNeeded()

        func primaryButton(in view: NSView) -> TextButton? {
            (view as? TextButton) ?? view.subviews.lazy.compactMap { primaryButton(in: $0) }.first
        }
        let button = try XCTUnwrap(primaryButton(in: presentation.containerView))
        XCTAssertEqual(button.superview?.frame.height, 70)
        XCTAssertEqual(button.frame, NSMakeRect(20, 10, 300, 40))
    }
}
