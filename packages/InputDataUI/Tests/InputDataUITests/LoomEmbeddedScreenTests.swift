import XCTest
import Localization
import LoomCompiler; import LoomTelegram
@_spi(LoomDiagnostics) import LoomUI
import SwiftSignalKit
import TelegramTheme; import ColorPalette; import ThemeSettings
@testable import InputDataUI

func assertOwnLibraryOnly(_ document: Document, allowed: [String], file: StaticString = #filePath, line: UInt = #line) {
    for function in document.functions {
        XCTAssertTrue(allowed.contains { function.hasPrefix($0 + ".") }, "Unexpected library function \(function)", file: file, line: line)
    }
}

final class LoomEmbeddedScreenTests: XCTestCase {
    private let frame = NSRect(x: 7, y: 9, width: 320, height: 180)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-embedded-\(UUID().uuidString)")
    private let id = "test.embedded", bundledSource = "Screen { Text(\"Embedded\") }"
    private lazy var plainSource = LoomScreenSource.binary(try! LoomCompiler.compile("Text(\"Embedded\")").encoded())
    override func setUp() { UITestBootstrap.install() }
    override func tearDown() { try? FileManager.default.removeItem(at: root) }
    private func makeEnvironment(overrides: URL? = nil) -> LoomUIEnvironment { LoomUIEnvironment(overrides: overrides, overrideTrust: .untrusted) { LoomUIContext(theme: .light, localize: { $0 }) } }
    private func bundled(_ document: Document, id: String = "test.embedded") throws -> LoomScreenSource {
        .bundled(id: id, bundle: try LoomTestFixtures.bundle(at: root.appendingPathComponent("Embedded.bundle"), id: id, binary: document.encoded(), source: bundledSource))
    }
    private func embed(_ source: LoomScreenSource, environment: LoomUIEnvironment? = nil, state: [String: Value] = [:], libraries: LoomLibraries? = nil, allowed: [String] = []) throws -> LoomEmbeddedScreen {
        let screen = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment ?? makeEnvironment(), account: nil, frame: frame, state: state, libraries: libraries))
        assertOwnLibraryOnly(screen.document, allowed: allowed)
        return screen
    }
    private func drainMainQueue() {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }
    private func installOverrideEnvironment(_ make: @escaping () -> LoomUIEnvironment) {
        InputDataUIHooks.install(mainWindow: { fatalError("Unexpected window access") }, loomEnvironment: { _ in make() })
    }

    private func openInnerPage() throws -> (LoomInnerPage, LoomScreenController, Window) {
        let host = UITestBootstrap.window(frame.width, frame.height)
        let controller = try LoomScreenController(.binary(LoomCompiler.compile("on key(name) {}\nText(\"Embedded\")").encoded()), environment: makeEnvironment())
        controller.storedWindow = host
        let page = LoomInnerPage()
        page.open(controller, animated: true)
        return (page, controller, host)
    }

    func testInnerPageRemovesKeysOnceAndLetsAcceptReply() throws {
        let (page, controller, host) = try openInnerPage()
        drainMainQueue()
        host.set(.Escape, nil, with: controller, priority: .modal) { _ in .invoked }
        var replies = 0
        let call = LoomCall(origin: controller, trust: .app, token: .init { if case .success = $0 { replies += 1 } }) { _, _ in }
        page.close(animated: false)
        XCTAssertFalse(host.router.hasKey(KeyboardKey.Escape.rawValue, atLeast: .modal))
        host.set(.Escape, nil, with: controller, priority: .modal) { _ in .invoked }
        page.close(animated: false)
        withExtendedLifetime(controller) { XCTAssertTrue(host.router.hasKey(KeyboardKey.Escape.rawValue, atLeast: .modal)) }
        call.reply(.string("paid"))
        XCTAssertEqual(replies, 1)
    }
    func testInnerPageClosedBeforeAppearanceDoesNotInstallKeys() throws {
        let (page, controller, host) = try openInnerPage()
        page.close(animated: true)
        drainMainQueue()
        withExtendedLifetime(controller) { XCTAssertFalse(host.router.hasKey(KeyboardKey.Tab.rawValue, atLeast: .modal)) }
    }

    func testBundledDocumentHasAppTrustAndNoOverrideSubscriptionOrControllerOwner() throws {
        let document = try LoomCompiler.compile("title \"Bundled\"\nText(\"Embedded\")")
        let screen = try embed(bundled(document))
        XCTAssertEqual(screen.source.id, id)
        XCTAssertEqual(screen.document, document)
        XCTAssertEqual(screen.platformView.runtime.document, document)
        XCTAssertEqual(screen.trust, .app)
        XCTAssertEqual(screen.platformView.trust, .app)
        XCTAssertNil(screen.overrideSubscription)
        XCTAssertNil(LoomScreenController.owner(of: screen.platformView))
        XCTAssertEqual(screen.platformView.frame, frame)
        XCTAssertTrue(screen.platformView.acceptsFocus)
        XCTAssertEqual(screen.platformView.structuralAnimation, 0.2)
    }

    func testAKeyItsDocumentPassesOnIsNotTaken() throws {
        let libraries = LoomTelegramLibraries.registry()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in nil }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        let document = try LoomCompiler.compile("import ui\non key(name) { if name == \"enter\" { ui.pass() } }\nScreen { Text(\"Embedded\") }", prelude: LoomPrelude.telegram, libraries: libraries)
        let screen = try embed(bundled(document), libraries: libraries, allowed: ["ui"])
        XCTAssertFalse(screen.platformView.handleTaking("key", [.string("enter")]))
        XCTAssertTrue(screen.platformView.handleTaking("key", [.string("tab")]))
    }

    #if DEBUG

    func testCheckoutInvalidatesTheDecodedHostCacheAndUpdatesTheOpenScreen() throws {
        let original = try LoomCompiler.compile("title \"Bundled\"\nstate selection = 0\nText(\"Embedded\")")
        let replacement = try LoomCompiler.compile("title \"Live\"\nstate selection = 0\nText(\"Embedded\")")
        let source = try bundled(original)
        let savedLiveDocuments = LoomScreenSource.liveDocuments
        defer { LoomScreenSource.liveDocuments = savedLiveDocuments }
        for direct in [false, true] {
            let revisions = LoomLiveRevisions(), environment = makeEnvironment(direct: direct)
            LoomScreenSource.liveDocuments = (revisions, { _, _ in })
            let screen = try embed(source, environment: environment)
            screen.set("selection", .int(42))
            XCTAssertEqual(try source.bundledDocument(), original)
            let changed = expectation(description: "checkout revision")
            let subscription = revisions.subscribe(id: id) { changed.fulfill() }
            revisions.publish(id: id, document: replacement)
            wait(for: [changed], timeout: 3)
            XCTAssertEqual(try source.bundledDocument(), replacement)
            XCTAssertEqual(screen.platformView.runtime.document, replacement, "direct = \(direct)")
            XCTAssertEqual(screen.slotValue("selection"), .int(42), "direct = \(direct)")
            XCTAssertEqual(try embed(source, environment: environment).document, replacement)
            withExtendedLifetime(subscription) {}
        }
    }
    #endif

    func testInvalidBinaryReturnsNil() { XCTAssertNil(LoomEmbeddedScreen(.binary(Data()), environment: makeEnvironment(), account: nil, frame: frame)) }

    func testSensitiveDocumentSkipsOverrideAndExport() throws {
        let document = try LoomCompiler.compile("meta sensitive = true\nText(\"Embedded\")")
        let source = try bundled(document)
        let environment = makeEnvironment(overrides: root)
        try environment.resolver.writeOverride(id: id, source: "title \"Override\"\n" + bundledSource)
        let screen = try embed(source, environment: environment)
        XCTAssertEqual(screen.document, document)
        XCTAssertEqual(screen.platformView.trust, .app)
        XCTAssertNil(screen.overrideSubscription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("\(id).default.loom").path))
    }

    #if os(macOS)
    func testOverrideTrustReloadRejectionAndUnsubscribe() throws {
        let bundled = try LoomCompiler.compile("title \"Bundled\"\nstate selection = 0\nText(\"Embedded\")")
        let source = try self.bundled(bundled)
        let environment = makeEnvironment(overrides: root)
        let resolver = environment.resolver
        let watcher = LoomOverrideWatcher.shared(root)
        let firstSource = "title \"First\"\nstate selection = 0\nText(\"Embedded\")"
        let secondSource = "title \"Second\"\nstate selection = 0\nText(\"Embedded\")"
        let first = try LoomCompiler.compile(firstSource), second = try LoomCompiler.compile(secondSource)
        let savedCompiler = LoomCompilation.compile
        defer { LoomCompilation.compile = savedCompiler }
        LoomCompilation.compile = { source, prelude, libraries, trust in
            if source == firstSource { return (first, [:]) }
            if source == secondSource { return (second, [:]) }
            return try savedCompiler(source, prelude, libraries, trust)
        }
        try resolver.writeOverride(id: id, source: firstSource)
        func settle() { watcher.flush(); drainMainQueue() }
        watcher.flush()
        weak var released: LoomEmbeddedScreen?
        let rejected = try autoreleasepool {
            let screen: LoomEmbeddedScreen? = try embed(source, environment: environment)
            released = screen
            XCTAssertEqual(screen?.document, first)
            XCTAssertEqual(resolver.documentTrust, .app)
            XCTAssertTrue(resolver.refusesSensitive)
            XCTAssertEqual(screen?.trust, resolver.documentTrust)
            XCTAssertEqual(screen?.platformView.trust, resolver.documentTrust)
            XCTAssertEqual(watcher.subscriberCount, 1)
            let exported = root.appendingPathComponent("\(id).default.loom")
            wait { FileManager.default.fileExists(atPath: exported.path) }
            XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), bundledSource)
            try XCTUnwrap(screen?.appPage).set(["selection": .int(42)])
            try resolver.writeOverride(id: id, source: secondSource)
            settle()
            XCTAssertEqual(screen?.document, second)
            XCTAssertEqual(screen?.platformView.runtime.document, second)
            XCTAssertEqual(screen?.platformView.trust, resolver.documentTrust)
            XCTAssertEqual(screen?.platformView.runtime.value(of: "selection"), .int(42))
            assertOwnLibraryOnly(try XCTUnwrap(screen?.document), allowed: [])
            try resolver.removeOverride(id: id)
            let rejectedBinary = root.appendingPathComponent("\(id).loomb")
            try second.encoded().write(to: rejectedBinary)
            settle()
            XCTAssertEqual(screen?.document, second)
            XCTAssertEqual(screen?.platformView.runtime.document, second)
            XCTAssertEqual(screen?.platformView.trust, resolver.documentTrust)
            let rejected = try embed(source, environment: environment)
            XCTAssertEqual(rejected.document, bundled)
            XCTAssertEqual(rejected.platformView.trust, .app)
            try resolver.removeOverride(id: id)
            settle()
            XCTAssertEqual(screen?.document, bundled)
            XCTAssertEqual(screen?.platformView.trust, .app)
            XCTAssertEqual(screen?.platformView.runtime.value(of: "selection"), .int(42))
            let originalRuntime = screen?.platformView.runtime
            let originalPasses = screen?.platformView.renderPasses
            try bundled.encoded().write(to: rejectedBinary)
            settle()
            XCTAssertTrue(screen?.platformView.runtime === originalRuntime)
            XCTAssertEqual(screen?.platformView.renderPasses, originalPasses)
            XCTAssertEqual(screen?.platformView.trust, .app)
            return rejected
        }
        XCTAssertNil(released)
        withExtendedLifetime(rejected) { XCTAssertEqual(watcher.subscriberCount, 1) }
    }

    func testPerScreenSourceIsStartedBeforeTheFirstRender() throws {
        let source = "import embeddedFixture\nstate message = \"waiting\" from embeddedFixture.message()\nText(message)"
        let fixtures = LoomLibraries([LoomLibrary(name: "embeddedFixture", summary: "Embedded screen fixture", functions: [
            LoomFunction("message", kind: .source, summary: "Supplies the first rendered message")
        ])])
        var starts = 0
        fixtures.implementSource("embeddedFixture.message") { _, call, yield in
            XCTAssertEqual((call.origin as? any LoomPageView)?.renderPasses, 0)
            starts += 1
            yield(.string("ready"))
            return {}
        }
        let document = try LoomCompiler.compile(source, libraries: fixtures, trust: .user)
        let savedCompile = LoomCompilation.compile
        defer { LoomCompilation.compile = savedCompile }
        LoomCompilation.compile = { text, prelude, libraries, trust in
            XCTAssertEqual(text, source)
            XCTAssertEqual(prelude, LoomPrelude.telegram)
            XCTAssertTrue(libraries === fixtures)
            XCTAssertEqual(trust, .user)
            return (document, [:])
        }
        let compiled = try LoomCompilation.document(source, prelude: LoomPrelude.telegram, libraries: fixtures, trust: .user)
        let screen = try embed(.binary(compiled.encoded()), libraries: fixtures, allowed: ["embeddedFixture"])
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(screen.platformView.runtime.value(of: "message"), .string("ready"))
        XCTAssertEqual(screen.platformView.runtime.root.style.text, "ready")
        XCTAssertEqual(screen.trust, .user)
        XCTAssertEqual(screen.platformView.trust, .user)
    }
    #endif
    private final class Account: LoomUIContextProviding {
        let loomUI: LoomUIEnvironment
        let loomImages: LoomImageSource? = LoomPickedImages()
        let loomMedia: LoomNativeControlFactory?
        init(environment: LoomUIEnvironment, media: LoomNativeControlFactory? = nil) {
            loomUI = environment
            loomMedia = media
        }
    }
    private final class MediaControl: LoomNativeControl {
        let view = LoomPlatformView(); var mountHost: LoomHost { view }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    func testAccountLookupResolvesEachEmbeddedScreensAccount() throws {
        let environment = makeEnvironment(), media = MediaControl()
        let firstAccount = Account(environment: environment, media: { _, _ in media })
        let secondAccount = Account(environment: environment, media: { _, _ in media })
        let firstIdentity = ObjectIdentifier(firstAccount), secondIdentity = ObjectIdentifier(secondAccount)
        let images = LoomPickedImages()
        let libraries = LoomLibraries([LoomLibrary(name: "embeddedAccount", summary: "Embedded screen account fixture", functions: [
            LoomFunction("owner", kind: .source, summary: "Looks up the source account"),
            LoomFunction("tap", ["event"], kind: .action, summary: "Looks up the action account"),
        ])])
        var sourceAccounts: [ObjectIdentifier?] = []
        var actionAccounts: [String: [ObjectIdentifier?]] = [:]
        func identity(_ call: LoomCall) -> ObjectIdentifier? {
            XCTAssertTrue(Thread.isMainThread)
            guard let view = call.origin as? any LoomPageView else {
                XCTFail("The Loom view must be the call origin")
                return nil
            }
            return LoomScreenController.account(of: view).map(ObjectIdentifier.init)
        }
        libraries.implementSource("embeddedAccount.owner") { _, call, update in
            let owner = identity(call)
            sourceAccounts.append(owner)
            update(.bool(owner != nil))
            return {}
        }
        libraries.implementAction("embeddedAccount.tap") { args, call in
            actionAccounts[args[0].text, default: []].append(identity(call))
        }
        let document = try LoomCompiler.compile("""
        import embeddedAccount
        state hasAccount = false from embeddedAccount.owner()
        on appear { embeddedAccount.tap("appear") }
        on tap { embeddedAccount.tap("tap") }
        Text("Embedded")
        """, libraries: libraries)
        let source = LoomScreenSource.binary(document.encoded())
        let first = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: firstAccount, frame: frame, libraries: libraries))
        let second = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame, libraries: libraries, images: images))
        second.account = secondAccount
        XCTAssertEqual(sourceAccounts, [firstIdentity, nil])
        XCTAssertEqual(actionAccounts["appear"], [firstIdentity, nil])
        XCTAssertEqual(first.platformView.runtime.value(of: "hasAccount"), .bool(true))
        XCTAssertEqual(second.platformView.runtime.value(of: "hasAccount"), .bool(false))
        XCTAssertTrue(LoomScreenController.account(of: first.platformView) === firstAccount)
        XCTAssertTrue(LoomScreenController.account(of: second.platformView) === secondAccount)
        XCTAssertNil(LoomScreenController.owner(of: first.platformView))
        XCTAssertNil(LoomScreenController.owner(of: second.platformView))
        XCTAssertTrue(first.platformView.images === firstAccount.loomImages)
        XCTAssertTrue(first.platformView.media?(first.platformView.runtime.root, { _ in }) === media)
        XCTAssertTrue(second.platformView.images === images)
        XCTAssertNil(second.platformView.media)
        XCTAssertNil(LoomScreenController.account(of: LoomPlatformView()))
        let accountless = try embed(plainSource, environment: environment)
        XCTAssertNil(LoomScreenController.account(of: accountless.platformView))
        let controller = try LoomScreenController(plainSource, environment: environment)
        controller.account = firstAccount
        _ = controller.view
        let controllerView = try XCTUnwrap(controller.platformView)
        XCTAssertTrue(LoomScreenController.owner(of: controllerView) === controller)
        XCTAssertTrue(LoomCall(origin: controllerView, send: { _, _ in }).ownerScreen === controller)
        XCTAssertNil(LoomCall(origin: first.platformView, send: { _, _ in }).ownerScreen)
        XCTAssertNil(LoomCall(origin: controller.view, send: { _, _ in }).ownerScreen)
        XCTAssertNil(LoomCall(send: { _, _ in }).ownerScreen)
        XCTAssertTrue(LoomScreenController.account(of: controllerView) === firstAccount)
        XCTAssertTrue(LoomScreenController.account(of: second.platformView) === secondAccount)
        XCTAssertTrue(first.handle("tap"))
        XCTAssertTrue(second.handle("tap"))
        XCTAssertEqual(actionAccounts["tap"], [firstIdentity, secondIdentity])
        XCTAssertEqual(sourceAccounts, [firstIdentity, nil])
        second.application.startSources()
        XCTAssertEqual(sourceAccounts, [firstIdentity, nil, secondIdentity])
        XCTAssertEqual(second.platformView.runtime.value(of: "hasAccount"), .bool(true))
        XCTAssertEqual(actionAccounts["appear"], [firstIdentity, nil])
    }

    func testOverrideContextIsReleasedWithTheLastScreenThatShowsIt() throws {
        final class Sentinel {}
        final class Probe { weak var sentinel: Sentinel? }
        let probe = Probe()
        installOverrideEnvironment { [probe] in
            let sentinel = Sentinel()
            probe.sentinel = sentinel
            return LoomUIEnvironment { LoomUIContext(theme: .dark, localize: { _ = sentinel; return $0 }) }
        }
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        let second = try embed(plainSource)
        try autoreleasepool {
            let first = try embed(plainSource)
            first.presentationOverride = presentation
            XCTAssertNotNil(LoomEmbeddedScreen.overrideCache)
            XCTAssertNotNil(probe.sentinel)
            second.presentationOverride = presentation
        }
        drainMainQueue()
        XCTAssertNotNil(LoomEmbeddedScreen.overrideCache, "a live screen still shows the override")
        XCTAssertNotNil(probe.sentinel)
        second.presentationOverride = nil
        XCTAssertNil(LoomEmbeddedScreen.overrideCache)
        XCTAssertNil(probe.sentinel)
        weak var released: LoomEmbeddedScreen?
        try autoreleasepool {
            let third = try embed(plainSource)
            third.presentationOverride = presentation
            XCTAssertNotNil(probe.sentinel)
            released = third
        }
        drainMainQueue()
        XCTAssertNil(released)
        XCTAssertNil(LoomEmbeddedScreen.overrideCache)
        XCTAssertNil(probe.sentinel)
    }

    func testAccountLookupHoldsNoStrongReferences() throws {
        let environment = makeEnvironment()
        var firstAccount: Account? = Account(environment: environment)
        weak var releasedFirstAccount = firstAccount
        let first = try XCTUnwrap(LoomEmbeddedScreen(plainSource, environment: environment, account: firstAccount, frame: frame))
        XCTAssertNotNil(LoomScreenController.account(of: first.platformView))
        firstAccount = nil
        XCTAssertNil(releasedFirstAccount)
        XCTAssertNil(LoomScreenController.account(of: first.platformView))
        var secondAccount: Account? = Account(environment: environment)
        weak var releasedSecondAccount = secondAccount
        weak var releasedScreen: LoomEmbeddedScreen?
        weak var releasedView: (any LoomPageView)?
        let screenIdentity = try autoreleasepool {
            let screen = try embed(plainSource, environment: environment)
            screen.account = secondAccount
            XCTAssertNotNil(LoomScreenController.account(of: screen.platformView))
            releasedScreen = screen
            releasedView = screen.platformView
            return ObjectIdentifier(screen)
        }
        drainMainQueue()
        XCTAssertNil(releasedScreen)
        XCTAssertNil(releasedView)
        XCTAssertFalse(LoomEmbeddedScreen.live.allObjects.contains { ObjectIdentifier($0) == screenIdentity })
        secondAccount = nil
        XCTAssertNil(releasedSecondAccount)
    }

    func testAccountLookupCancelsStartedSubscriptionOnTeardown() throws {
        let environment = makeEnvironment()
        let libraries = LoomLibraries([LoomLibrary(name: "embeddedAccount", summary: "Embedded source teardown fixture", functions: [
            LoomFunction("owner", kind: .source, summary: "Uses the account while subscribed"),
        ])])
        var starts = 0, cancellations = 0
        libraries.implementSource("embeddedAccount.owner") { _, call, _ in
            guard let view = call.origin as? any LoomPageView, let account = LoomScreenController.account(of: view) else {
                XCTFail("The source must see its embedded account at startup")
                return {}
            }
            starts += 1
            return { withExtendedLifetime(account) { cancellations += 1 } }
        }
        let document = try LoomCompiler.compile("import embeddedAccount\nstate owner = nil from embeddedAccount.owner()\nText(\"Embedded\")", libraries: libraries)
        let source = LoomScreenSource.binary(document.encoded())
        weak var releasedAccount: Account?
        try autoreleasepool {
            var account: Account? = Account(environment: environment)
            releasedAccount = account
            let screen = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: account, frame: frame, libraries: libraries))
            account = nil
            withExtendedLifetime(screen) {
                XCTAssertEqual(starts, 1)
                XCTAssertEqual(cancellations, 0)
                XCTAssertNotNil(releasedAccount)
            }
        }
        drainMainQueue()
        XCTAssertEqual(cancellations, 1)
        XCTAssertNil(releasedAccount)
    }

    func testImagesAndMediaUseExplicitValuesBeforeAccountFallback() throws {
        let environment = makeEnvironment()
        let explicit = MediaControl()
        let fallback = MediaControl()
        var calls: [String] = []
        let account = Account(environment: environment, media: { _, _ in
            calls.append("account")
            return fallback
        })
        var hostedLayerRequests = 0
        let screen = try XCTUnwrap(LoomEmbeddedScreen(plainSource, environment: environment, account: account, frame: frame, media: { _, _ in
            calls.append("explicit")
            return calls.count == 1 ? explicit : nil
        }, mediaMeasure: { _, width in
            CGSize(width: width, height: 16)
        }, layers: { _ in
            hostedLayerRequests += 1
            return nil
        }))
        assertOwnLibraryOnly(screen.document, allowed: [])
        XCTAssertTrue(screen.platformView.images === account.loomImages)
        let factory = try XCTUnwrap(screen.platformView.media)
        XCTAssertTrue(factory(screen.platformView.runtime.root, { _ in }) === explicit)
        XCTAssertEqual(calls, ["explicit"])
        XCTAssertTrue(factory(screen.platformView.runtime.root, { _ in }) === fallback)
        XCTAssertEqual(calls, ["explicit", "explicit", "account"])
        XCTAssertEqual(screen.platformView.mediaMeasure?(screen.platformView.runtime.root, 100), CGSize(width: 100, height: 16))
        let layers = try XCTUnwrap(screen.platformView.hostedLayers)
        XCTAssertNil(layers(screen.platformView.runtime.root))
        XCTAssertEqual(hostedLayerRequests, 1)
        let images = LoomPickedImages()
        let fallbackScreen = try XCTUnwrap(LoomEmbeddedScreen(plainSource, environment: environment, account: account, frame: frame, images: images))
        assertOwnLibraryOnly(fallbackScreen.document, allowed: [])
        XCTAssertTrue(fallbackScreen.platformView.images === images)
        XCTAssertTrue(fallbackScreen.platformView.media?(fallbackScreen.platformView.runtime.root, { _ in }) === fallback)
    }

    func testPrefetchUsesDocumentIconNamesBeforeRender() throws {
        var theme = LoomTheme.light
        var prefetched: [[String]] = []
        theme.prefetchImages = { prefetched.append($0) }
        theme.images = { _ in
            XCTAssertEqual(prefetched, [["icon.embedded"]])
            return nil
        }
        let environment = LoomUIEnvironment { LoomUIContext(theme: theme, localize: { $0 }) }
        let document = try LoomCompiler.compile("Image(\"icon.embedded\")")
        _ = try embed(.binary(document.encoded()), environment: environment)
        XCTAssertEqual(prefetched, [["icon.embedded"]])
    }
    private final class AppearanceFeed {
        let initial = appAppearance
        lazy var promise = ValuePromise<Appearance>(initial, ignoreRepeated: false)
        private(set) var subscriberCount = 0
        var signal: Signal<Appearance, NoError> {
            Signal { [self] subscriber in
                subscriberCount += 1
                let subscription = promise.get().start(next: subscriber.putNext)
                return ActionDisposable { [self] in
                    subscription.dispose()
                    subscriberCount -= 1
                }
            }
        }
    }
    #if os(macOS)
    func testPageMountAndAppearance() throws {
        let source = try bundled(LoomCompiler.compile("state count = 0\nstate input = 0\non appear() { count = count + 1 }\non report() { emit(\"seen\", count, input) }\nText(\"Page\").id(\"label\")"))
        let screen = try XCTUnwrap(LoomEmbeddedScreen(source, environment: makeEnvironment(), account: nil, frame: frame))
        let controller = try LoomScreenController(source, environment: makeEnvironment())
        XCTAssertTrue(controller.view === controller.platformView?.superview)
        XCTAssertTrue(LoomCall(origin: controller.platformView, send: { _, _ in }).ownerScreen === controller)
        XCTAssertTrue(controller.application?.page != nil && screen.appPage != nil)
        let window = UITestBootstrap.window(frame.width, frame.height); defer { window.close() }
        var attached = false, seen: [[Value]] = []
        screen.platformView.onWindowChange = { if case let .attachment(host) = $0 { attached = host === window } }
        window.contentView?.addSubview(screen.platformView)
        XCTAssertTrue(attached)
        let anchor = try XCTUnwrap(screen.platformView.popoverAnchor(id: "label"))
        XCTAssertTrue(anchor.superview === screen.platformView)
        XCTAssertEqual(screen.platformView.pageRect(id: "label", skipHidden: true)?.intersection(screen.platformView.visibleRect), anchor.frame)
        screen.onEvent = { if $0 == "seen" { seen.append($1) } }
        controller.onEvent = screen.onEvent
        try XCTUnwrap(screen.appPage).set(["input": .int(2)])
        controller.set("input", .int(3))
        XCTAssertTrue(screen.handle("report") && controller.handle("report"))
        XCTAssertEqual(seen, [[.int(1), .int(2)], [.int(1), .int(3)]])
    }
    func testEntertainmentPagesOpenDirectly() throws {
        guard ProcessInfo.processInfo.environment["LOOM_MAC_PAGE"] == nil else { return }
        let document = try LoomCompiler.compile("state name = \"a\"\nText(name).id(\"label\")")
        for id in ["entertainment.emojies", "entertainment.stickers"] {
            XCTAssertNotNil(try embed(bundled(document, id: id)).appPage, id)
        }
        let event = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
        weak var released: LoomEmbeddedScreen?
        weak var view: LoomPlatformView?
        try autoreleasepool {
            let feed = AppearanceFeed()
            let screen = try XCTUnwrap(LoomEmbeddedScreen(bundled(document, id: "entertainment.sidebar"), environment: makeEnvironment(), account: nil, frame: frame, initialAppearance: feed.initial, appearance: feed.signal))
            (released, view) = (screen, screen.platformView)
            XCTAssertTrue(screen.appPage != nil && screen.platformView.runtime.document == screen.document)
            screen.set("name", .string("b"))
            XCTAssertEqual(screen.slotValue("name"), .string("b"))
            screen.externalScroll = { _ in true }
            XCTAssertEqual(screen.platformView.shouldScroll?(event), false)
            feed.promise.set(Appearance(language: feed.initial.language, presentation: feed.initial.presentation.withUpdatedFontSize(16)))
        }
        drainMainQueue()
        XCTAssertNil(released)
        XCTAssertNil(view)
    }
    func testMetaStateSeedingAppearAndEventForwarding() throws {
        let document = try LoomCompiler.compile("""
        meta widthState = "width"
        meta heightState = "height"
        meta acceptsFocus = false
        meta background = "clear"
        meta structuralAnimation = 0
        state width = 0
        state height = 0
        state appeared = 0
        on appear { appeared = width }
        on forward(value) { emit("forwarded", value) }
        Text("\\(appeared)")
        """)
        let screen = try embed(.binary(document.encoded()), state: ["width": .int(1), "height": .int(1)]), view = screen.platformView
        XCTAssertFalse(view.acceptsFocus)
        XCTAssertEqual(view.backgroundToken, "clear")
        XCTAssertEqual(view.structuralAnimation, 0)
        XCTAssertTrue(view.hostedViewsFollowScroll)
        XCTAssertEqual(["width", "height", "appeared"].map { view.runtime.value(of: $0) }, [.int(320), .int(180), .int(320)])
        XCTAssertEqual(view.elements(where: { $0.kind == .text }).map(\.style.text), ["320"])
        XCTAssertEqual(view.hostedPageRevision ?? view.renderPasses, 1)
        #if DEBUG
        if view.hostedPageRevision != nil {
            XCTAssertEqual(view.renderedTextSnapshot().matches("320").count, 1)
            XCTAssertNotNil(view.attachmentLayer(for: view.runtime.root)?.superlayer)
        } else {
            let installed = try XCTUnwrap(view.installedTextForLab(view.runtime.root))
            XCTAssertEqual(installed.text, "320")
            XCTAssertTrue(installed.submitted)
        }
        #endif
        var events: [(String, [Value])] = []
        screen.onEvent = { events.append(($0, $1)) }
        XCTAssertTrue(screen.handle("forward", [.string("payload")]))
        XCTAssertFalse(screen.handle("unknown"))
        XCTAssertEqual(events.map(\.0), ["forwarded"])
        XCTAssertEqual(events.map(\.1), [[.string("payload")]])
    }
    func testExternalScrollConsumesOnlyHandledEvents() throws {
        let screen = try embed(plainSource)
        let cgEvent = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -1, wheel2: 0, wheel3: 0))
        let event = try XCTUnwrap(NSEvent(cgEvent: cgEvent))
        let shouldScroll = try XCTUnwrap(screen.platformView.shouldScroll)
        XCTAssertTrue(shouldScroll(event))
        screen.externalScroll = { received in
            XCTAssertTrue(received === event)
            return true
        }
        XCTAssertFalse(shouldScroll(event))
        screen.externalScroll = { _ in false }
        XCTAssertTrue(shouldScroll(event))
    }
    private final class BackingWindow: NSWindow {
        var scale: CGFloat = 1
        override var backingScaleFactor: CGFloat { scale }
    }
    func testPageUpdatesRasterScaleOnBackingChange() throws {
        let screen = try embed(plainSource), view = screen.platformView
        XCTAssertNil(view.window)
        XCTAssertNil(view.superview)
        let before = try XCTUnwrap(view.attachmentLayer(for: view.runtime.root)).contentsScale
        let window = BackingWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.scale = before == 1 ? 2 : 1
        defer { window.close() }
        window.contentView?.addSubview(view)
        XCTAssertTrue(view.window === window)
        view.viewDidChangeBackingProperties()
        XCTAssertEqual(view.attachmentLayer(for: view.runtime.root)?.contentsScale, window.backingScaleFactor)
        XCTAssertNotEqual(before, window.backingScaleFactor)
    }
    func testAppearanceRefreshesThemeAndLanguageIndependently() throws {
        let feed = AppearanceFeed()
        let changedTheme = feed.initial.presentation.withUpdatedFontSize(16)
        let language = TelegramLocalization(primaryLanguage: Language(languageCode: "fr", customPluralizationCode: nil, strings: [:]), secondaryLanguage: nil, localizedName: "French")
        var themeKey = 0
        var activeTheme = LoomTheme.dark
        var label = "Before"
        let environment = LoomUIEnvironment(themeKey: { themeKey }, retheme: { $0.theme = activeTheme }) {
            LoomUIContext(theme: .light, localize: { [label] _ in label })
        }
        themeKey = 1
        let document = try LoomCompiler.compile("Text(l10n(\"key\"))")
        let screen = try XCTUnwrap(LoomEmbeddedScreen(.binary(document.encoded()), environment: environment, account: nil, frame: frame, initialAppearance: feed.initial, appearance: feed.signal))
        assertOwnLibraryOnly(screen.document, allowed: [])
        XCTAssertEqual(feed.subscriberCount, 1)
        XCTAssertEqual(environment.contextBuilds, 1)
        XCTAssertEqual(environment.themeBuilds, 1)
        XCTAssertTrue(screen.platformView.theme.isDark)
        let session = screen.platformView.runtime
        XCTAssertEqual(screen.platformView.runtime.root.style.text, "Before")
        themeKey = 2
        activeTheme = .light
        feed.promise.set(Appearance(language: feed.initial.language, presentation: changedTheme))
        XCTAssertEqual(environment.themeBuilds, 2)
        XCTAssertEqual(environment.contextBuilds, 1)
        XCTAssertFalse(screen.platformView.theme.isDark)
        XCTAssertTrue(screen.platformView.runtime === session)
        XCTAssertEqual(screen.platformView.runtime.root.style.text, "Before")
        label = "After"
        feed.promise.set(Appearance(language: language, presentation: changedTheme))
        XCTAssertEqual(environment.themeBuilds, 2)
        XCTAssertEqual(environment.contextBuilds, 2)
        XCTAssertTrue(screen.platformView.runtime === session)
        XCTAssertEqual(screen.platformView.runtime.root.style.text, "After")
        let passes = screen.platformView.renderPasses
        feed.promise.set(Appearance(language: language, presentation: changedTheme))
        XCTAssertEqual(environment.themeBuilds, 2)
        XCTAssertEqual(environment.contextBuilds, 2)
        XCTAssertEqual(screen.platformView.renderPasses, passes)
        XCTAssertEqual(screen.platformView.runtime.root.style.text, "After")
    }
    #endif
    func testLeakAfterStatePushesAndThemeChange() throws { try assertReleased(in: nil) }
    func testLeakAfterRemovingViewFromWindow() throws {
        let window = UITestBootstrap.window(frame.width, frame.height)
        defer { window.close() }
        try assertReleased(in: window)
    }
    private func assertReleased(in window: Window?) throws {
        let feed = AppearanceFeed()
        let document = try LoomCompiler.compile("state count = 0\nText(\"\\(count)\")")
        weak var releasedScreen: LoomEmbeddedScreen?
        weak var releasedView: (any LoomPageView)?
        weak var releasedLibraries: LoomLibraries?
        weak var releasedAccount: Account?
        try autoreleasepool {
            let environment = makeEnvironment()
            let libraries = LoomLibraries()
            var account: Account? = Account(environment: environment)
            let screen = try XCTUnwrap(LoomEmbeddedScreen(.binary(document.encoded()), environment: environment, account: account, frame: frame, libraries: libraries, initialAppearance: feed.initial, appearance: feed.signal))
            assertOwnLibraryOnly(screen.document, allowed: [])
            releasedScreen = screen
            releasedView = screen.platformView
            releasedLibraries = libraries
            releasedAccount = account
            screen.externalScroll = { [weak account] _ in account != nil }
            account = nil
            XCTAssertNil(releasedAccount)
            window?.contentView?.addSubview(screen.platformView)
            XCTAssertTrue(screen.platformView.window === window)
            XCTAssertEqual(feed.subscriberCount, 1)
            for value in 1 ... 50 {
                screen.platformView.runtime.set("count", .int(value))
                screen.platformView.updateNow()
            }
            XCTAssertEqual(screen.platformView.runtime.value(of: "count"), .int(50))
            feed.promise.set(Appearance(language: feed.initial.language, presentation: feed.initial.presentation.withUpdatedFontSize(16)))
            #if os(macOS)
            XCTAssertEqual(environment.contextBuilds, 2)
            #endif
            screen.platformView.removeFromSuperview()
        }
        drainMainQueue()
        XCTAssertNil(releasedScreen)
        XCTAssertNil(releasedView)
        XCTAssertNil(releasedLibraries)
        XCTAssertNil(releasedAccount)
        XCTAssertEqual(feed.subscriberCount, 0)
    }
    func testOverrideContextTracksLanguageByWeakIdentity() throws {
        var buildCount = 0
        installOverrideEnvironment {
            buildCount += 1
            return LoomUIEnvironment { LoomUIContext(theme: .dark, localize: { $0 }) }
        }
        let presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
        let feed = AppearanceFeed()
        let secondLang = TelegramLocalization(
            primaryLanguage: feed.initial.language.primaryLanguage,
            secondaryLanguage: feed.initial.language.secondaryLanguage,
            localizedName: feed.initial.language.localizedName
        )
        let screen = try XCTUnwrap(LoomEmbeddedScreen(plainSource, environment: makeEnvironment(), account: nil, frame: frame, initialAppearance: feed.initial, appearance: feed.signal))
        screen.presentationOverride = presentation
        XCTAssertEqual(buildCount, 1)
        feed.promise.set(Appearance(language: secondLang, presentation: appAppearance.presentation))
        drainMainQueue()
        XCTAssertEqual(buildCount, 2)
        screen.presentationOverride = nil
    }
}
