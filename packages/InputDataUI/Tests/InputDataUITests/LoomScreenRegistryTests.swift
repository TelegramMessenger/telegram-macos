import Cocoa
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI
import LoomAppKit; import FoundationUtils; import Colors; import TelegramTheme
import TelegramContext
@testable import InputDataUI

final class LoomScreenRegistryTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func makeBundle(id: String, document: Document) throws -> Bundle {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-registry-\(UUID().uuidString)")
        let bundleURL = root.appendingPathComponent("\(id).bundle")
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return try LoomTestFixtures.bundle(at: bundleURL, id: id, binary: document.encoded())
    }

    private func register(_ id: String, _ source: String, access: LoomAccess = .app) throws {
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        LoomScreenRegistry.register(id, source: .binary(document.encoded()), access: access)
        addTeardownBlock { LoomScreenRegistry.unregister(id) }
    }

    func testControllerOpensRegisteredScreenWithState() throws {
        try register("test.registry.page", "state focus = \"\"\nScrollView { Text(focus).id(\"label\") }")
        let controller = try XCTUnwrap(LoomScreens.controller("test.registry.page", environment: environment, account: nil, state: ["focus": .string("lockdown")]) as? LoomScreenController)
        _ = controller.view
        XCTAssertEqual(controller.loomView?.runtime.value(of: "focus")?.asString, "lockdown")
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

    func testInputDataLoomScreensRegistersBundledDocuments() throws {
        InputDataLoomScreens.register()
        let ids = ["input.urlformatter", "input.text", "input.values", "input.number", "input.options", "input.password"]
        addTeardownBlock { ids.forEach(LoomScreenRegistry.unregister) }
        for id in ids {
            let entry = try XCTUnwrap(LoomScreenRegistry.entry(id), id)
            XCTAssertEqual(entry.id, id)
            XCTAssertEqual(entry.access, .app)
            guard case let .bundled(bundledId, bundle) = entry.source else {
                XCTFail("\(id) must be bundled")
                continue
            }
            XCTAssertEqual(bundledId, id)
            XCTAssertNotNil(bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom"), id)
        }
    }

    func testAccountlessScreenConfigurationSupportsModalTitleStateAndCallbacks() throws {
        let source = """
            meta presentation = "modal"
            import app
            state label = ""
            state update = ["status": "unavailable"] from app.update()
            ScrollView {
                Text(label + ":" + update.status).id("summary").onTap { app.installUpdateWithNotes() }
            }
            """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let id = "test.registry.accountless.modal"
        var configured = false
        var installed = 0
        let bundle = try makeBundle(id: id, document: document)
        LoomScreenRegistry.registerScreen(id, bundle: bundle) { _, arguments in
            guard let prefix = arguments.native("prefix", as: String.self) else { return nil }
            let libraries = LoomLibraries([LoomTelegramLibraries.app])
            libraries.implementSource("app.update") { _, _, update in
                update(.record(["status": .string("critical")]))
                return {}
            }
            libraries.implementAction("app.installUpdateWithNotes") { _, _ in installed += 1 }
            return LoomScreenConfiguration(title: "Accountless Modal", state: ["label": .string(prefix)],
                                           libraries: libraries, configure: { _ in configured = true })
        }
        addTeardownBlock { LoomScreenRegistry.unregister(id) }

        XCTAssertNil(LoomScreens.modal(id, environment: environment))
        let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let closed = expectation(description: "Document closed once")
        let modal = try XCTUnwrap(LoomScreens.present(id, environment: environment, for: window, native: ["prefix": "v1"], style: .sheet.animated(false), onClose: { closed.fulfill() }) as? LoomScreenModal)
        XCTAssertTrue(configured)
        XCTAssertEqual(modal.screen.titleText, "Accountless Modal")
        let element = try XCTUnwrap(modal.screen.loomView?.element(id: "summary"))
        XCTAssertEqual(element.style.text, "v1:critical")
        modal.screen.loomView?.runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        XCTAssertEqual(installed, 1)
        modal.modal?.dismiss(.noneDelayed(duration: 0))
        wait(for: [closed], timeout: 1)
        XCTAssertNil(modal.screen.onClose)
    }

    func testAccountRequiredMakeLibrariesDoesNotRunWithoutAccount() throws {
        let source = """
            import app
            state update = ["status": "initial"] from app.update()
            ScrollView { Text(update.status).id("phase") }
            """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let id = "test.registry.accountrequired"
        var invoked = false
        LoomScreenRegistry.register(id, source: .binary(document.encoded())) { _, _ in
            invoked = true
            return nil
        }
        addTeardownBlock { LoomScreenRegistry.unregister(id) }

        let entry = try XCTUnwrap(LoomScreenRegistry.entry(id))
        XCTAssertTrue(entry.requiresAccount)
        let controller = try XCTUnwrap(LoomScreens.controller(id, environment: environment, account: nil) as? LoomScreenController)
        _ = controller.view
        XCTAssertFalse(invoked)
        XCTAssertEqual(controller.loomView?.element(id: "phase")?.style.text, "initial")
    }

    func testRegisterScreenRequiresAccountReturnsNilWithoutAccount() throws {
        let document = try LoomCompiler.compile("ScrollView { Text(\"Account\") }", prelude: LoomPrelude.telegram)
        let id = "test.registry.screen.requiresAccount"
        var invoked = false
        LoomScreenRegistry.registerScreen(id, source: .binary(document.encoded()), requiresAccount: true) { _, _ in
            invoked = true
            return LoomScreenConfiguration()
        }
        addTeardownBlock { LoomScreenRegistry.unregister(id) }

        let entry = try XCTUnwrap(LoomScreenRegistry.entry(id))
        XCTAssertTrue(entry.requiresAccount)
        XCTAssertNil(LoomScreens.controller(id, environment: environment, account: nil))
        XCTAssertFalse(invoked)
    }

    func testRegisterScreenConfigureMutatesControllerAndMergesOnResult() throws {
        let document = try LoomCompiler.compile("state tag = \"\"\nScrollView { Text(tag).id(\"tag\") }", prelude: LoomPrelude.telegram)
        let id = "test.registry.screen.configure"
        final class AccountToken {}
        let token = AccountToken()
        let child = LoomScreenHost()
        var results: [String] = []
        var deinited = false

        let bundle = try makeBundle(id: id, document: document)
        LoomScreenRegistry.registerScreen(id, bundle: bundle) { _, arguments in
            let account = arguments.native("fallbackAccount", as: AccountToken.self)
            return LoomScreenConfiguration(
                account: account,
                state: ["tag": .string("from-config")],
                onResult: { value in results.append("config:\(value.asInt ?? -1)") },
                configure: { controller in
                    guard let screen = controller as? LoomScreenController else { return }
                    screen.isEmbeddedPage = true
                    screen.sectionControllers = [child]
                    let previous = screen.onDeinit
                    screen.onDeinit = {
                        previous?()
                        deinited = true
                    }
                }
            )
        }
        addTeardownBlock { LoomScreenRegistry.unregister(id) }

        try autoreleasepool {
            let controller = try XCTUnwrap(LoomScreens.controller(id, environment: environment, native: ["fallbackAccount": token], onResult: {
                results.append("caller:\($0.asInt ?? -1)")
            }) as? LoomScreenController)
            XCTAssertTrue(controller.account === token)
            XCTAssertTrue(controller.isEmbeddedPage)
            XCTAssertEqual(controller.sectionControllers.count, 1)
            XCTAssertTrue(controller.sectionControllers.first === child)
            _ = controller.view
            XCTAssertEqual(controller.loomView?.element(id: "tag")?.style.text, "from-config")
            controller.finish(.int(7))
            XCTAssertEqual(results, ["config:7", "caller:7"])
        }
        XCTAssertTrue(deinited)
    }
}

