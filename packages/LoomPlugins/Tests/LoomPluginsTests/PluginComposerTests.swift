#if canImport(AppKit)
import AppKit
#endif
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import PlatformServices
import XCTest
@testable import LoomPlugins

final class FakeComposerBackend: LoomPluginComposerBackend {
    var peers: [String: LoomPluginComposerPeer] = [
        "peer:0:7": LoomPluginComposerPeer(title: "Alice", canSend: true, unreadCount: 3),
        "peer:0:8": LoomPluginComposerPeer(title: "Bob", canSend: true, unreadCount: 0),
        "peer:0:9": LoomPluginComposerPeer(title: "Avery Chen", canSend: true, unreadCount: 0),
        "peer:2:9": LoomPluginComposerPeer(title: "News", canSend: false, unreadCount: 0),
        "peer:2:10": LoomPluginComposerPeer(title: "Muted Group", canSend: false, unreadCount: 0,
                                            restriction: "Sending messages is not allowed in this group."),
        "peer:0:11": LoomPluginComposerPeer(title: "Hidden", canSend: true, unreadCount: 0)
    ]
    var sent: [(text: String, peer: String)] = []
    var readMarks: [String] = []
    var observing = 0
    private var updates: [String: (LoomPluginComposerPeer?) -> Void] = [:]

    func observeComposerPeer(_ peer: LoomPluginPeer, _ update: @escaping (LoomPluginComposerPeer?) -> Void) -> () -> Void {
        observing += 1
        updates[peer.id] = update
        update(peers[peer.id])
        return { [weak self] in
            self?.observing -= 1
            self?.updates[peer.id] = nil
        }
    }

    func change(_ peerId: String, _ info: LoomPluginComposerPeer) {
        peers[peerId] = info
        updates[peerId]?(info)
    }

    func sendComposedText(_ text: String, to peer: LoomPluginPeer, completion: @escaping (Bool) -> Void) {
        sent.append((text, peer.id))
        completion(true)
    }

    func markComposerPeerRead(_ peer: LoomPluginPeer) {
        readMarks.append(peer.id)
    }
}

struct ComposerTestHarness {
    let registry: LoomPluginRegistry
    let runtime: LoomPluginRuntime
    let interface: LoomPluginInterface
    let page: LoomPluginPage
    let window: PluginTestWindow
    var surface: LoomPluginSurfaceView { page.surface }
    var plugin: LoomView { page.surface.pluginView }
    var composer: LoomPluginComposer { page.surface.composer! }
}

extension XCTestCase {
    func makeComposerHarness(id: String, source: String, grants: [String: Bool], consent: Set<String>,
                             entries: [PluginFixtureJSON] = [["id": "page", "point": "page", "document": "main", "title": "Page"]],
                             backend: FakeComposerBackend, theme: LoomTheme = .dark,
                             now: @escaping () -> TimeInterval,
                             isPeerVisible: @escaping (LoomPluginPeer) -> Bool = { TelegramReadPeerID($0.id)?.namespace != 3 }) throws -> ComposerTestHarness {
        startPluginTestApplication()
        let files = try pluginFixtureFiles(id: id, name: "Composer", source: source, permissions: pluginFixturePermissions(grants), entries: entries)
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-plugin-composer-"))
        try registry.install(registry.prepare(LoomPluginPackage(files: files)), consent: consent)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: isPeerVisible)
        runtime.uptime = now
        runtime.composerBackend = { backend }
        let (interface, page, window) = try openPluginTestPage(runtime, directoryPrefix: "loom-plugin-composer-", theme: theme)
        page.surface.composer?.uptime = now
        page.surface.composer?.isFrontmost = { true }
        return ComposerTestHarness(registry: registry, runtime: runtime, interface: interface, page: page, window: window)
    }

    func tapComposer(_ view: LoomView, _ id: String, direct: Bool = true) throws {
        let button = try XCTUnwrap(view.element(id: id))
        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: direct)
        view.updateNow()
    }
}

final class PluginComposerTests: XCTestCase {
    private let pluginID = "org.example.composer"
    private var now: TimeInterval = 100
    private var hidden: Set<String> = ["peer:0:11"]
    private let backend = FakeComposerBackend()

    private let source = """
    import plugin
    state context = [:]
    state sent = []
    state probe = ""
    on invoke(input) { plugin.composeTo("peer:0:7") }
    on target(peer) { plugin.composeTo(peer) }
    on composerSent(peerId) { sent = sent + [peerId] }
    VStack {
        Button("Alice") { plugin.composeTo("peer:0:7", true) }.id("alice")
        Button("Bob") { plugin.composeTo("peer:0:8") }.id("bob")
        Button("News") { plugin.composeTo("peer:2:9") }.id("news")
        Button("Muted") { plugin.composeTo("peer:2:10") }.id("muted")
        Button("Secret") { plugin.composeTo("peer:3:5") }.id("secret")
        Button("Hidden") { plugin.composeTo("peer:0:11") }.id("hidden")
        Button("Off") { plugin.composeTo("") }.id("off")
        Button("Fake send") { emit("send", "spoofed") }.id("fake-send")
        TextField("Probe", text: $probe).id("probe")
    }
    """

    private func harness(consent: Set<String> = ["messages.compose", "chats.read", "ui.page"]) throws -> ComposerTestHarness {
        try makeComposerHarness(
            id: pluginID, source: source, grants: ["messages.compose": false, "chats.read": true, "ui.page": true], consent: consent,
            entries: [["id": "page", "point": "page", "document": "main", "title": "Page"],
                      ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"]],
            backend: backend, theme: .light, now: { [unowned self] in self.now },
            isPeerVisible: { [unowned self] peer in !self.hidden.contains(peer.id) && TelegramReadPeerID(peer.id)?.namespace != 3 }
        )
    }

    private func tap(_ view: LoomView, _ id: String, direct: Bool = true) throws { try tapComposer(view, id, direct: direct) }

    private func type(_ h: ComposerTestHarness, _ text: String) {
        h.composer.view.publish("text", .string(text))
        h.composer.view.updateNow()
    }

    private func pressReturn(_ h: ComposerTestHarness) throws {
        let field = try XCTUnwrap(h.composer.view.element(id: "composer-field"))
        h.composer.view.runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field,
                                         arguments: [h.composer.view.runtime.value(of: "text") ?? .null], directInput: true)
    }

    private func composerText(_ h: ComposerTestHarness, _ id: String) -> String? {
        h.composer.view.updateNow()
        return h.composer.view.element(id: id)?.style.text
    }

    func testComposerIsAppDrawnBelowTheClippedPluginView() throws {
        let h = try harness()
        XCTAssertFalse(h.composer.isShown)
        XCTAssertEqual(h.surface.content.frame, h.surface.root.bounds)
        try tap(h.plugin, "alice")
        h.surface.root.layoutSubtreeIfNeeded()
        XCTAssertTrue(h.composer.isShown)
        XCTAssertFalse(h.composer.view.isDescendant(of: h.surface.content))
        XCTAssertTrue(h.composer.view.superview === h.surface.root)
        XCTAssertLessThanOrEqual(h.surface.content.frame.maxY, h.composer.view.frame.minY)
        XCTAssertEqual(h.surface.content.layer?.masksToBounds, true)
        XCTAssertEqual(composerText(h, "composer-title"), "Alice")
        XCTAssertEqual(h.composer.view.runtime.value(of: "peerId"), .string("peer:0:7"))
    }

    func testTargetChangesOnlyOnADirectUserAction() throws {
        let h = try harness()
        XCTAssertNil(h.composer.target, "on invoke is not a user action")
        XCTAssertTrue(h.plugin.handle("target", [.string("peer:0:7")]))
        XCTAssertNil(h.composer.target, "a handler run by the plugin itself is not a user action")
        try tap(h.plugin, "alice", direct: false)
        XCTAssertNil(h.composer.target, "an automation tap is not a user action")
        try tap(h.plugin, "alice")
        XCTAssertEqual(h.composer.target?.id, "peer:0:7")
        XCTAssertTrue(h.registry.journal(pluginID).contains { $0.operation == "composer.target" && !$0.allowed })
        try tap(h.plugin, "off")
        XCTAssertNil(h.composer.target)
        XCTAssertFalse(h.composer.isShown)
    }

    func testKeyboardMovesToTheComposerOnlyOnAClickOrControlJ() throws {
        let h = try harness()
        var event: PlatformInputEvent?
        h.runtime.currentEvent = { event }
        #if canImport(AppKit)
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags, code: UInt16, elsewhere: Bool = false) -> PlatformInputEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: h.window.windowNumber + (elsewhere ? 1 : 0),
                             context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
        }
        let click = NSEvent.mouseEvent(with: .leftMouseUp, location: CGPoint(x: 10, y: 400), modifierFlags: [], timestamp: 0,
                                       windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
        #else
        func key(_ characters: String, _ flags: PlatformModifierFlags, code: UInt16, elsewhere: Bool = false) -> PlatformInputEvent? {
            PluginTestEvent(.keyDown, window: elsewhere ? nil : h.window, characters: characters, keyPress: code, modifiers: flags)
        }
        let click = PluginTestEvent(.mouseUp, window: h.window)
        #endif
        func composerHasKeyboard() -> Bool {
            #if canImport(AppKit)
            guard let field = h.composer.view.firstTextInputResponder(), let responder = h.window.firstResponder else { return false }
            if responder === field { return true }
            if let editor = responder as? NSTextView, let delegate = editor.delegate as AnyObject?, delegate === field { return true }
            return false
            #else
            return (h.window.firstResponder as? LoomViewInput)?.view === h.composer.view
            #endif
        }
        event = key("\r", [], code: 36)
        try tap(h.plugin, "alice")
        XCTAssertEqual(h.composer.target?.id, "peer:0:7", "Return still picks the chat")
        XCTAssertFalse(composerHasKeyboard(), "Return never moves the keyboard into the composer")
        XCTAssertTrue(h.registry.journal(pluginID).contains { $0.operation == "composer.focus" && !$0.allowed })
        for refused in [key("j", [.control, .shift], code: 38), key("j", .command, code: 38), key("k", .control, code: 40),
                        key("j", .control, code: 38, elsewhere: true), nil] {
            event = refused
            try tap(h.plugin, "alice")
            XCTAssertFalse(composerHasKeyboard())
        }
        event = key("j", .control, code: 38)
        try tap(h.plugin, "alice")
        XCTAssertTrue(composerHasKeyboard(), "the user's Control+J moves the keyboard")
        h.window.makeFirstResponder(nil)
        event = click
        try tap(h.plugin, "alice")
        XCTAssertTrue(composerHasKeyboard(), "a click moves the keyboard")
        XCTAssertThrowsError(try LoomCompiler.compile("import plugin\non go() { plugin.composeTo(\"peer:0:7\", true, true) }\nText(\"x\")",
                                                      libraries: LoomPluginLibraries.declarations(), trust: .user))
    }

    func testPluginCannotReadSetOrSendTheComposersText() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        type(h, "my private words")
        try tap(h.plugin, "fake-send")
        XCTAssertTrue(backend.sent.isEmpty, "the plugin's own emit never reaches the host composer")
        let slots = h.plugin.runtime.slots.map { "\($0)" }.joined()
        XCTAssertFalse(slots.contains("my private words"), "the typed text never enters the plugin's state")

        let declared = Set(LoomPluginLibraries.plugin.functions.map(\.name))
        XCTAssertTrue(declared.isDisjoint(with: ["composerText", "readComposer", "composerSend", "send", "sendComposer", "composer"]))
        for call in ["plugin.composerText()", "plugin.readComposer()", "plugin.sendComposer()"] {
            XCTAssertThrowsError(try LoomCompiler.compile("import plugin\non go() { \(call) }\nText(\"x\")",
                                                          libraries: LoomPluginLibraries.declarations(), trust: .user), call)
        }

        try pressReturn(h)
        XCTAssertEqual(backend.sent.map(\.text), ["my private words"])
        XCTAssertEqual(backend.sent.map(\.peer), ["peer:0:7"])
        h.plugin.updateNow()
        XCTAssertEqual(h.plugin.runtime.value(of: "sent"), .list([.string("peer:0:7")]), "the plugin learns only where a message went")
        XCTAssertEqual(h.composer.view.runtime.value(of: "text"), .string(""))
    }

    func testSwitchingTargetThenSendingAtOnceIsRefused() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        type(h, "for alice")
        try tap(h.plugin, "bob")
        XCTAssertEqual(h.composer.target?.id, "peer:0:8")
        XCTAssertEqual(h.composer.view.runtime.value(of: "text"), .string(""), "text typed for one chat never follows a switch to another")
        type(h, "for bob")
        XCTAssertFalse(h.composer.submit("for bob"))
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertEqual(composerText(h, "composer-caption"), "Plugins.Composer.CheckRecipient")
        now += LoomPluginComposer.labelDelay + 0.01
        XCTAssertTrue(h.composer.submit("for bob"))
        XCTAssertEqual(backend.sent.map(\.peer), ["peer:0:8"])

        try tap(h.plugin, "alice")
        XCTAssertEqual(h.composer.view.runtime.value(of: "text"), .string("for alice"), "each chat keeps its own draft")
        XCTAssertFalse(h.composer.submit("for alice"))
        now += 1
        XCTAssertTrue(h.composer.submit("for alice"))
        XCTAssertEqual(backend.sent.map(\.peer), ["peer:0:8", "peer:0:7"])
    }

    func testFrontmostPrivacyHiddenSecretAndReadOnlyChatsAreRefused() throws {
        let h = try harness()
        try tap(h.plugin, "secret")
        XCTAssertNil(h.composer.target)
        try tap(h.plugin, "hidden")
        XCTAssertNil(h.composer.target)

        try tap(h.plugin, "muted")
        now += 1
        h.composer.view.updateNow()
        XCTAssertTrue(h.composer.isReadOnly)
        XCTAssertEqual(h.composer.view.runtime.value(of: "placeholder"), .string("Sending messages is not allowed in this group."))
        XCTAssertEqual(h.composer.view.element(id: "composer-field")?.style.disabled, true)
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertTrue(h.runtime.writeJournal.entries(for: pluginID).contains { $0.decision == .denied && $0.errorCode == .permissionDenied })

        try tap(h.plugin, "news")
        h.composer.view.updateNow()
        XCTAssertEqual(h.composer.view.runtime.value(of: "placeholder"), .string("Plugins.Composer.ReadOnly"))
        XCTAssertFalse(h.composer.submit("hello"))

        try tap(h.plugin, "alice")
        now += 1
        h.composer.isFrontmost = { false }
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertTrue(h.runtime.writeJournal.entries(for: pluginID).contains { $0.decision == .denied && $0.errorCode == .confirmationUnavailable })
        h.composer.isFrontmost = { true }

        backend.change("peer:0:7", LoomPluginComposerPeer(title: "Alice", canSend: false, unreadCount: 0, restriction: "Blocked"))
        XCTAssertTrue(h.composer.isReadOnly)
        XCTAssertFalse(h.composer.submit("hello"))
        backend.change("peer:0:7", LoomPluginComposerPeer(title: "Alice", canSend: true, unreadCount: 0))
        XCTAssertFalse(h.composer.isReadOnly)
        XCTAssertTrue(h.composer.submit("hello"))
        XCTAssertEqual(backend.sent.map(\.text), ["hello"])

        now += 1
        hidden.insert("peer:0:7")
        XCTAssertFalse(h.composer.submit("hidden"))
        XCTAssertNil(h.composer.target)

        try tap(h.plugin, "bob")
        now += 1
        h.runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: true))
        XCTAssertFalse(h.composer.submit("private"))
        XCTAssertEqual(backend.sent.count, 1)
    }

    func testRateLimitJournalReadMarkAndOverlayExclusion() throws {
        let h = try harness()
        XCTAssertTrue(h.runtime.composerFrames(in: h.window).isEmpty)
        h.composer.isFrontmost = { false }
        try tap(h.plugin, "alice")
        XCTAssertTrue(backend.readMarks.isEmpty)
        h.composer.isFrontmost = { true }
        now += 2
        h.composer.markReadIfShown()
        XCTAssertEqual(backend.readMarks, ["peer:0:7"])
        h.composer.markReadIfShown()
        XCTAssertEqual(backend.readMarks.count, 1)

        let frames = h.runtime.composerFrames(in: h.window)
        XCTAssertEqual(frames.count, 1)
        #if canImport(AppKit)
        let overlay = LoomPluginOverlayView(theme: .light)
        overlay.mount(in: h.surface.root)
        overlay.exclude(frames.map { overlay.host.convert($0, from: nil) })
        XCTAssertNotNil(overlay.host.layer?.mask)
        XCTAssertNil(overlay.host.hitTest(NSPoint(x: 100, y: 20)))
        #endif

        XCTAssertTrue(h.composer.submit("very secret text"))
        XCTAssertFalse(h.composer.submit("two"))
        let writes = h.runtime.writeJournal.entries(for: pluginID)
        XCTAssertEqual(writes.map(\.decision), [.executed, .rateLimited])
        XCTAssertTrue(writes.allSatisfy { $0.permission.rawValue == "messages.compose" && $0.operation == .sendText })
        let mirrored = h.registry.journal(pluginID)
        XCTAssertTrue(mirrored.contains { $0.permission == "messages.compose" && $0.allowed })
        XCTAssertFalse("\(writes)\(mirrored)".contains("secret text"))

        for index in 0..<(LoomPluginComposer.burst - 1) {
            now += LoomPluginComposer.minimumInterval + 0.01
            XCTAssertTrue(h.composer.submit("message \(index)"))
        }
        now += LoomPluginComposer.minimumInterval + 0.01
        XCTAssertFalse(h.composer.submit("over the burst"))
        XCTAssertEqual(backend.sent.count, LoomPluginComposer.burst)
        now += LoomPluginComposer.burstWindow
        XCTAssertTrue(h.composer.submit("later"))
        XCTAssertFalse(h.composer.submit(String(repeating: "x", count: LoomPluginComposer.maxLength + 1)))
        XCTAssertFalse(h.composer.submit("   "))

        try tap(h.plugin, "off")
        XCTAssertTrue(h.runtime.composerFrames(in: h.window).isEmpty)
        #if canImport(AppKit)
        overlay.exclude([])
        XCTAssertNil(overlay.host.layer?.mask)
        #endif
    }

    #if canImport(AppKit)
    func testDefaultColorsAreTheSystemGraysInSRGB() throws {
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        for (sample, grays) in [(CGFloat(1), [CGFloat(0.07), 0.38, 0]), (0, [0.96, 0.68, 1])] {
            let colors = LoomPluginComposerContrast.resolve(LoomPluginComposerSlot(), samples: [.init(red: sample, green: sample, blue: sample)])
            for (color, gray) in zip([colors.text, colors.placeholder, colors.accent], grays) {
                let native = try XCTUnwrap(CGColor(gray: gray, alpha: 1).converted(to: sRGB, intent: .defaultIntent, options: nil)?.components)
                XCTAssertEqual(color.components.count, native.count)
                for (value, expected) in zip(color.components, native) { XCTAssertEqual(value, expected, accuracy: 0.001) }
            }
        }
    }
    #endif

    func testComposeGrantAndPanelsRestrictions() throws {
        let denied = try harness(consent: ["chats.read", "ui.page"])
        try tap(denied.plugin, "alice")
        XCTAssertNil(denied.composer.target)
        XCTAssertTrue(denied.registry.journal(pluginID).contains { $0.permission == "messages.compose" && !$0.allowed })

        let h = try harness()
        let panel = try h.runtime.open(try XCTUnwrap(h.runtime.contributions(.floatingPanel).first), context: .floatingPanel(nil))
        defer { panel.cancel() }
        let view = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        try tap(view, "alice")
        XCTAssertNil(panel.composer)
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testReviewListsComposeAsAWrite() throws {
        let package = try LoomPluginPackage(files: pluginFixtureFiles(
            id: pluginID, name: "Composer", source: source,
            permissions: pluginFixturePermissions(["messages.compose": false, "chats.read": true, "ui.page": true]),
            entries: [["id": "page", "point": "page", "document": "main", "title": "Page"]]
        ))
        XCTAssertTrue(package.manifest.requestedGrants.contains("messages.compose"))
        let analyzed = expectation(description: "review")
        LoomPluginReview.analyze(package) { review in
            XCTAssertFalse(review.unused.contains("messages.compose"))
            XCTAssertTrue(review.assessment(for: ["messages.compose", "ui.page"]).findings.contains { $0.key == "Write" })
            analyzed.fulfill()
        }
        wait(for: [analyzed], timeout: 10)
    }
}
