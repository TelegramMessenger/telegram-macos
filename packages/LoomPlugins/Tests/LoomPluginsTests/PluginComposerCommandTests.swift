import Foundation
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@testable import LoomPlugins

final class PluginComposerCommandTests: XCTestCase {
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

    private func harness() throws -> ComposerTestHarness {
        try makeComposerHarness(id: pluginID, source: source, grants: ["messages.compose": true, "ui.page": true],
                                consent: ["messages.compose", "ui.page"], backend: backend, now: { [unowned self] in self.now },
                                isPeerVisible: { _ in true })
    }

    private func openAlice(_ h: ComposerTestHarness) throws { try open(h, "alice") }

    private func open(_ h: ComposerTestHarness, _ id: String) throws {
        try tapComposer(h.plugin, id)
        h.page.surface.syncEmbeddedComposer()
        now += 1
    }

    private func list(_ h: ComposerTestHarness, _ slot: String) -> [String] {
        h.plugin.updateNow()
        return (h.plugin.runtime.value(of: slot)?.asList ?? []).compactMap(\.asString)
    }

    private func type(_ h: ComposerTestHarness, _ text: String) {
        h.composer.embeddedView.publish("text", .string(text))
        h.composer.embeddedView.updateNow()
        h.composer.textEdited(text)
    }

    func testCommandsDoubledPrefixAndWithoutAChatRouting() throws {
        let h = try harness()
        XCTAssertNil(h.composer.target)
        XCTAssertTrue(h.composer.showsEmbedded)
        XCTAssertTrue(h.composer.submit("hello"))
        XCTAssertTrue(h.composer.submit("/help"))
        XCTAssertEqual(list(h, "commands"), ["hello", "/help"])
        XCTAssertTrue(backend.sent.isEmpty)

        try openAlice(h)
        XCTAssertTrue(h.composer.submit("/open bob"))
        XCTAssertEqual(list(h, "commands"), ["hello", "/help", "/open bob"])
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertEqual(h.composer.currentText(), "")
        XCTAssertTrue(h.composer.submit("hi there"))
        XCTAssertEqual(backend.sent.map(\.text), ["hi there"])
        XCTAssertTrue(h.runtime.registry.journal(pluginID).contains { $0.operation == "composer.command" && $0.allowed })

        now += 1
        XCTAssertTrue(h.composer.submit("//start"))
        XCTAssertEqual(backend.sent.map(\.text), ["hi there", "/start"])
        type(h, "//sta")
        XCTAssertEqual(list(h, "inputs"), [])
        XCTAssertEqual(list(h, "commands"), ["hello", "/help", "/open bob"])
    }

    func testChatWithoutSendRightsLeavesTheLineToThePlugin() throws {
        let h = try harness()
        try open(h, "muted")
        h.composer.embeddedView.updateNow()
        XCTAssertTrue(h.composer.isReadOnly)
        XCTAssertTrue(h.composer.ownsLine)
        XCTAssertEqual(h.composer.embeddedView.element(withId: "composer-title")?.style.text, "Muted Group ›", "the chat stays visible as context")
        XCTAssertEqual(h.composer.embeddedView.runtime.value(of: "readOnly"), .bool(true))
        XCTAssertEqual(h.composer.embeddedView.runtime.value(of: "placeholder"), .string("Plugins.Composer.ReadOnlyCommands"))
        XCTAssertEqual(h.composer.embeddedView.element(withId: "composer-field")?.style.disabled, false, "commands can still be typed")
        type(h, "hello")
        XCTAssertEqual(list(h, "inputs"), ["hello"])
        XCTAssertTrue(h.composer.submit("hello"))
        XCTAssertTrue(h.composer.submit("/help"))
        XCTAssertEqual(list(h, "commands"), ["hello", "/help"])
        XCTAssertFalse(h.composer.submit("//start"), "an escaped prefix would be a message, and this chat takes none")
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
            XCTAssertTrue(h.plugin.dispatch("trySet", [.string(refused)]))
            XCTAssertEqual(h.composer.currentText(), "", refused)
        }
        XCTAssertTrue(h.plugin.dispatch("trySet", [.string("/ok")]))
        XCTAssertEqual(h.composer.currentText(), "/ok")
        type(h, "a message the user is typing")
        XCTAssertTrue(h.plugin.dispatch("trySet", [.string("/clobber")]))
        XCTAssertEqual(h.composer.currentText(), "a message the user is typing", "a message is never replaced")
        XCTAssertTrue(h.runtime.registry.journal(pluginID).contains { $0.operation == "composer.setText" && !$0.allowed })
    }

    func testPluginSetTextRoutesToThePluginAndRestartsTheGuard() throws {
        let h = try harness()
        try openAlice(h)
        XCTAssertTrue(h.plugin.dispatch("trySet", [.string("/rm everything")]))
        XCTAssertTrue(h.composer.submit(h.composer.currentText()))
        XCTAssertEqual(list(h, "commands"), ["/rm everything"])
        XCTAssertTrue(backend.sent.isEmpty, "text the plugin set goes back to the plugin, not the chat")

        now += 1
        XCTAssertTrue(h.plugin.dispatch("trySet", [.string("/x hello")]))
        type(h, "x hello")
        XCTAssertFalse(h.composer.submit("x hello"), "the user just removed the prefix from plugin text")
        now += LoomPluginComposer.labelDelay + 0.01
        XCTAssertTrue(h.composer.submit("x hello"))
        XCTAssertEqual(backend.sent.map(\.text), ["x hello"])
    }
}
