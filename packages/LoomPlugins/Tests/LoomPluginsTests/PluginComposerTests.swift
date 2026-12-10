import AppKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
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

final class PluginComposerTests: XCTestCase {
    private typealias JSON = [String: Any]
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

    private func files(grants: [String: Bool]) throws -> [String: Data] {
        let manifest: JSON = [
            "format": 1, "id": pluginID, "name": "Composer Test", "version": "1.0.0", "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": grants.keys.sorted().map { ["id": $0, "required": grants[$0]!, "reason": "Needed for the test"] },
            "extensions": [
                ["id": "page", "point": "page", "document": "main", "title": "Page"],
                ["id": "panel", "point": "floatingPanel", "document": "main", "title": "Panel"]
            ]
        ]
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data(source.utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugin-composer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    private struct Harness {
        let registry: LoomPluginRegistry
        let runtime: LoomPluginRuntime
        let interface: LoomPluginInterface
        let page: LoomPluginPage
        let window: NSWindow
        var surface: LoomPluginSurfaceView { page.view }
        var plugin: LoomView { page.view.pluginView }
        var composer: LoomPluginComposer { page.view.composer! }
    }

    private func harness(consent: Set<String> = ["messages.compose", "chats.read", "ui.page"]) throws -> Harness {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(grants: ["messages.compose": false, "chats.read": true, "ui.page": true]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try registry.install(registry.prepare(package), consent: consent)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { [unowned self] peer in
            !self.hidden.contains(peer.id) && TelegramReadPeerID(peer.id)?.namespace != 3
        })
        runtime.uptime = { [unowned self] in self.now }
        runtime.composerBackend = { [backend] in backend }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 700, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        addTeardownBlock { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, localize: { $0 }, dock: { _, _ in false })
        addTeardownBlock { interface.dismiss() }
        var pushed: LoomPluginPage?
        interface.pushPage = { pushed = $0; return true }
        interface.present(try XCTUnwrap(runtime.contributions(.page).first), context: .page(nil))
        let page = try XCTUnwrap(pushed)
        page.view.frame = NSRect(x: 0, y: 0, width: 700, height: 500)
        window.contentView = page.view
        page.view.layoutSubtreeIfNeeded()
        if let composer = page.view.composer {
            composer.uptime = { [unowned self] in self.now }
            composer.isFrontmost = { true }
        }
        return Harness(registry: registry, runtime: runtime, interface: interface, page: page, window: window)
    }

    private func tap(_ view: LoomView, _ id: String, direct: Bool = true) throws {
        let button = try XCTUnwrap(view.element(id: id))
        view.runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button, directInput: direct)
        view.updateNow()
    }

    private func type(_ h: Harness, _ text: String) {
        h.composer.view.publish("text", .string(text))
        h.composer.view.updateNow()
    }

    private func pressReturn(_ h: Harness) throws {
        let field = try XCTUnwrap(h.composer.view.element(id: "composer-field"))
        h.composer.view.runtime.perform(action: try XCTUnwrap(field.style.onTap), on: field,
                                         arguments: [h.composer.view.runtime.value(of: "text") ?? .null], directInput: true)
    }

    private func composerText(_ h: Harness, _ id: String) -> String? {
        h.composer.view.updateNow()
        return h.composer.view.element(id: id)?.style.text
    }

    func testComposerIsAppDrawnBelowTheClippedPluginView() throws {
        let h = try harness()
        XCTAssertFalse(h.composer.isShown, "no composer until the plugin points it at a chat")
        XCTAssertEqual(h.surface.content.frame, h.surface.bounds)
        try tap(h.plugin, "alice")
        h.surface.layoutSubtreeIfNeeded()
        XCTAssertTrue(h.composer.isShown)
        XCTAssertFalse(h.composer.view.isDescendant(of: h.surface.content), "the composer is not inside the plugin's clipped view")
        XCTAssertTrue(h.composer.view.superview === h.surface)
        XCTAssertEqual(h.composer.view.frame.height, LoomPluginComposer.height)
        XCTAssertLessThanOrEqual(h.composer.view.frame.maxY, h.surface.content.frame.minY)
        XCTAssertEqual(h.surface.content.layer?.masksToBounds, true)
        XCTAssertEqual(composerText(h, "composer-title"), "Alice", "the host draws the target's title")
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
        var event: NSEvent?
        h.runtime.currentEvent = { event }
        func key(_ characters: String, _ flags: NSEvent.ModifierFlags, code: UInt16, window: Int? = nil) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window ?? h.window.windowNumber,
                             context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)
        }
        func composerHasKeyboard() -> Bool {
            guard let field = h.composer.view.firstTextInputResponder(), let responder = h.window.firstResponder else { return false }
            if responder === field { return true }
            if let editor = responder as? NSTextView, let delegate = editor.delegate as AnyObject?, delegate === field { return true }
            return false
        }
        event = key("\r", [], code: 36)
        try tap(h.plugin, "alice")
        XCTAssertEqual(h.composer.target?.id, "peer:0:7", "Return still picks the chat")
        XCTAssertFalse(composerHasKeyboard(), "Return never moves the keyboard into the composer")
        XCTAssertTrue(h.registry.journal(pluginID).contains { $0.operation == "composer.focus" && !$0.allowed })
        for refused in [key("j", [.control, .shift], code: 38), key("j", .command, code: 38), key("k", .control, code: 40),
                        key("j", .control, code: 38, window: h.window.windowNumber + 1), nil] {
            event = refused
            try tap(h.plugin, "alice")
            XCTAssertFalse(composerHasKeyboard())
        }
        event = key("j", .control, code: 38)
        try tap(h.plugin, "alice")
        XCTAssertTrue(composerHasKeyboard(), "the user's Control+J moves the keyboard")
        h.window.makeFirstResponder(nil)
        event = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 10, y: 400), modifierFlags: [], timestamp: 0,
                                   windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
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
        XCTAssertEqual(h.composer.lastRefusal, .labelTooRecent)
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

    func testSendingNeedsTheComposerInFront() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        h.composer.isFrontmost = { false }
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertEqual(h.composer.lastRefusal, .background)
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertTrue(h.runtime.writeJournal.entries(for: pluginID).contains { $0.decision == .denied && $0.errorCode == .confirmationUnavailable })
    }

    func testChatWithoutSendRightsShowsTheReasonAndRefusesToSend() throws {
        let h = try harness()
        try tap(h.plugin, "muted")
        now += 1
        h.composer.view.updateNow()
        XCTAssertTrue(h.composer.isReadOnly)
        XCTAssertEqual(h.composer.view.runtime.value(of: "placeholder"), .string("Sending messages is not allowed in this group."),
                       "the chat's own restriction text is shown")
        XCTAssertEqual(h.composer.view.runtime.value(of: "targetLabel"), .string("Sending messages is not allowed in this group."))
        XCTAssertEqual(h.composer.view.element(id: "composer-field")?.style.disabled, true)
        XCTAssertEqual(h.composer.view.element(id: "composer-send")?.style.disabled, true)
        type(h, "hello")
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertEqual(h.composer.lastRefusal, .cannotSend)
        try tap(h.composer.view, "composer-send")
        XCTAssertTrue(backend.sent.isEmpty)
        XCTAssertTrue(h.runtime.writeJournal.entries(for: pluginID).contains { $0.decision == .denied && $0.errorCode == .permissionDenied })

        try tap(h.plugin, "news")
        h.composer.view.updateNow()
        XCTAssertEqual(h.composer.view.runtime.value(of: "placeholder"), .string("Plugins.Composer.ReadOnly"),
                       "without a reason from the chat the composer says the chat is read-only")
    }

    func testSendRightsAreFollowedWhileTheChatIsOpen() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        backend.change("peer:0:7", LoomPluginComposerPeer(title: "Alice", canSend: false, unreadCount: 0, restriction: "Blocked"))
        h.composer.view.updateNow()
        XCTAssertTrue(h.composer.isReadOnly)
        XCTAssertEqual(h.composer.view.runtime.value(of: "placeholder"), .string("Blocked"))
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertEqual(h.composer.lastRefusal, .cannotSend)
        XCTAssertTrue(backend.sent.isEmpty)

        backend.change("peer:0:7", LoomPluginComposerPeer(title: "Alice", canSend: true, unreadCount: 0))
        h.composer.view.updateNow()
        XCTAssertFalse(h.composer.isReadOnly)
        XCTAssertEqual(h.composer.view.element(id: "composer-field")?.style.disabled, false)
        XCTAssertTrue(h.composer.submit("hello"))
        XCTAssertEqual(backend.sent.map(\.text), ["hello"])
    }

    func testHiddenSecretAndReadOnlyChatsAreRefused() throws {
        let h = try harness()
        try tap(h.plugin, "secret")
        XCTAssertNil(h.composer.target, "secret chats are never a target")
        try tap(h.plugin, "hidden")
        XCTAssertNil(h.composer.target, "hidden chats are never a target")

        try tap(h.plugin, "news")
        now += 1
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertEqual(h.composer.lastRefusal, .cannotSend)

        try tap(h.plugin, "alice")
        now += 1
        hidden.insert("peer:0:7")
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertEqual(h.composer.lastRefusal, .notVisible)
        XCTAssertNil(h.composer.target, "a chat that became hidden is dropped")
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testPrivateSpaceClosesTheComposer() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        h.runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [], isPrivate: true))
        XCTAssertFalse(h.composer.submit("hello"))
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testRateLimitStopsLoopsButNotTyping() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        XCTAssertTrue(h.composer.submit("one"))
        XCTAssertFalse(h.composer.submit("two"))
        XCTAssertEqual(h.composer.lastRefusal, .rateLimited)
        for index in 0..<(LoomPluginComposer.burst - 1) {
            now += LoomPluginComposer.minimumInterval + 0.01
            XCTAssertTrue(h.composer.submit("message \(index)"), "message \(index)")
        }
        now += LoomPluginComposer.minimumInterval + 0.01
        XCTAssertFalse(h.composer.submit("over the burst"))
        XCTAssertEqual(h.composer.lastRefusal, .rateLimited)
        XCTAssertEqual(backend.sent.count, LoomPluginComposer.burst)
        now += LoomPluginComposer.burstWindow
        XCTAssertTrue(h.composer.submit("later"))
        XCTAssertFalse(h.composer.submit(String(repeating: "x", count: LoomPluginComposer.maxLength + 1)))
        XCTAssertEqual(h.composer.lastRefusal, .tooLong)
        XCTAssertFalse(h.composer.submit("   "))
        XCTAssertEqual(h.composer.lastRefusal, .empty)
    }

    func testJournalRecordsDecisionsWithoutText() throws {
        let h = try harness()
        try tap(h.plugin, "alice")
        now += 1
        XCTAssertTrue(h.composer.submit("very secret text"))
        XCTAssertFalse(h.composer.submit("second"))
        let writes = h.runtime.writeJournal.entries(for: pluginID)
        XCTAssertEqual(writes.map(\.decision), [.executed, .rateLimited])
        XCTAssertTrue(writes.allSatisfy { $0.permission.rawValue == "messages.compose" && $0.operation == .sendText })
        let mirrored = h.registry.journal(pluginID)
        XCTAssertTrue(mirrored.contains { $0.permission == "messages.compose" && $0.allowed })
        XCTAssertFalse("\(writes)\(mirrored)".contains("secret text"))
    }

    func testComposeGrantIsRequired() throws {
        let h = try harness(consent: ["chats.read", "ui.page"])
        try tap(h.plugin, "alice")
        XCTAssertNil(h.composer.target)
        XCTAssertTrue(h.registry.journal(pluginID).contains { $0.permission == "messages.compose" && !$0.allowed })
    }

    func testPanelsGetNoComposer() throws {
        let h = try harness()
        let panel = try h.runtime.open(try XCTUnwrap(h.runtime.contributions(.floatingPanel).first), context: .floatingPanel(nil))
        defer { panel.cancel() }
        let view = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 300)))
        try tap(view, "alice")
        XCTAssertNil(panel.composer)
        XCTAssertTrue(backend.sent.isEmpty)
    }

    func testReadMarkingOnlyWhileShownInFront() throws {
        let h = try harness()
        h.composer.isFrontmost = { false }
        try tap(h.plugin, "alice")
        XCTAssertTrue(backend.readMarks.isEmpty, "nothing is marked read while the page is not in front")
        h.composer.isFrontmost = { true }
        now += 2
        h.composer.markReadIfShown()
        XCTAssertEqual(backend.readMarks, ["peer:0:7"])
        h.composer.markReadIfShown()
        XCTAssertEqual(backend.readMarks.count, 1, "read marks are throttled")
        try tap(h.plugin, "bob")
        now += 2
        h.composer.markReadIfShown()
        XCTAssertEqual(backend.readMarks, ["peer:0:7"], "a chat without unread messages is left alone")
    }

    func testOverlaysCannotPaintOrClickOverTheComposer() throws {
        let h = try harness()
        XCTAssertTrue(h.runtime.composerFrames(in: h.window).isEmpty)
        try tap(h.plugin, "alice")
        let frames = h.runtime.composerFrames(in: h.window)
        XCTAssertEqual(frames.count, 1)
        XCTAssertEqual(frames.first?.height, LoomPluginComposer.height)
        let overlay = LoomPluginOverlayView(frame: h.surface.bounds)
        h.surface.addSubview(overlay)
        overlay.exclude(frames.map { overlay.convert($0, from: nil) })
        XCTAssertNotNil(overlay.layer?.mask, "overlays are masked out of the composer")
        XCTAssertEqual(overlay.exclusions.count, 1)
        XCTAssertNil(overlay.hitTest(NSPoint(x: 100, y: 20)), "overlays never take clicks over the composer")
        try tap(h.plugin, "off")
        XCTAssertTrue(h.runtime.composerFrames(in: h.window).isEmpty)
        overlay.exclude([])
        XCTAssertNil(overlay.layer?.mask)
    }

    func testReviewListsComposeAsAWrite() throws {
        let package = try LoomPluginPackage(files: files(grants: ["messages.compose": false, "chats.read": true, "ui.page": true]))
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
