import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramTheme
import TelegramContext
@testable import InputDataUI

final class LoomScreenRegistryTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }

    override func setUp() { UITestBootstrap.install() }

    private func makeBundle(id: String, document: Document) throws -> Bundle {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-registry-\(UUID().uuidString)")
        let bundleURL = root.appendingPathComponent("\(id).bundle")
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return try LoomTestFixtures.bundle(at: bundleURL, id: id, binary: document.encoded())
    }

    private func register(_ id: String, _ source: String, access: LoomAccess = .app, libraries: LoomLibraries = LoomTelegramLibraries.registry()) throws {
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        LoomScreenIndex.added[id] = LoomScreenEntry(source: .bundled(id: id, bundle: try makeBundle(id: id, document: document)), header: LoomScreenHeader(id: id, meta: document.meta), access: access)
        addTeardownBlock { LoomScreenIndex.added[id] = nil }
    }

    private final class Session: LoomScreenLibrary {
        let screen: (inout LoomScreenConfiguration) -> Void, attached: (LoomScreenController) -> Void
        private(set) var events: [String] = []
        init(screen: @escaping (inout LoomScreenConfiguration) -> Void = { _ in }, attached: @escaping (LoomScreenController) -> Void = { _ in }) { (self.screen, self.attached) = (screen, attached) }
        func bind(_ screen: inout LoomScreenConfiguration) { self.screen(&screen) }
        func attach(_ screen: LoomScreenController) { events.append("attach"); attached(screen) }
        func finish(_ result: Value) { events.append("finish:\(result.asInt ?? -1)") }
        func close() { events.append("close") }
    }

    func testControllerOpensRegisteredScreenWithState() throws {
        try register("test.registry.page", "state focus = \"\"\nstate rows = []\non more() { emit(\"needRows\", \"rows\", nil, 10) }\nScrollView { Text(focus).id(\"label\") }")
        let controller = try XCTUnwrap(LoomScreens.controller("test.registry.page", environment: environment, account: nil, state: ["focus": .string("lockdown")]) as? LoomScreenController)
        _ = controller.view
        XCTAssertEqual(controller.slotValue("focus")?.asString, "lockdown")
        var demand: [[Value]] = []
        controller.onEvent = { if $0 == "needRows" { demand.append($1) } }
        for _ in 0..<2 { XCTAssertTrue(controller.handle("more")) }
        XCTAssertEqual(demand, [[.string("rows"), .null, .int(10)]])
        XCTAssertNil(LoomScreens.controller("test.registry.missing", environment: environment, account: nil))
    }

    func testAutomaticPresentationRespectsScreenTypeAndRejectsTheOppositeMode() throws {
        for modal in [false, true] {
            let id = modal ? "test.registry.modal" : "test.registry.push"
            try register(id, (modal ? "meta presentation = \"modal\"\n" : "") + "ScrollView { Text(\"Page\") }")
            let page = try XCTUnwrap(LoomScreens.controller(id, environment: environment, account: nil))
            var pushed: [LoomScreenHost] = []
            var shown: [ModalPresentable] = []
            func present(_ mode: LoomScreenPresentation) -> LoomPresentable? {
                LoomScreens.present(page, presentation: mode, push: { pushed.append($0) }, show: { shown.append($0) })
            }
            XCTAssertNil(present(modal ? .push : .modal))
            XCTAssertTrue(present(.automatic) === page)
            XCTAssertEqual(shown.count, modal ? 1 : 0)
            XCTAssertEqual(pushed.count, modal ? 0 : 1)
            XCTAssertTrue(modal ? shown.first === page : pushed.first === page)
        }
    }

    func testADocumentNamesItsSectionPagesAndTheirArguments() throws {
        try register("test.registry.section", "requires peerId\nstate peerId = \"\"\nScrollView { Text(peerId).frame(height: 300) }")
        try register("test.registry.sections", "meta sections = \"tabs\"\nmeta sectionScreens = filter([[\"screen\": \"test.registry.section\", \"peerId\": peerId, \"shown\": true], [\"screen\": \"test.registry.section\", \"peerId\": \"hidden\", \"shown\": false]], page => page.shown)\nstate peerId = \"\"\nstate tabs = [\"titles\": [\"One\"], \"selected\": 0]\nScrollView { Text(peerId) }")
        let screen = try XCTUnwrap(LoomScreens.controller("test.registry.sections", environment: environment, state: ["peerId": "7"]) as? LoomScreenController)
        XCTAssertEqual(screen.sectionControllers.compactMap { ($0 as? LoomScreenController)?.slotValue("peerId") }, ["7"])
        let window = interface().window, pages = LoomNavigationHost(LoomScreenHost(), window)
        pages._frameRect = NSRect(x: 0, y: 0, width: 400, height: 300); pages.hidesBarChromeAboveRoot = true; window.contentView?.addSubview(pages.view); pages.push(screen, false)
        XCTAssertGreaterThan(screen.listHeight ?? 0, 300, "a window is as high as the open tab"); XCTAssertTrue(screen.contentSectionsBar?.view.superview === screen.view, "the tabs are in the page when the bar is hidden")
    }

    func testPluginTrustCannotOpenAppOnlyScreens() throws {
        try register("test.registry.app", "ScrollView { Text(\"App\") }")
        try register("test.registry.user", "ScrollView { Text(\"User\") }", access: .user)
        XCTAssertNotNil(LoomScreens.controller("test.registry.app", environment: environment, account: nil, trust: .app))
        XCTAssertNil(LoomScreens.controller("test.registry.app", environment: environment, account: nil, trust: .user))
        XCTAssertNil(LoomScreens.controller("test.registry.app", environment: environment, account: nil, trust: .untrusted))
        XCTAssertNotNil(LoomScreens.controller("test.registry.user", environment: environment, account: nil, trust: .user))
        XCTAssertNil(LoomScreens.controller("test.registry.user", environment: environment, account: nil, trust: .untrusted))
    }

    func testUiOpenIsDeclaredForUserTrustOnly() throws {
        let function = try XCTUnwrap(LoomTelegramLibraries.ui.functions.first { $0.name == "ui.open" })
        XCTAssertEqual(function.access, .user)
        let source = "import ui\non appear() { ui.open(\"settings.privacy\", [\"focus\": \"lockdown\"], \"push\") }\nText(\"Go\")"
        XCTAssertNoThrow(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .user))
        XCTAssertThrowsError(try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .untrusted))
    }

    func testAppActionsRegisterByTypedKey() {
        let open = AppAction<Void, Void>("test.registry.open")
        let flag = AppAction<Void, Bool>("test.registry.open")
        XCTAssertFalse(AppActions.isRegistered(open))
        AppActions.register(open) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(open))
        XCTAssertFalse(AppActions.isRegistered(flag))
        AppActions.unregister(open)
        XCTAssertFalse(AppActions.isRegistered(open))
    }

    func testEveryPackagedDocumentIsAScreenWithoutRegistration() throws {
        for id in ["input.urlformatter", "input.text", "input.values", "input.number", "input.options"] {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.header.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else { return XCTFail("\(id) must be bundled") }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
        XCTAssertNil(LoomScreenRegistry.entry("input.missing"))
    }

    func testTheOpenerSuppliesStateMetaAndTheSessionOfAModal() throws {
        let id = "test.registry.opened"
        try register(id, """
            meta presentation = "modal"
            meta title = l10n(label) + "!"
            meta width = wide ? 500 : 300
            meta button = "Save"
            meta cancelButton = "Start"
            meta cancelButtonState = "wide"
            requires label
            import app
            state label = ""
            state peerId = ""
            state wide = false
            state update = ["status": "unavailable"] from app.update()
            ScrollView {
                Text(label + ":" + peerId + ":" + update.status).id("summary").onTap { app.installUpdateWithNotes() }
            }
            """)
        XCTAssertNil(LoomScreens.modal(id, environment: environment))
        var installed = 0
        let session = Session { screen in
            let libraries = LoomLibraries([LoomTelegramLibraries.app])
            libraries.implementSource("app.update") { _, _, update in
                update(.record(["status": .string("critical")]))
                return {}
            }
            libraries.implementAction("app.installUpdateWithNotes") { _, _ in installed += 1 }
            screen.libraries = libraries
        }
        let window = UITestBootstrap.window(800, 600)
        defer { window.close() }
        let closed = expectation(description: "Document closed once")
        let modal = try XCTUnwrap(LoomScreens.present(id, environment: environment, for: window, state: ["peerId": .int(7)], native: ["label": "v1", "wide": true, "session": session], style: .sheet.animated(false), onClose: { closed.fulfill() }) as? LoomScreenModal)
        XCTAssertEqual(modal.screen.titleText, "v1!")
        XCTAssertEqual(modal.screen.meta["width"], 500)
        XCTAssertEqual(modal.modal?.footer?["cancel"], "Start")
        XCTAssertTrue(modal.screen.host() === session)
        XCTAssertEqual(modal.screen.platformView?.shownTexts, ["v1:7:critical"])
        XCTAssertEqual(modal.screen.platformView?.press("v1:7:critical"), true)
        XCTAssertEqual(installed, 1)
        modal.modal?.close(animationType: .none)
        wait(for: [closed], timeout: 1)
        XCTAssertNil(modal.screen.onClose)
        XCTAssertEqual(session.events, ["attach", "close"])
    }

    func testAccountScreensDoNotOpenWithoutAnAccount() throws {
        try register("test.registry.account", "requires account\nScrollView { Text(\"Account\") }")
        XCTAssertEqual(LoomScreenRegistry.entry("test.registry.account")?.header.requiresAccount, true)
        XCTAssertNil(LoomScreens.controller("test.registry.account", environment: environment, account: nil))
    }

    func testSessionHearsTheResultBeforeTheOpenerAndGoesWithTheScreen() throws {
        try register("test.registry.session", "state tag = \"\"\nScrollView { Text(tag).id(\"tag\") }")
        weak var released: Session?
        try autoreleasepool {
            var results: [String] = []
            let session = Session(screen: { $0.state["tag"] = "from-session" }, attached: { $0.isEmbeddedPage = true }), parent = Session(screen: { $0.state["tag"] = "from-parent" })
            released = session
            let controller = try XCTUnwrap(LoomScreens.controller("test.registry.session", environment: environment, native: ["session": session, "parent": parent], onResult: { [unowned session] in
                results = session.events + ["caller:\($0.asInt ?? -1)"]
            }) as? LoomScreenController)
            XCTAssertTrue(controller.isEmbeddedPage)
            controller.loadViewIfNeeded(CGRect(x: 0, y: 0, width: 320, height: 180))
            XCTAssertEqual(controller.platformView?.shownTexts, ["from-session"])
            controller.finish(.int(7))
            XCTAssertEqual(results, ["attach", "finish:7", "caller:7"])
            XCTAssertEqual(parent.events, [])
        }
        XCTAssertNil(released)
    }

    func testARequestEndsAsSoonAsItsPageStartsToClose() throws {
        let (window, libraries, environment) = interface(), previous = (InputDataUIHooks.mainWindow, InputDataUIHooks.loomEnvironment)
        defer { InputDataUIHooks.install(mainWindow: previous.0, loomEnvironment: previous.1) }
        InputDataUIHooks.install(mainWindow: { window }, loomEnvironment: { _ in environment })
        libraries.implementAsync("ui.checkSecret") { args, call in call.ownerScreen?.checkSecret(args.first?.text ?? "", call: call) }
        var ended: [String] = []
        let check: (String) -> Signal<Never, String> = { _ in Signal { _ in ActionDisposable { ended.append("password") } } }
        let page = try XCTUnwrap(LoomScreens.present("input.password", environment: environment, for: window, native: ["check": check]))
        page.screen.handle("primary")
        page.close()
        XCTAssertEqual(ended, ["password"])
        _ = LoomAlertsBackend.presentProgress(window, cancellable: true, cancelOnDismiss: true) { ended.append("spinner") }
        try XCTUnwrap(LoomModals.sheets.last).close()
        XCTAssertEqual(ended, ["password", "spinner"])
    }

    func testAPrivateTextIsReadFromAnyViewThatHasItsField() throws {
        final class Page: LoomSecretFieldHost {
            let view: any LoomPageView & LoomSecretFieldHost
            init(_ view: any LoomPageView & LoomSecretFieldHost) { self.view = view }
            var runtime: LoomRustSession { view.runtime }
            var bounds: CGRect { view.bounds }
            func updateNow() { view.updateNow() }
            func secretField(_ name: String) -> LoomSecretField { view.secretField(name) }
            func bindSecretField(_ name: String, _ field: LoomSecretField) { view.bindSecretField(name, field) }
            func setSecretText(_ text: String?, for name: String) { view.setSecretText(text, for: name) }
        }
        let window = interface().window, document = try LoomCompiler.compile("TextField(\"Code\").secure(true).secretField(\"test.code\").frame(width: 100, height: 20)", trust: .app)
        let page = try Page(XCTUnwrap(LoomPlatformView.openPage(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app) as? (any LoomPageView & LoomSecretFieldHost)))
        window.contentView?.addSubview(page.view)
        page.updateNow()
        page.secretField("test.code").set("made up")
        XCTAssertEqual(LoomCall(origin: page) { _, _ in }.secret("test.code"), "made up")
        XCTAssertNil(LoomCall(origin: page) { _, _ in }.secret("test.other"))
        XCTAssertNil(LoomCall(origin: window) { _, _ in }.secret("test.code"))
    }

    private func interface() -> (window: Window, libraries: LoomLibraries, environment: LoomUIEnvironment) {
        let window = UITestBootstrap.window(420, 300, titled: true, key: true)
        addTeardownBlock { window.close() }
        let libraries = LoomTelegramLibraries.registry()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in window }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }, opens: { id, _ in id == "test.registry.taken" }))
        let environment = LoomUIEnvironment { var context = LoomUIContext(theme: .light, localize: { $0 }); context.libraries = libraries; return context }
        return (window, libraries, environment)
    }

    func testAPageOpensACardWithoutAnAccountAndHearsItsResult() throws {
        let (window, libraries, environment) = interface()
        try register("test.registry.card", "meta presentation = \"modal\"\nimport ui\nstate name = \"\"\non save() { ui.done(name + \"!\") }\nScrollView { Text(name) }", libraries: libraries)
        try register("test.registry.switch", "import ui\nstate answer = \"\"\non open() { ui.open(\"test.registry.card\", [\"name\": \"Laptop\"], \"modal\", \"closed\") }\non closed(result) { answer = result }\nScrollView { Text(answer) }", libraries: libraries)
        let page = try XCTUnwrap(LoomScreens.controller("test.registry.switch", environment: environment) as? LoomScreenController)
        window.contentView?.addSubview(page.view)
        page.handle("open")
        let card = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
        _ = card.screen.view
        card.screen.handle("save")
        let answered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in page.slotValue("answer") == "Laptop!" }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [answered], timeout: 5), .completed)
    }

    func testAPageOpensAModalFromItsRowAndHearsItsResult() throws {
        let (window, libraries, environment) = interface()
        try register("test.registry.details", """
        meta presentation = "modal"
        import app
        import ui
        state name = ""
        on save() { ui.done(name + "!") }
        on leave() { app.closeModal(true) }
        on cancel() { app.closeModal(false) }
        ScrollView { Text(name).id("name") }
        """, libraries: libraries)
        try register("test.registry.list", """
        import app
        state answers = []
        on open(id) { app.presentModal(id, ["name": "Laptop"], "row", "closed") }
        on closed(result) { answers = answers + [result ?? "none"] }
        ScrollView { Text("Row").id("row") }
        """, libraries: libraries)
        let list = try XCTUnwrap(LoomScreens.controller("test.registry.list", environment: environment) as? LoomScreenController)
        window.contentView?.addSubview(list.view)
        func answers() -> [String] { list.slotValue("answers")?.asList?.map(\.text) ?? [] }
        func expect(_ answer: String, _ action: () throws -> Void) rethrows {
            let before = answers()
            try autoreleasepool { try action() }
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in answers().count > before.count }, object: nil)
            _ = XCTWaiter.wait(for: [closed], timeout: 5)
            XCTAssertEqual(answers(), before + [answer])
        }
        for (event, answer) in [("save", "Laptop!"), ("leave", "none"), ("cancel", "none")] {
            try expect(answer) {
                list.handle("open", [.string("test.registry.details")])
                let modal = try XCTUnwrap(LoomModals.controllers(in: window).last as? LoomScreenModal)
                _ = modal.screen.view
                XCTAssertEqual(modal.screen.platformView?.shownTexts, ["Laptop"])
                modal.screen.handle(event)
                #if !os(macOS)
                window.sendEvent(UITestBootstrap.event(.mouseDown, in: window))
                #endif
            }
        }
        for id in ["test.registry.missing", "test.registry.taken"] { expect("none") { list.handle("open", [.string(id)]) } }
    }
}
