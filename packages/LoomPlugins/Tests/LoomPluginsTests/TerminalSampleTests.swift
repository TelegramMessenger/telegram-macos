import AppKit
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class TerminalSampleTests: XCTestCase {
    private let backend = FakeComposerBackend()

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-terminal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func open(context: LoomPluginContext) throws -> (LoomPluginRuntime, LoomPluginPage, NSWindow) {
        _ = NSApplication.shared
        let folder = try XCTUnwrap(LoomPluginGallery.pluginsDirectory()).appendingPathComponent("terminal", isDirectory: true)
        let package = try LoomPluginPackage(folder: folder)
        XCTAssertEqual(package.manifest.requestedGrants, ["chats.read", "messages.read", "messages.compose", "ui.page"])
        XCTAssertEqual(package.manifest.extensions.map(\.point), [.chatListMenu, .page])
        XCTAssertTrue(package.manifest.extensions.allSatisfy(\.drawsOwnHeader))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: package.manifest.requestedGrants)
        let mock = TelegramReadMockBackend(mode: .populated)
        let runtime = LoomPluginRuntime(registry: registry, backend: { mock }, isPeerVisible: { _ in true })
        runtime.composerBackend = { [backend] in backend }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .dark }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        let point: LoomPluginPoint = context.point
        interface.present(try XCTUnwrap(runtime.contributions(point).first), context: context)
        let page = try XCTUnwrap(pushed)
        page.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        return (runtime, page, window)
    }

    func testTerminalRunsCommandsAndChatsThroughTheSingleHostField() throws {
        let (runtime, page, _) = try open(context: .chatListMenu)
        XCTAssertTrue(page.ownsHeader, "the terminal draws its own header at full height")
        let view = page.view.pluginView
        let composer = try XCTUnwrap(page.view.composer)
        composer.isFrontmost = { true }
        func pump() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15)); view.updateNow(); page.view.syncEmbeddedComposer() }
        func console() -> String { "\(view.runtime.value(of: "console") ?? .null)" }
        func type(_ text: String) {
            composer.embeddedView.publish("text", .string(text))
            composer.embeddedView.updateNow()
            composer.textEdited(text)
            pump()
        }
        pump()
        XCTAssertTrue(composer.isEmbedded)
        XCTAssertTrue(composer.showsEmbedded, "the host field is the terminal's only input, also before a chat is open")
        XCTAssertEqual(view.element(id: "command-line")?.style.hidden, true, "no plugin prompt next to it")
        if case let .record(insets)? = view.runtime.value(of: "insets") {
            XCTAssertEqual(insets["top"]?.asDouble, Double(LoomPluginFloatingChrome.band))
        } else {
            XCTFail("the terminal reads its chrome insets")
        }
        XCTAssertTrue(composer.submit("hi"), "no chat is open, so the whole line belongs to the terminal")
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertTrue(composer.submit("/chats"))
        pump()
        XCTAssertTrue(console().contains("Design Systems"), console())
        XCTAssertTrue(composer.submit("/open ave"))
        pump()
        XCTAssertEqual(composer.target?.id, "peer:0:9", "a command typed in Telegram's field is the user's action")
        XCTAssertEqual(view.runtime.value(of: "activeTitle"), .string("Avery Chen"))
        composer.embeddedView.updateNow()
        XCTAssertEqual(composer.embeddedView.element(id: "composer-title")?.style.text, "Avery Chen ›")
        type("")
        XCTAssertTrue(composer.routeKey("up"))
        XCTAssertEqual(composer.currentText(), "/open ave", "↑ recalls the last command into the field")
        type("/open des")
        XCTAssertTrue(composer.routeKey("tab"))
        XCTAssertEqual(composer.currentText(), "/open @design_loom")
        type("hello there")
        XCTAssertNotEqual(view.runtime.value(of: "line"), .string("hello there"), "the terminal never sees a message being typed")
        XCTAssertFalse(composer.routeKey("up"))
        XCTAssertTrue(composer.submit("/close"))
        pump()
        XCTAssertNil(composer.target)
        _ = runtime
    }

    func testOpeningFromAChatShowsThatChatAndPointsTheComposerAtIt() throws {
        let peer = LoomPluginPeer(namespace: 0, id: 9)
        let (_, page, _) = try open(context: .page(peer))
        let view = page.view.pluginView
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.3))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "activeTitle"), .string("Avery Chen"))
        XCTAssertEqual(page.view.composer?.target?.id, peer.id, "Telegram points its composer at the chat the user opened the page from")
    }
}
