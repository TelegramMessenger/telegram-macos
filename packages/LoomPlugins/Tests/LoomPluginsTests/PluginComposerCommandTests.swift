import AppKit
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginComposerCommandTests: XCTestCase {
    private typealias JSON = [String: Any]
    private let pluginID = "org.example.commands"
    private var now: TimeInterval = 100
    private let backend = FakeComposerBackend()

    private let source = """
    import plugin
    state context = [:]
    state commands = []
    state inputs = []
    state keys = []
    on composerCommand(text) { commands = commands + [text] }
    on composerInput(text) { inputs = inputs + [text] }
    on composerKey(name, text) {
        keys = keys + [name + ":" + text]
        if name == "up" { plugin.setComposerText("/recalled") } else if name == "tab" { plugin.setComposerText(text + "pleted") } else { plugin.passKey() }
    }
    on trySet(text) { plugin.setComposerText(text) }
    VStack(spacing: 0) {
        Button("Alice") { plugin.composeTo("peer:0:7") }.id("alice")
        Button("Muted") { plugin.composeTo("peer:2:10") }.id("muted")
        Composer(style: "plain", font: "monospaced", color: "#F0F0F0", placeholder: "#9A9A9A", accent: "#5AF78E", commandPrefix: "/").frame(width: 400, height: 28).id("slot")
        Spacer()
    }.background("#000000").fillWidth().fillHeight()
    """

    private struct Harness {
        let runtime: LoomPluginRuntime
        let page: LoomPluginPage
        let window: NSWindow
        var plugin: LoomView { page.view.pluginView }
        var composer: LoomPluginComposer { page.view.composer! }
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-commands-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func harness() throws -> Harness {
        _ = NSApplication.shared
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Commands", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": [["id": "messages.compose", "required": true, "reason": "Needed for the test"],
                            ["id": "ui.page", "required": true, "reason": "Needed for the test"]],
            "extensions": [["id": "page", "point": "page", "document": "main", "title": "Page"]]
        ]
        let package = try LoomPluginPackage(files: ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                                                    "documents/main.loom": Data(source.utf8)])
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: ["messages.compose", "ui.page"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.uptime = { [unowned self] in self.now }
        runtime.composerBackend = { [backend] in backend }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .dark }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.present(try XCTUnwrap(runtime.contributions(.page).first), context: .page(nil))
        let page = try XCTUnwrap(pushed)
        page.view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        page.view.composer?.isFrontmost = { true }
        return Harness(runtime: runtime, page: page, window: window)
    }

    private func openAlice(_ h: Harness) throws {
        try open(h, "alice")
    }

    private func open(_ h: Harness, _ id: String) throws {
        let button = try XCTUnwrap(h.plugin.element(id: id))
        h.plugin.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: true)
        h.plugin.updateNow()
        h.page.view.syncEmbeddedComposer()
        now += 1
    }

    private func list(_ h: Harness, _ slot: String) -> [String] {
        h.plugin.updateNow()
        return (h.plugin.runtime.value(of: slot)?.asList ?? []).compactMap(\.asString)
    }

    private func type(_ h: Harness, _ text: String) {
        h.composer.embeddedView.publish("text", .string(text))
        h.composer.embeddedView.updateNow()
        h.composer.textEdited(text)
    }

    func testReturnClearsTheFieldTheUserIsTypingIn() throws {
        let h = try harness()
        let field = try XCTUnwrap(h.composer.embeddedView.firstTextInputResponder())
        XCTAssertTrue(h.window.makeFirstResponder(field))
        let editor = try XCTUnwrap(h.window.firstResponder as? NSTextView)
        editor.string = "/chats"
        type(h, "/chats")
        XCTAssertTrue(h.composer.submit("/chats"))
        XCTAssertEqual(list(h, "commands"), ["/chats"])
        XCTAssertEqual(editor.string, "", "the live field editor is cleared, not only the document state")
        XCTAssertEqual(h.composer.currentText(), "")
        try openAlice(h)
        XCTAssertTrue(h.window.makeFirstResponder(field))
        let messageEditor = try XCTUnwrap(h.window.firstResponder as? NSTextView)
        messageEditor.string = "hello"
        type(h, "hello")
        XCTAssertTrue(h.composer.submit("hello"))
        XCTAssertEqual(messageEditor.string, "")
    }

    func testWithoutAChatOnlyCommandsAreAccepted() throws {
        let h = try harness()
        XCTAssertNil(h.composer.target)
        XCTAssertTrue(h.composer.showsEmbedded, "a command line shows even before a chat is open")
        h.composer.embeddedView.updateNow()
        XCTAssertEqual(h.composer.embeddedView.element(id: "composer-title")?.style.text, "$")
        XCTAssertTrue(h.composer.submit("hello"), "without a chat the plugin owns the line")
        XCTAssertTrue(h.composer.submit("/help"))
        XCTAssertEqual(list(h, "commands"), ["hello", "/help"])
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testChatWithoutSendRightsLeavesTheLineToThePlugin() throws {
        let h = try harness()
        try open(h, "muted")
        h.composer.embeddedView.updateNow()
        XCTAssertTrue(h.composer.isReadOnly)
        XCTAssertTrue(h.composer.ownsLine)
        XCTAssertEqual(h.composer.embeddedView.element(id: "composer-title")?.style.text, "Muted Group ›", "the chat stays visible as context")
        XCTAssertEqual(h.composer.embeddedView.runtime.value(of: "readOnly"), .bool(true))
        XCTAssertEqual(h.composer.embeddedView.runtime.value(of: "placeholder"), .string("Plugins.Composer.ReadOnlyCommands"))
        XCTAssertEqual(h.composer.embeddedView.element(id: "composer-field")?.style.disabled, false, "commands can still be typed")
        type(h, "hello")
        XCTAssertEqual(list(h, "inputs"), ["hello"])
        XCTAssertTrue(h.composer.submit("hello"))
        XCTAssertTrue(h.composer.submit("/help"))
        XCTAssertEqual(list(h, "commands"), ["hello", "/help"])
        XCTAssertFalse(h.composer.submit("//start"), "an escaped prefix would be a message, and this chat takes none")
        XCTAssertEqual(h.composer.lastRefusal, .cannotSend)
        XCTAssertTrue(backend.sent.isEmpty)

        backend.change("peer:2:10", LoomPluginComposerPeer(title: "Muted Group", canSend: true, unreadCount: 0))
        h.composer.embeddedView.updateNow()
        XCTAssertFalse(h.composer.ownsLine)
        XCTAssertEqual(h.composer.embeddedView.runtime.value(of: "readOnly"), .bool(false))
        XCTAssertEqual(h.composer.embeddedView.runtime.value(of: "placeholder"), .string("Plugins.Composer.CommandPlaceholder"))
        XCTAssertTrue(h.composer.submit("hi there"))
        XCTAssertEqual(backend.sent.map(\.text), ["hi there"])
        XCTAssertEqual(list(h, "commands"), ["hello", "/help"])
    }

    func testCommandsGoToThePluginAndMessagesToTheChat() throws {
        let h = try harness()
        try openAlice(h)
        XCTAssertTrue(h.composer.submit("/open bob"))
        XCTAssertEqual(list(h, "commands"), ["/open bob"])
        XCTAssertTrue(backend.sent.isEmpty, "a command is never sent")
        XCTAssertEqual(h.composer.currentText(), "")
        XCTAssertTrue(h.composer.submit("hi there"))
        XCTAssertEqual(backend.sent.map(\.text), ["hi there"])
        XCTAssertEqual(list(h, "commands"), ["/open bob"], "a message never reaches the plugin")
        XCTAssertTrue(h.runtime.registry.journal(pluginID).contains { $0.operation == "composer.command" && $0.allowed })
    }

    func testDoubledPrefixSendsAMessageThatStartsWithIt() throws {
        let h = try harness()
        try openAlice(h)
        XCTAssertTrue(h.composer.submit("//start"))
        XCTAssertEqual(backend.sent.map(\.text), ["/start"])
        XCTAssertEqual(list(h, "commands"), [])
        type(h, "//sta")
        XCTAssertEqual(list(h, "inputs"), [], "the plugin doesn't see a //message being typed")
    }

    func testMessageTextNeverReachesThePluginWhileTyping() throws {
        let h = try harness()
        try openAlice(h)
        type(h, "/he")
        type(h, "hello")
        type(h, "hello world")
        XCTAssertEqual(list(h, "inputs"), ["/he"])
        XCTAssertFalse(h.composer.routeKey("up"), "keys in a message stay with Telegram's field")
        XCTAssertFalse(h.composer.routeKey("tab"))
        XCTAssertEqual(list(h, "keys"), [])
        type(h, "")
        XCTAssertTrue(h.composer.routeKey("up"), "an empty line recalls history")
        XCTAssertEqual(h.composer.currentText(), "/recalled")
        type(h, "/com")
        XCTAssertTrue(h.composer.routeKey("tab"))
        XCTAssertEqual(h.composer.currentText(), "/completed")
        XCTAssertEqual(list(h, "keys"), ["up:", "tab:/com"])
    }

    func testPluginCanOnlySetCommandText() throws {
        let h = try harness()
        try openAlice(h)
        for refused in ["hello", "//evil", "/two\nlines"] {
            XCTAssertTrue(h.plugin.handle("trySet", [.string(refused)]))
            XCTAssertEqual(h.composer.currentText(), "", refused)
        }
        XCTAssertTrue(h.plugin.handle("trySet", [.string("/ok")]))
        XCTAssertEqual(h.composer.currentText(), "/ok")
        type(h, "a message the user is typing")
        XCTAssertTrue(h.plugin.handle("trySet", [.string("/clobber")]))
        XCTAssertEqual(h.composer.currentText(), "a message the user is typing", "a message is never replaced")
        XCTAssertTrue(h.runtime.registry.journal(pluginID).contains { $0.operation == "composer.setText" && !$0.allowed })
    }

    func testPluginSetTextRoutesToThePluginAndRestartsTheGuard() throws {
        let h = try harness()
        try openAlice(h)
        XCTAssertTrue(h.plugin.handle("trySet", [.string("/rm everything")]))
        XCTAssertTrue(h.composer.submit(h.composer.currentText()))
        XCTAssertEqual(list(h, "commands"), ["/rm everything"])
        XCTAssertTrue(backend.sent.isEmpty, "text the plugin set goes back to the plugin, not the chat")

        now += 1
        XCTAssertTrue(h.plugin.handle("trySet", [.string("/x hello")]))
        type(h, "x hello")
        XCTAssertFalse(h.composer.submit("x hello"), "the user just removed the prefix from plugin text")
        XCTAssertEqual(h.composer.lastRefusal, .labelTooRecent)
        now += LoomPluginComposer.labelDelay + 0.01
        XCTAssertTrue(h.composer.submit("x hello"))
        XCTAssertEqual(backend.sent.map(\.text), ["x hello"])
    }
}
