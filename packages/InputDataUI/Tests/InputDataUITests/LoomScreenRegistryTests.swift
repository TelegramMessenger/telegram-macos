import Cocoa
import XCTest
import LoomCore
import LoomCompiler
import LoomTelegram
import LoomUI
import TGUIKit
import TelegramContext
@testable import InputDataUI

final class LoomScreenRegistryTests: XCTestCase {
    private let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
    private var registered: [String] = []
    private var temporaryDirectories: [URL] = []

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    override func tearDown() {
        registered.forEach(LoomScreenRegistry.unregister)
        registered = []
        temporaryDirectories.forEach { try? FileManager.default.removeItem(at: $0) }
        temporaryDirectories = []
        super.tearDown()
    }

    private func makeBundle(id: String, document: Document) throws -> Bundle {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-registry-\(UUID().uuidString)")
        let bundleURL = root.appendingPathComponent("\(id).bundle")
        let resources = bundleURL.appendingPathComponent("Contents/Resources/Loom")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": "test.loom.\(UUID().uuidString)", "CFBundlePackageType": "BNDL"]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: bundleURL.appendingPathComponent("Contents/Info.plist"))
        try document.encoded().write(to: resources.appendingPathComponent("\(id).loomb"))
        temporaryDirectories.append(root)
        return try XCTUnwrap(Bundle(url: bundleURL))
    }

    private func register(_ id: String, _ source: String, access: LoomAccess = .app) throws {
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram)
        LoomScreenRegistry.register(id, source: .binary(try document.encoded()), access: access)
        registered.append(id)
    }

    func testControllerOpensRegisteredScreenWithState() throws {
        try register("test.registry.page", "state focus = \"\"\nScrollView { Text(focus).id(\"label\") }")
        let controller = try XCTUnwrap(LoomScreens.controller("test.registry.page", environment: environment, account: nil, state: ["focus": .string("lockdown")]) as? LoomScreenController)
        _ = controller.view
        XCTAssertEqual(controller.loomView?.runtime.value(of: "focus")?.asString, "lockdown")
        XCTAssertNil(LoomScreens.controller("test.registry.missing", environment: environment, account: nil))
    }

    func testPushPresentsAPageOnTheNavigation() throws {
        try register("test.registry.push", "ScrollView { Text(\"Pushed\") }")
        let controller = try XCTUnwrap(LoomScreens.controller("test.registry.push", environment: environment, account: nil))
        var pushed: [ViewController] = []
        var shown: [ModalViewController] = []
        XCTAssertNil(LoomScreens.present(controller, presentation: .modal, push: { pushed.append($0) }, show: { shown.append($0) }))
        XCTAssertTrue(LoomScreens.present(controller, presentation: .automatic, push: { pushed.append($0) }, show: { shown.append($0) }) === controller)
        XCTAssertEqual(pushed.count, 1)
        XCTAssertTrue(pushed.first === controller)
        XCTAssertTrue(shown.isEmpty)
    }

    func testModalMetaOpensAsModal() throws {
        try register("test.registry.modal", "meta presentation = \"modal\"\nScrollView { Text(\"Modal\") }")
        let modal = try XCTUnwrap(LoomScreens.controller("test.registry.modal", environment: environment, account: nil) as? ModalViewController)
        var pushed: [ViewController] = []
        var shown: [ModalViewController] = []
        XCTAssertNil(LoomScreens.present(modal, presentation: .push, push: { pushed.append($0) }, show: { shown.append($0) }))
        XCTAssertTrue(LoomScreens.present(modal, presentation: .automatic, push: { pushed.append($0) }, show: { shown.append($0) }) === modal)
        XCTAssertTrue(shown.first === modal)
        XCTAssertTrue(pushed.isEmpty)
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
        let ids = ["input.urlformatter", "input.values", "input.password"]
        registered.append(contentsOf: ids)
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

    func testAccountlessScreenRunsMakeLibrariesAndActionsWithNilAccount() throws {
        let source = """
            import authUpdate
            state update = ["phase": "unavailable"] from authUpdate.status()
            ScrollView {
                Text(update.phase).id("phase").onTap {
                    authUpdate.install()
                }
            }
            """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let id = "test.registry.accountless.flow"
        final class UpdateBox {
            var phase = "ready"
            var installs = 0
        }
        let bundle = try makeBundle(id: id, document: document)
        LoomScreenRegistry.registerAccountless(id, bundle: bundle) { arguments in
            guard let box = arguments.native("box", as: UpdateBox.self) else { return nil }
            let libraries = LoomLibraries([LoomTelegramLibraries.authUpdate])
            libraries.implementSource("authUpdate.status") { _, _, update in
                update(.record(["phase": .string(box.phase)]))
                return {}
            }
            libraries.implementAction("authUpdate.install") { _, _ in
                box.installs += 1
            }
            return libraries
        }
        registered.append(id)

        let entry = try XCTUnwrap(LoomScreenRegistry.entry(id))
        XCTAssertFalse(entry.requiresAccount)

        let box = UpdateBox()
        let controller = try XCTUnwrap(
            LoomScreens.controller(id, environment: environment, account: nil, native: ["box": box]) as? LoomScreenController
        )
        _ = controller.view
        let loomView = try XCTUnwrap(controller.loomView)
        XCTAssertNil(controller.account)
        let element = try XCTUnwrap(loomView.element(id: "phase"))
        XCTAssertEqual(element.style.text, "ready")
        loomView.runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        XCTAssertEqual(box.installs, 1)
    }

    func testAccountlessScreenConfigurationSupportsModalTitleStateAndCallbacks() throws {
        let source = """
            meta presentation = "modal"
            import authUpdate
            state label = ""
            state update = ["phase": "unavailable"] from authUpdate.status()
            ScrollView {
                Text(label + ":" + update.phase).id("summary").onTap {
                    authUpdate.install()
                }
            }
            """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let id = "test.registry.accountless.modal"
        var configured = false
        var installed = 0
        let bundle = try makeBundle(id: id, document: document)
        LoomScreenRegistry.registerScreen(id, bundle: bundle) { _, arguments in
            guard let prefix = arguments.native("prefix", as: String.self) else { return nil }
            let libraries = LoomLibraries([LoomTelegramLibraries.authUpdate])
            libraries.implementSource("authUpdate.status") { _, _, update in
                update(.record(["phase": .string("critical")]))
                return {}
            }
            libraries.implementAction("authUpdate.install") { _, _ in
                installed += 1
            }
            return LoomScreenConfiguration(
                title: "Accountless Modal",
                state: ["label": .string(prefix)],
                libraries: libraries,
                configure: { _ in configured = true }
            )
        }
        registered.append(id)

        XCTAssertNil(LoomScreens.modal(id, environment: environment))
        let modal = try XCTUnwrap(LoomScreens.modal(id, environment: environment, native: ["prefix": "v1"]) as? LoomModalController)
        XCTAssertTrue(configured)
        XCTAssertEqual(modal.screen.titleText, "Accountless Modal")
        _ = modal.screen.view
        let element = try XCTUnwrap(modal.screen.loomView?.element(id: "summary"))
        XCTAssertEqual(element.style.text, "v1:critical")
        modal.screen.loomView?.runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
        XCTAssertEqual(installed, 1)
    }

    func testAccountRequiredMakeLibrariesDoesNotRunWithoutAccount() throws {
        let source = """
            import authUpdate
            state update = ["phase": "initial"] from authUpdate.status()
            ScrollView {
                Text(update.phase).id("phase")
            }
            """
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
        let id = "test.registry.accountrequired"
        var invoked = false
        LoomScreenRegistry.register(id, source: .binary(document.encoded())) { _, _ in
            invoked = true
            return nil
        }
        registered.append(id)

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
        registered.append(id)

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
        let child = ViewController()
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
        registered.append(id)

        try autoreleasepool {
            let controller = try XCTUnwrap(
                LoomScreens.controller(
                    id,
                    environment: environment,
                    account: nil,
                    native: ["fallbackAccount": token],
                    onResult: { value in results.append("caller:\(value.asInt ?? -1)") }
                ) as? LoomScreenController
            )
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

