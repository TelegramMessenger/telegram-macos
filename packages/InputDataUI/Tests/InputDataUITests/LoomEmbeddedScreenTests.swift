import XCTest
import Localization
import LoomCompiler
import LoomCore
import LoomTelegram
@_spi(LoomDiagnostics) import LoomUI
import SwiftSignalKit
import TelegramTheme
import ColorPalette
import ThemeSettings
@testable import InputDataUI

func assertOwnLibraryOnly(_ document: Document, allowed: [String], file: StaticString = #filePath, line: UInt = #line) {
    for function in document.functions {
        XCTAssertTrue(allowed.contains { function.hasPrefix($0 + ".") }, "Unexpected library function \(function)", file: file, line: line)
    }
}

final class LoomEmbeddedScreenTests: XCTestCase {
    private let frame = NSRect(x: 7, y: 9, width: 320, height: 180)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("loom-embedded-\(UUID().uuidString)")
    private let id = "test.embedded"
    private let bundledSource = "Screen { Text(\"Embedded\") }"
    private let textNode = Node(kind: .text, props: [Prop(.text, .constant(.string("Embedded")))])
    private lazy var plainSource = LoomScreenSource.binary(Document(nodes: [textNode]).encoded())
    override func setUp() { UITestBootstrap.install() }
    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }
    private func makeEnvironment(overrides: URL? = nil) -> LoomUIEnvironment {
        LoomUIEnvironment(overrides: overrides, overrideTrust: .untrusted) {
            LoomUIContext(theme: .light, localize: { $0 })
        }
    }
    private func bundled(_ document: Document) throws -> LoomScreenSource {
        let bundle = try LoomTestFixtures.bundle(at: root.appendingPathComponent("Embedded.bundle"), id: id, binary: document.encoded(), source: bundledSource)
        return .bundled(id: id, bundle: bundle)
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

    #if DEBUG
    private func withExportQueue<T>(_ label: String, _ body: (DispatchQueue) throws -> T) rethrows -> T {
        let queue = DispatchQueue(label: label)
        let previousQueue = LoomScreenSource.exportQueueForTesting
        LoomScreenSource.exportQueueForTesting = queue
        defer { LoomScreenSource.exportQueueForTesting = previousQueue }
        return try body(queue)
    }
    #endif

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
        let document = Document(title: "Bundled", nodes: [textNode])
        let screen = try embed(bundled(document))
        XCTAssertEqual(screen.source.id, id)
        XCTAssertEqual(screen.document, document)
        XCTAssertEqual(screen.view.runtime.document, document)
        XCTAssertEqual(screen.trust, .app)
        XCTAssertEqual(screen.view.trust, .app)
        XCTAssertNil(screen.overrideSubscription)
        XCTAssertNil(LoomScreenController.owner(of: screen.view))
        XCTAssertEqual(screen.view.frame, frame)
        XCTAssertTrue(screen.view.acceptsFocus)
        XCTAssertEqual(screen.view.structuralAnimation, 0.2)
    }

    #if DEBUG
    func testEmbeddedScreenExportsItsDefaultSourceOffTheOpeningPath() throws {
        let id = "test.embedded.export-\(UUID().uuidString)"
        let sourceText = "Text(\"Exported\")"
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try withExportQueue("loom.embedded.export-test") { queue in
            let gate = DispatchSemaphore(value: 0)
            queue.async { gate.wait() }
            var gateSignaled = false
            defer { if !gateSignaled { gate.signal() } }
            let environment = makeEnvironment(overrides: root)
            let source = LoomScreenSource.screen(id: id, bundled: sourceText)
            _ = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame))

            let exported = root.appendingPathComponent("\(id).default.loom")
            XCTAssertFalse(FileManager.default.fileExists(atPath: exported.path))
            gate.signal()
            gateSignaled = true
            queue.sync {}
            XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), sourceText)
        }
    }

    func testEmbeddedScreenExportsDefaultSourcePerOverrideDirectory() throws {
        let id = "test.embedded.export-directories-\(UUID().uuidString)"
        let sourceText = "Text(\"Exported\")"
        let first = root.appendingPathComponent("first", isDirectory: true)
        let second = root.appendingPathComponent("second", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try withExportQueue("loom.embedded.export-directories-test") { queue in
            let gate = DispatchSemaphore(value: 0)
            queue.async { gate.wait() }
            var gateSignaled = false
            defer { if !gateSignaled { gate.signal() } }

            let source = LoomScreenSource.screen(id: id, bundled: sourceText)
            _ = try XCTUnwrap(LoomEmbeddedScreen(source, environment: makeEnvironment(overrides: first), account: nil, frame: frame))
            let firstExport = first.appendingPathComponent("\(id).default.loom")
            XCTAssertFalse(FileManager.default.fileExists(atPath: firstExport.path))
            gate.signal()
            gateSignaled = true
            queue.sync {}
            XCTAssertEqual(try String(contentsOf: firstExport, encoding: .utf8), sourceText)

            _ = try XCTUnwrap(LoomEmbeddedScreen(source, environment: makeEnvironment(overrides: second), account: nil, frame: frame))
            let secondExport = second.appendingPathComponent("\(id).default.loom")
            queue.sync {}
            XCTAssertEqual(try String(contentsOf: secondExport, encoding: .utf8), sourceText)
        }
    }

    func testEmbeddedScreenRefreshesDefaultSourceWhenReopened() throws {
        let id = "test.embedded.export-refresh-\(UUID().uuidString)"
        let firstSource = "Text(\"First\")"
        let secondSource = "Text(\"Second\")"
        let thirdSource = "Text(\"Third\")"
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try withExportQueue("loom.embedded.export-refresh-test") { queue in
            let gate = DispatchSemaphore(value: 0)
            queue.async { gate.wait() }
            var gateSignaled = false
            defer { if !gateSignaled { gate.signal() } }
            let first = LoomScreenSource.screen(id: id, bundled: firstSource)
            _ = try XCTUnwrap(LoomEmbeddedScreen(first, environment: makeEnvironment(overrides: root), account: nil, frame: frame))
            let second = LoomScreenSource.screen(id: id, bundled: secondSource)
            _ = try XCTUnwrap(LoomEmbeddedScreen(second, environment: makeEnvironment(overrides: root), account: nil, frame: frame))
            gate.signal()
            gateSignaled = true
            queue.sync {}
            let exported = root.appendingPathComponent("\(id).default.loom")
            XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), secondSource)

            let third = LoomScreenSource.screen(id: id, bundled: thirdSource)
            _ = try XCTUnwrap(LoomEmbeddedScreen(third, environment: makeEnvironment(overrides: root), account: nil, frame: frame))
            queue.sync {}
            XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), thirdSource)
        }
    }

    func testEmbeddedScreenRefreshesAfterFullscreenExport() throws {
        let id = "test.embedded.export-fullscreen-refresh-\(UUID().uuidString)"
        let firstSource = "Text(\"First\")"
        let secondSource = "Text(\"Second\")"
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try withExportQueue("loom.embedded.export-fullscreen-refresh-test") { queue in
            let environment = makeEnvironment(overrides: root)
            _ = try LoomScreenController(.screen(id: id, bundled: firstSource), environment: environment)
            queue.sync {}
            let exported = root.appendingPathComponent("\(id).default.loom")
            XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), firstSource)

            let source = LoomScreenSource.screen(id: id, bundled: secondSource)
            _ = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame))
            queue.sync {}
            XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), secondSource)
        }
    }

    func testEmbeddedScreenRetriesDefaultExportAfterWriteFailure() throws {
        let id = "test.embedded.export-retry-\(UUID().uuidString)"
        let sourceText = "Text(\"Exported\")"
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        try withExportQueue("loom.embedded.export-retry-test") { queue in
            let source = LoomScreenSource.screen(id: id, bundled: sourceText)
            _ = try XCTUnwrap(LoomEmbeddedScreen(source, environment: makeEnvironment(overrides: blocked), account: nil, frame: frame))
            queue.sync {}
            XCTAssertFalse(FileManager.default.fileExists(atPath: blocked.appendingPathComponent("\(id).default.loom").path))

            try FileManager.default.removeItem(at: blocked)
            try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
            _ = try XCTUnwrap(LoomEmbeddedScreen(source, environment: makeEnvironment(overrides: blocked), account: nil, frame: frame))
            queue.sync {}
            XCTAssertEqual(try String(contentsOf: blocked.appendingPathComponent("\(id).default.loom"), encoding: .utf8), sourceText)
        }
    }
    #endif

    func testAKeyItsDocumentPassesOnIsNotTaken() throws {
        let libraries = LoomTelegramLibraries.registry()
        LoomInterfaceActions.install(libraries, host: LoomInterfaceHost(window: { _ in nil }, account: { _ in nil }, menu: { _ in (LoomUIContext(theme: .light, localize: { $0 }), nil) }))
        let document = try LoomCompiler.compile("import ui\non key(name) { if name == \"enter\" { ui.pass() } }\nScreen { Text(\"Embedded\") }", prelude: LoomPrelude.telegram, libraries: libraries)
        let screen = try embed(bundled(document), libraries: libraries, allowed: ["ui"])
        XCTAssertFalse(screen.view.handleTaking("key", [.string("enter")]))
        XCTAssertTrue(screen.view.handleTaking("key", [.string("tab")]))
    }

    #if DEBUG

    func testCheckoutInvalidatesTheDecodedHostCacheAndUpdatesTheOpenScreen() throws {
        let state = [StateSlot(name: "selection", initial: .int(0))]
        let original = Document(title: "Bundled", state: state, nodes: [textNode])
        let replacement = Document(title: "Live", state: state, nodes: [textNode])
        let source = try bundled(original)
        let savedLiveDocuments = LoomScreenSource.liveDocuments
        let revisions = LoomLiveRevisions()
        LoomScreenSource.liveDocuments = (revisions, { _, _ in })
        defer { LoomScreenSource.liveDocuments = savedLiveDocuments }
        let screen = try embed(source)
        screen.view.runtime.set("selection", .int(42))
        XCTAssertEqual(try source.bundledDocument(), original)
        let changed = expectation(description: "checkout revision")
        let subscription = revisions.subscribe(id: id) { changed.fulfill() }
        revisions.publish(id: id, document: replacement)
        wait(for: [changed], timeout: 3)
        XCTAssertEqual(try source.bundledDocument(), replacement)
        XCTAssertEqual(screen.view.runtime.document, replacement)
        XCTAssertEqual(screen.view.runtime.value(of: "selection"), .int(42))
        XCTAssertEqual(try embed(source).document, replacement)
        withExtendedLifetime(subscription) {}
    }
    #endif

    func testInvalidBinaryReturnsNil() { XCTAssertNil(LoomEmbeddedScreen(.binary(Data()), environment: makeEnvironment(), account: nil, frame: frame)) }

    func testSensitiveDocumentSkipsOverrideAndExport() throws {
        let document = Document(nodes: [textNode], meta: LoomRecord(["sensitive": .bool(true)]))
        let source = try bundled(document)
        let environment = makeEnvironment(overrides: root)
        try environment.resolver.writeOverride(id: id, source: "title \"Override\"\n" + bundledSource)
        let screen = try embed(source, environment: environment)
        XCTAssertEqual(screen.document, document)
        XCTAssertEqual(screen.view.trust, .app)
        XCTAssertNil(screen.overrideSubscription)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("\(id).default.loom").path))
    }

    #if os(macOS)
    func testOverrideTrustReloadRejectionAndUnsubscribe() throws {
        let state = [StateSlot(name: "selection", initial: .int(0))]
        let bundled = Document(title: "Bundled", state: state, nodes: [textNode])
        let source = try self.bundled(bundled)
        let environment = makeEnvironment(overrides: root)
        let resolver = environment.resolver
        let watcher = LoomOverrideWatcher.shared(root)
        let first = Document(title: "First", state: state, nodes: [textNode])
        let second = Document(title: "Second", state: state, nodes: [textNode])
        let firstSource = "title \"First\"\nstate selection = 0\nText(\"Embedded\")"
        let secondSource = "title \"Second\"\nstate selection = 0\nText(\"Embedded\")"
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
            XCTAssertEqual(screen?.view.trust, resolver.documentTrust)
            XCTAssertEqual(watcher.subscriberCount, 1)
            wait { FileManager.default.fileExists(atPath: root.appendingPathComponent("\(id).default.loom").path) }
            let exported = try String(contentsOf: root.appendingPathComponent("\(id).default.loom"), encoding: .utf8)
            XCTAssertEqual(exported, bundledSource)
            screen?.view.runtime.set("selection", .int(42))
            try resolver.writeOverride(id: id, source: secondSource)
            settle()
            XCTAssertEqual(screen?.document, second)
            XCTAssertEqual(screen?.view.runtime.document, second)
            XCTAssertEqual(screen?.view.trust, resolver.documentTrust)
            XCTAssertEqual(screen?.view.runtime.value(of: "selection"), .int(42))
            assertOwnLibraryOnly(try XCTUnwrap(screen?.document), allowed: [])
            try resolver.removeOverride(id: id)
            let rejectedBinary = root.appendingPathComponent("\(id).loomb")
            try second.encoded().write(to: rejectedBinary)
            settle()
            XCTAssertEqual(screen?.document, second)
            XCTAssertEqual(screen?.view.runtime.document, second)
            XCTAssertEqual(screen?.view.trust, resolver.documentTrust)
            let rejected = try embed(source, environment: environment)
            XCTAssertEqual(rejected.document, bundled)
            XCTAssertEqual(rejected.view.trust, .app)
            try resolver.removeOverride(id: id)
            settle()
            XCTAssertEqual(screen?.document, bundled)
            XCTAssertEqual(screen?.view.trust, .app)
            XCTAssertEqual(screen?.view.runtime.value(of: "selection"), .int(42))
            let originalRuntime = screen?.view.runtime
            let originalSwitches = screen?.view.themeStats.switches
            try bundled.encoded().write(to: rejectedBinary)
            settle()
            XCTAssertTrue(screen?.view.runtime === originalRuntime)
            XCTAssertEqual(screen?.view.themeStats.switches, originalSwitches)
            XCTAssertEqual(screen?.view.trust, .app)
            return rejected
        }
        XCTAssertNil(released)
        withExtendedLifetime(rejected) { XCTAssertEqual(watcher.subscriberCount, 1) }
    }

    func testPerScreenSourceIsStartedBeforeTheFirstRender() throws {
        let source = """
        import embeddedFixture
        state message = "waiting" from embeddedFixture.message()
        Screen { Text(message) }
        """
        let fixtures = LoomLibraries([LoomLibrary(name: "embeddedFixture", summary: "Embedded screen fixture", functions: [
            LoomFunction("message", kind: .source, summary: "Supplies the first rendered message")
        ])])
        var starts = 0
        fixtures.implementSource("embeddedFixture.message") { _, call, yield in
            XCTAssertEqual((call.origin as? LoomView)?.renderPasses, 0)
            starts += 1
            yield(.string("ready"))
            return {}
        }
        let document = Document(state: [StateSlot(name: "message", initial: .string("waiting"))],
                                exprs: [Expr(code: [.slot(0)])],
                                nodes: [Node(kind: .text, props: [Prop(.text, .expr(0))])],
                                functions: ["embeddedFixture.message"],
                                sources: [Source(slot: 0, function: 0, args: [])])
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
        XCTAssertEqual(screen.view.runtime.value(of: "message"), .string("ready"))
        XCTAssertEqual(screen.view.runtime.root.style.text, "ready")
        XCTAssertEqual(screen.trust, .user)
        XCTAssertEqual(screen.view.trust, .user)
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
        let environment = makeEnvironment()
        let media = MediaControl()
        let firstAccount = Account(environment: environment, media: { _, _ in media })
        let secondAccount = Account(environment: environment, media: { _, _ in media })
        let firstIdentity = ObjectIdentifier(firstAccount)
        let secondIdentity = ObjectIdentifier(secondAccount)
        let images = LoomPickedImages()
        let libraries = LoomLibraries([LoomLibrary(name: "embeddedAccount", summary: "Embedded screen account fixture", functions: [
            LoomFunction("owner", kind: .source, summary: "Looks up the source account"),
            LoomFunction("tap", ["event"], kind: .action, summary: "Looks up the action account"),
        ])])
        var sourceAccounts: [ObjectIdentifier?] = []
        var actionAccounts: [String: [ObjectIdentifier?]] = [:]
        func identity(_ call: LoomCall) -> ObjectIdentifier? {
            XCTAssertTrue(Thread.isMainThread)
            guard let view = call.origin as? LoomView else {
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
        let document = Document(
            state: [StateSlot(name: "hasAccount", initial: .bool(false))],
            exprs: [Expr(code: [.push(.string("appear"))]), Expr(code: [.push(.string("tap"))])],
            actions: [Action(ops: [.host(function: 1, args: [0])]), Action(ops: [.host(function: 1, args: [1])])],
            nodes: [textNode],
            functions: ["embeddedAccount.owner", "embeddedAccount.tap"],
            handlers: [Handler(name: "appear", parameters: 0, action: 0), Handler(name: "tap", parameters: 0, action: 1)],
            sources: [Source(slot: 0, function: 0, args: [])])
        let source = LoomScreenSource.binary(document.encoded())
        let first = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: firstAccount, frame: frame, libraries: libraries))
        let second = try XCTUnwrap(LoomEmbeddedScreen(source, environment: environment, account: nil, frame: frame, libraries: libraries, images: images))
        second.account = secondAccount
        XCTAssertEqual(sourceAccounts, [firstIdentity, nil])
        XCTAssertEqual(actionAccounts["appear"], [firstIdentity, nil])
        XCTAssertEqual(first.view.runtime.value(of: "hasAccount"), .bool(true))
        XCTAssertEqual(second.view.runtime.value(of: "hasAccount"), .bool(false))
        XCTAssertTrue(LoomScreenController.account(of: first.view) === firstAccount)
        XCTAssertTrue(LoomScreenController.account(of: second.view) === secondAccount)
        XCTAssertNil(LoomScreenController.owner(of: first.view))
        XCTAssertNil(LoomScreenController.owner(of: second.view))
        XCTAssertTrue(first.view.images === firstAccount.loomImages)
        XCTAssertTrue(first.view.media?(first.view.runtime.root, { _ in }) === media)
        XCTAssertTrue(second.view.images === images)
        XCTAssertNil(second.view.media)
        XCTAssertNil(LoomScreenController.account(of: LoomPlatformView()))
        let accountless = try embed(plainSource, environment: environment)
        XCTAssertNil(LoomScreenController.account(of: accountless.view))
        let controller = try LoomScreenController(plainSource, environment: environment)
        controller.account = firstAccount
        _ = controller.view
        let controllerView = try XCTUnwrap(controller.loomView)
        XCTAssertTrue(LoomScreenController.owner(of: controllerView) === controller)
        XCTAssertTrue(LoomCall(origin: controllerView, send: { _, _ in }).ownerScreen === controller)
        XCTAssertNil(LoomCall(origin: first.view, send: { _, _ in }).ownerScreen)
        XCTAssertNil(LoomCall(origin: controller.view, send: { _, _ in }).ownerScreen)
        XCTAssertNil(LoomCall(send: { _, _ in }).ownerScreen)
        XCTAssertTrue(LoomScreenController.account(of: controllerView) === firstAccount)
        XCTAssertTrue(LoomScreenController.account(of: second.view) === secondAccount)
        XCTAssertTrue(first.handle("tap"))
        XCTAssertTrue(second.handle("tap"))
        XCTAssertEqual(actionAccounts["tap"], [firstIdentity, secondIdentity])
        XCTAssertEqual(sourceAccounts, [firstIdentity, nil])
        second.view.startSources()
        XCTAssertEqual(sourceAccounts, [firstIdentity, nil, secondIdentity])
        XCTAssertEqual(second.view.runtime.value(of: "hasAccount"), .bool(true))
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
        XCTAssertNotNil(LoomScreenController.account(of: first.view))
        firstAccount = nil
        XCTAssertNil(releasedFirstAccount)
        XCTAssertNil(LoomScreenController.account(of: first.view))
        var secondAccount: Account? = Account(environment: environment)
        weak var releasedSecondAccount = secondAccount
        weak var releasedScreen: LoomEmbeddedScreen?
        weak var releasedView: LoomView?
        let screenIdentity = try autoreleasepool {
            let screen = try embed(plainSource, environment: environment)
            screen.account = secondAccount
            XCTAssertNotNil(LoomScreenController.account(of: screen.view))
            releasedScreen = screen
            releasedView = screen.view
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
        var starts = 0
        var cancellations = 0
        libraries.implementSource("embeddedAccount.owner") { _, call, _ in
            guard let view = call.origin as? LoomView, let account = LoomScreenController.account(of: view) else {
                XCTFail("The source must see its embedded account at startup")
                return {}
            }
            starts += 1
            return {
                withExtendedLifetime(account) { cancellations += 1 }
            }
        }
        let document = Document(state: [StateSlot(name: "owner", initial: .null)], nodes: [textNode],
                                functions: ["embeddedAccount.owner"], sources: [Source(slot: 0, function: 0, args: [])])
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
        XCTAssertTrue(screen.view.images === account.loomImages)
        let factory = try XCTUnwrap(screen.view.media)
        XCTAssertTrue(factory(screen.view.runtime.root, { _ in }) === explicit)
        XCTAssertEqual(calls, ["explicit"])
        XCTAssertTrue(factory(screen.view.runtime.root, { _ in }) === fallback)
        XCTAssertEqual(calls, ["explicit", "explicit", "account"])
        XCTAssertEqual(screen.view.mediaMeasure?(screen.view.runtime.root, 100), CGSize(width: 100, height: 16))
        let layers = try XCTUnwrap(screen.view.hostedLayers)
        XCTAssertNil(layers(screen.view.runtime.root))
        XCTAssertEqual(hostedLayerRequests, 1)
        let images = LoomPickedImages()
        let fallbackScreen = try XCTUnwrap(LoomEmbeddedScreen(plainSource, environment: environment, account: account, frame: frame, images: images))
        assertOwnLibraryOnly(fallbackScreen.document, allowed: [])
        XCTAssertTrue(fallbackScreen.view.images === images)
        XCTAssertTrue(fallbackScreen.view.media?(fallbackScreen.view.runtime.root, { _ in }) === fallback)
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
        let document = Document(nodes: [Node(kind: .image, props: [Prop(.image, .constant(.string("icon.embedded")))])])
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
    func testMetaStateSeedingAppearAndEventForwarding() throws {
        let document = Document(
            state: ["width", "height", "appeared"].map { StateSlot(name: $0, initial: .int(0)) },
            exprs: [Expr(code: [.slot(0)]), Expr(code: [.local(0)]), Expr(code: [.slot(2), .call(.str, 1)])],
            actions: [Action(ops: [.set(slot: 2, expr: 0)]), Action(ops: [.emit(name: "forwarded", args: [1])])],
            nodes: [Node(kind: .text, props: [Prop(.text, .expr(2))])],
            handlers: [Handler(name: "appear", parameters: 0, action: 0), Handler(name: "forward", parameters: 1, action: 1)],
            meta: LoomRecord(["widthState": .string("width"), "heightState": .string("height"), "acceptsFocus": .bool(false),
                              "background": .string("clear"), "structuralAnimation": .int(0)]))
        let screen = try embed(.binary(document.encoded()), state: ["width": .int(1), "height": .int(1)]), view = screen.view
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
        let shouldScroll = try XCTUnwrap(screen.view.shouldScroll)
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
    func testLoomViewUpdatesRasterScaleOnBackingChange() throws {
        let screen = try embed(plainSource), view = screen.view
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
        let document = Document(exprs: [Expr(code: [.push(.string("key")), .call(.l10n, 1)])],
                                nodes: [Node(kind: .text, props: [Prop(.text, .expr(0))])])
        let screen = try XCTUnwrap(LoomEmbeddedScreen(.binary(document.encoded()), environment: environment, account: nil, frame: frame, initialAppearance: feed.initial, appearance: feed.signal))
        assertOwnLibraryOnly(screen.document, allowed: [])
        XCTAssertEqual(feed.subscriberCount, 1)
        XCTAssertEqual(environment.contextBuilds, 1)
        XCTAssertEqual(environment.themeBuilds, 1)
        XCTAssertTrue(screen.view.theme.isDark)
        XCTAssertEqual(screen.view.themeStats.switches, 0)
        XCTAssertEqual(screen.view.runtime.root.style.text, "Before")
        themeKey = 2
        activeTheme = .light
        feed.promise.set(Appearance(language: feed.initial.language, presentation: changedTheme))
        XCTAssertEqual(environment.themeBuilds, 2)
        XCTAssertEqual(environment.contextBuilds, 1)
        XCTAssertFalse(screen.view.theme.isDark)
        XCTAssertEqual(screen.view.themeStats.switches, 1)
        XCTAssertEqual(screen.view.themeStats.contextRefreshes, 0)
        label = "After"
        feed.promise.set(Appearance(language: language, presentation: changedTheme))
        XCTAssertEqual(environment.themeBuilds, 2)
        XCTAssertEqual(environment.contextBuilds, 2)
        XCTAssertEqual(screen.view.themeStats.contextRefreshes, 1)
        XCTAssertEqual(screen.view.runtime.root.style.text, "After")
        let switches = screen.view.themeStats.switches
        feed.promise.set(Appearance(language: language, presentation: changedTheme))
        XCTAssertEqual(environment.themeBuilds, 2)
        XCTAssertEqual(environment.contextBuilds, 2)
        XCTAssertEqual(screen.view.themeStats.switches, switches)
        XCTAssertEqual(screen.view.themeStats.contextRefreshes, 1)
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
        let document = Document(state: [StateSlot(name: "count", initial: .int(0))],
                                exprs: [Expr(code: [.slot(0), .call(.str, 1)])],
                                nodes: [Node(kind: .text, props: [Prop(.text, .expr(0))])])
        weak var releasedScreen: LoomEmbeddedScreen?
        weak var releasedView: LoomView?
        weak var releasedLibraries: LoomLibraries?
        weak var releasedAccount: Account?
        try autoreleasepool {
            let environment = makeEnvironment()
            let libraries = LoomLibraries()
            var account: Account? = Account(environment: environment)
            let screen = try XCTUnwrap(LoomEmbeddedScreen(.binary(document.encoded()), environment: environment, account: account, frame: frame, libraries: libraries, initialAppearance: feed.initial, appearance: feed.signal))
            assertOwnLibraryOnly(screen.document, allowed: [])
            releasedScreen = screen
            releasedView = screen.view
            releasedLibraries = libraries
            releasedAccount = account
            screen.externalScroll = { [weak account] _ in account != nil }
            account = nil
            XCTAssertNil(releasedAccount)
            window?.contentView?.addSubview(screen.view)
            XCTAssertTrue(screen.view.window === window)
            XCTAssertEqual(feed.subscriberCount, 1)
            for value in 1 ... 50 {
                screen.view.runtime.set("count", .int(value))
                screen.view.updateNow()
            }
            XCTAssertEqual(screen.view.runtime.value(of: "count"), .int(50))
            feed.promise.set(Appearance(language: feed.initial.language, presentation: feed.initial.presentation.withUpdatedFontSize(16)))
            #if os(macOS)
            XCTAssertEqual(screen.view.themeStats.switches, 1)
            #endif
            screen.view.removeFromSuperview()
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
