#if canImport(AppKit)
import AppKit
#endif
import Foundation
import ContentDigest
import LoomCompiler
import LoomCompilerXPC
import LoomApp
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins
@_spi(LoomPluginTools) @testable import LoomPluginsCore

private func referenceCRC32(_ bytes: Data) -> UInt32 {
    ~bytes.reduce(UInt32.max) { checksum, byte in
        (0 ..< 8).reduce(checksum ^ UInt32(byte)) { bits, _ in
            (bits >> 1) ^ ((bits & 1) * 0xedb8_8320)
        }
    }
}

final class PluginTests: PluginExampleTestCase {
    private typealias JSON = [String: Any]
    private let peer = LoomPluginPeer(namespace: 0, id: 42)
    private var message: LoomPluginMessage { LoomPluginMessage(peer: peer, namespace: 0, id: 7) }
    private func scratch() throws -> URL { try pluginTestDirectory(prefix: "loom-plugins-test-") }

    private func install(_ package: LoomPluginPackage, into registry: LoomPluginRegistry, grants: Set<String>? = nil) throws {
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: grants ?? plan.added)
    }

    private func pump(_ time: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: time))
    }

    private func multiDocPackage(id: String, name: String, docs: [String: String], grants: [String],
                                 entries: [LoomPluginManifest.Entry]) throws -> LoomPluginPackage {
        let manifest = LoomPluginManifest(
            format: 1, id: id, name: name, version: try LoomPluginVersion("1.0.0"), author: "Author",
            minimumEngineVersion: try LoomPluginVersion("1.0.0"),
            documents: Dictionary(uniqueKeysWithValues: docs.keys.map { ($0, "documents/\($0).loom") }),
            permissions: grants.map { LoomPluginManifest.Permission(id: $0, required: false, reason: "Test.") },
            extensions: entries, assetHashes: nil, bot: nil, updates: nil
        )
        var members: [String: Data] = ["plugin.json": try JSONEncoder().encode(manifest)]
        for (key, body) in docs { members["documents/\(key).loom"] = Data(body.utf8) }
        return try LoomPluginPackage(files: members)
    }

    func testEventReadsDeliverEveryRecordInOrder() throws {
        let source = "import telegram\nstate typing = nil from telegram.events.onTyping(\"peer:2:42\")\n"
            + "state chats = nil from telegram.events.onChatListChange()\nText(\"events\")"
        let package = try LoomPluginPackage(files: files(source: source, grants: ["chats.read"]))
        let backend = EventBackend()
        let runtime = try pluginTestRuntime(package, backend: { backend })
        let session = try runtime.open(.settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 180)))
        func typing(_ activity: String) -> Value {
            TelegramEventRecords.typing(timestamp: 1, peerId: "peer:2:42",
                                        activities: [TelegramEventRecords.typingActivity(peerId: "peer:0:9", activity: activity)])
        }
        func chats(_ peers: [String]) -> Value {
            TelegramEventRecords.chatListChange(timestamp: 1, folder: "root", changeKind: "updated", peerIds: peers)
        }
        func check(_ state: String, _ source: TelegramReadSource, _ records: [Value], line: UInt = #line) throws {
            let emit = try XCTUnwrap(backend.emitters[source], line: line)
            for (index, record) in records.enumerated() {
                emit(record)
                guard case var .record(expected) = record else { return XCTFail("record", line: line) }
                expected["seq"] = .int(index + 1)
                XCTAssertEqual(view.runtime.value(of: state), .record(expected), line: line)
            }
        }
        try check("typing", .eventsOnTyping, [typing("typing"), typing("recording"), typing("recording"), typing("uploading")])
        try check("chats", .eventsOnChatListChange, [chats(["peer:2:42"]), chats(["peer:2:88"]), chats(["peer:2:88"]), chats([])])
        session.cancel()
    }

    func testAChangedListReachesAnAddOnWholeAndOnce() throws {
        let source = "import telegram\nstate contacts = [] from telegram.contacts.list()\nText(\"list\")"
        let package = try LoomPluginPackage(files: files(source: source, grants: ["contacts.read"]))
        let backend = DeferredContactRead()
        var peerChecks = 0
        let runtime = try pluginTestRuntime(package, backend: { backend }, isPeerVisible: { _ in peerChecks += 1; return true })
        let session = try runtime.open(.settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 180)))
        let emit = try XCTUnwrap(backend.reply)
        func list(_ second: String) -> Value {
            .list(["Ada", second, "Cay"].enumerated().map { .record(["id": .string("peer:0:\($0.offset + 1)"), "title": .string($0.element)]) })
        }
        for (count, value) in [list("Bo"), list("Ben")].enumerated() {
            emit(value)
            view.updateNow()
            XCTAssertEqual(view.runtime.value(of: "contacts"), value)
            XCTAssertEqual(peerChecks, 6 * (count + 1))
        }
        session.cancel()
    }

    func testInstalledPackagesPersistOnlySourcesAndQuarantineCorruptOrLegacyBytecode() throws {
        let original = try LoomPluginPackage(files: files())
        let root = try scratch(), store = LoomStore(backend: LoomStoreMemoryBackend()), id = original.manifest.id
        var calls = 0
        let compile: LoomPluginPackage.Compile = { src, ident, modules in
            XCTAssertFalse(Thread.isMainThread); calls += 1
            return try LoomCompiler.compile(src, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: ident)
        }
        let registry = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        try install(original, into: registry)
        XCTAssertEqual(calls, 0)
        let path = root.appendingPathComponent(id + "-" + original.digest + ".package")
        XCTAssertEqual(try LoomPluginArchive.installedFiles(Data(contentsOf: path)), original.files)

        let reloaded = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        XCTAssertThrowsError(try reloaded.package(id))
        XCTAssertTrue(waitFor { reloaded.activeRecords.count == 1 })
        XCTAssertEqual(try reloaded.package(id).document("main"), original.document("main"))
        XCTAssertEqual(calls, 1)

        try reloaded.setEnabled(false, plugin: id)
        let disabled = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        XCTAssertTrue(disabled.activeRecords.isEmpty)
        try disabled.setEnabled(true, plugin: id)
        XCTAssertTrue(waitFor { disabled.activeRecords.count == 1 })
        XCTAssertEqual(calls, 2)

        let markerPkg = try LoomPluginPackage(files: files(source: "state marker = \"source\"\nText(marker)"))
        let root2 = try scratch()
        try install(markerPkg, into: LoomPluginRegistry(root: root2, store: { store }))
        let path2 = root2.appendingPathComponent(id + "-" + markerPkg.digest + ".package")
        let compiled = ["main": Data("tampered bytecode".utf8)]
        struct LegacyPackage: Encodable { let files: [String: Data]; let compiled: [String: Data] }
        try PropertyListEncoder().encode(LegacyPackage(files: markerPkg.files, compiled: compiled)).write(to: path2)
        let indexURL = root2.appendingPathComponent("index.json")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? JSON)
        var records = try XCTUnwrap(index["records"] as? [String: JSON])
        records[id]?["compiledDigest"] = LoomPluginPackage.hash(compiled)
        index["records"] = records
        try JSONSerialization.data(withJSONObject: index).write(to: indexURL)

        let reloaded2 = try LoomPluginRegistry(root: root2, store: { store }, compile: compile)
        let rt2 = LoomPluginRuntime(registry: reloaded2, backend: { nil }, isPeerVisible: { _ in true })
        XCTAssertTrue(waitFor { !rt2.contributions(LoomPluginPoint.settings).isEmpty })
        let item = try XCTUnwrap(rt2.contributions(LoomPluginPoint.settings).first)
        let session = try rt2.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 160)))
        XCTAssertEqual(view.runtime.value(of: "marker"), .string("source"))
        session.cancel()

        try Data([1]).write(to: path2)
        let corrupt = try LoomPluginRegistry(root: root2, store: { store })
        XCTAssertThrowsError(try LoomPluginRuntime(registry: corrupt, backend: { nil }, isPeerVisible: { _ in true }).open(item, context: .settings))
        XCTAssertTrue(waitFor { corrupt.record(id)?.enabled == false })

        try FileManager.default.removeItem(at: indexURL)
        let orphaned = LoomPluginRuntime(registry: try LoomPluginRegistry(root: root2, store: { store }), backend: { nil }, isPeerVisible: { _ in true })
        XCTAssertTrue(orphaned.contributions(LoomPluginPoint.settings).isEmpty)
        XCTAssertThrowsError(try orphaned.open(item, context: .settings))
    }

    func testMessageEntriesRunInTheGameProfileWithoutGrants() throws {
        let game = "import p2d\nimport parts from \"./parts/hud.loom\"\nstate score = 0\nVStack { parts.Title(score: score)\nPhysics(gravity: [0, 400]) { Circle().frame(width: 8, height: 8).body(.dynamic).id(\"ball\") }.frame(width: 120, height: 80)\nButton(\"Kick\") { p2d.push(\"ball\", 0, -200) }.id(\"kick\") }"
        var bubble = try files(source: game, entries: [entry(.message, id: "bubble")])
        bubble["documents/parts/hud.loom"] = Data("component Title(score = 0) { Text(\"Score \\(score)\").id(\"score\") }".utf8)
        let package = try LoomPluginPackage(files: bubble)
        XCTAssertEqual(package.manifest.messageEntry?.id, "bubble")
        XCTAssertEqual(LoomPluginPackage.messageDocuments(package.manifest), ["main"])
        XCTAssertTrue(package.manifest.requestedGrants.isEmpty)
        XCTAssertNil(LoomWidgetProfile.libraries.violation(try XCTUnwrap(package.document("main")), trust: .untrusted))

        let registry = try LoomPluginRegistry(pluginTestRoot: scratch())
        let plan = try registry.prepare(package)
        XCTAssertTrue(plan.added.isEmpty)
        try registry.install(plan, consent: [])
        XCTAssertEqual(registry.record(package.manifest.id)?.grants, [])

        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import telegram\nstate c = [] from telegram.chats.unreadPeerIds(folder: \"root\")\nText(\"\\(count(c ?? []))\")", grants: ["chats.read"], entries: [entry(.message, id: "bubble")])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import store\nButton(\"Save\") { store.set(\"k\", 1) }", grants: ["store"], entries: [entry(.message, id: "bubble")])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: game, entries: [entry(.floatingPanel)])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: game, entries: [entry(.message, id: "one"), entry(.message, id: "two")])))
        XCTAssertTrue(LoomPluginPackage.messageDocuments(try LoomPluginPackage(files: files(source: source, entries: [entry(.message, id: "bubble"), entry(.settings)])).manifest).isEmpty)
    }

    private func deflatedArchive(_ members: [String: Data]) -> Data {
        func fields(_ values: [(Int, Int)]) -> Data {
            Data(values.flatMap { value, bytes in (0 ..< bytes).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } })
        }
        var bodies = Data(), directory = Data()
        for (name, data) in members.sorted(by: { $0.key < $1.key }) {
            let body = fields([(1, 1), (data.count, 2), (~data.count, 2)]) + data
            let entry = fields([(20, 2), (0x0800, 2), (8, 2), (0, 2), (33, 2), (Int(referenceCRC32(data)), 4), (body.count, 4), (data.count, 4), (name.utf8.count, 2), (0, 2)])
            directory += fields([(0x02014b50, 4), (0x0314, 2)]) + entry + fields([(0, 6), (0o100644 << 16, 4), (bodies.count, 4)]) + Data(name.utf8)
            bodies += fields([(0x04034b50, 4)]) + entry + Data(name.utf8) + body
        }
        return bodies + directory + fields([(0x06054b50, 4), (0, 4), (members.count, 2), (members.count, 2), (directory.count, 4), (bodies.count, 4), (0, 2)])
    }

    func testZipStoredAndDeflatedAndRejectsTampering() throws {
        let root = try scratch(), members = try files()
        for (path, data) in members {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        var archives = [try LoomPluginArchive.make(members), deflatedArchive(members)]
        let zip = "/usr/bin/zip"
        for method in ["-0", "-9"] where FileManager.default.isExecutableFile(atPath: zip) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: zip)
            process.arguments = ["-q", "-X", method, "archive-\(method).zip"] + members.keys.sorted()
            process.currentDirectoryURL = root
            try process.run(); process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            archives.append(try Data(contentsOf: root.appendingPathComponent("archive-\(method).zip")))
        }
        for archive in archives {
            XCTAssertEqual(try LoomPluginPackage(archive: archive).files, members)
            XCTAssertThrowsError(try LoomPluginPackage(archive: archive.dropLast()))
            var modified = archive; modified[75] ^= 0x20
            XCTAssertThrowsError(try LoomPluginPackage(archive: modified))
        }
    }

    func testPermissionChecksAtRuntimeAndRuntimeGrantRevocation() throws {
        startPluginTestApplication()
        let program = """
        import plugin
        import telegram
        import store
        state context = [:]
        state grants = [] from plugin.grants()
        state value = nil from telegram.contacts.list()
        state answer = false
        on ask() { answer = await plugin.request("contacts.read") }
        on save() { store.set("key", "value") }
        Text("Contacts")
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["contacts.read", "store"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry, grants: [])
        let mock = ReadBackend()
        let runtime = LoomPluginRuntime(registry: registry, backend: { mock }, isPeerVisible: { _ in true })
        runtime.requestPermission = { _, grant, done in
            XCTAssertEqual(grant, "contacts.read")
            done(true)
        }
        let session = try runtime.open(.settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 180)))
        XCTAssertEqual(mock.reads, [])
        XCTAssertEqual(view.runtime.value(of: "grants"), .list([]))
        XCTAssertTrue(view.dispatch("save"))
        XCTAssertNil(registry.storeSession(package.manifest.id).get("key"))
        XCTAssertTrue(view.dispatch("ask"))
        XCTAssertTrue(waitFor { view.runtime.value(of: "answer") == .bool(true) && view.runtime.value(of: "grants") == .list([.string("contacts.read")]) })
        XCTAssertEqual(view.runtime.trust, .user)
        XCTAssertEqual(mock.reads, [.contactsList])
        XCTAssertTrue(registry.journal(package.manifest.id).contains { !$0.allowed && $0.operation == "telegram.contacts.list" })
        XCTAssertTrue(registry.journal(package.manifest.id).contains { $0.allowed && $0.operation == "telegram.contacts.list" })
        try registry.revoke("contacts.read", plugin: package.manifest.id)
        XCTAssertFalse(session.active)
        XCTAssertEqual(mock.cancels, 1)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["store"])))
    }

    func testPeerContextRequiresAUserGrantedChatOrMessagePermissionAndVisiblePeer() throws {
        let package = try LoomPluginPackage(files: files(grants: ["stats.read", "gifts.read", "chats.read"], entries: [entry(.sidePanel)]))
        let id = package.manifest.id
        let runtime = try pluginTestRuntime(package, consent: ["stats.read", "gifts.read"])
        let context = LoomPluginContext.sidePanel(peer)
        let item = try XCTUnwrap(runtime.contributions(context).first)
        let session = try runtime.open(item, context: context)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 280, height: 180)))
        XCTAssertNil(field(try XCTUnwrap(view.runtime.value(of: "context")), "peerId"))

        var completePrompt: ((Bool) -> Void)?
        runtime.requestPermission = { _, grant, complete in XCTAssertEqual(grant, "chats.read"); completePrompt = complete }
        var granted: Bool?
        runtime.requestGrant(id, grant: "chats.read") { granted = $0 }
        try XCTUnwrap(completePrompt)(false)
        XCTAssertEqual(granted, false)
        XCTAssertNil(field(try XCTUnwrap(view.runtime.value(of: "context")), "peerId"))
        runtime.requestGrant(id, grant: "chats.read") { granted = $0 }
        try XCTUnwrap(completePrompt)(true)
        view.updateNow()
        XCTAssertEqual(granted, true)
        XCTAssertEqual(field(try XCTUnwrap(view.runtime.value(of: "context")), "peerId"), .string(peer.id))

        let hidden = LoomPluginPeer(namespace: 2, id: 71), secret = LoomPluginPeer(namespace: 3, id: 72)
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [hidden.id], isPrivate: false))
        for excluded in [hidden, secret] {
            let excludedContext = LoomPluginContext.sidePanel(excluded)
            XCTAssertTrue(runtime.contributions(excludedContext).isEmpty)
            XCTAssertThrowsError(try runtime.open(item, context: excludedContext))
            session.reinvoke(excludedContext)
            XCTAssertEqual(session.context, context)
        }
        XCTAssertThrowsError(try runtime.open(item, context: .sidePanel(peer, message: LoomPluginMessage(peer: hidden, namespace: 0, id: 7))))
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [peer.id], isPrivate: false))
        XCTAssertFalse(session.active)
    }

    func testEveryExtensionHasTypedContextAndRoutesMatch() throws {
        let extensionEntries = LoomPluginPoint.allCases.map { entry($0, trigger: $0 == .link ? "open" : $0 == .command ? "run" : nil) }
        let package = try LoomPluginPackage(files: files(source: "state context = [:]; state invoked = \"\"\non invoke(input) { invoked = input.point }\nText(invoked)",
                                                         grants: ["messages.read", "chats.read", "calls.read", "stories.read", "ui.page", "ui.modal", "ui.overlay"],
                                                         entries: extensionEntries))
        let runtime = try pluginTestRuntime(package)
        let peerId = try XCTUnwrap(TelegramReadPeerID(peer.id)), msgId = try XCTUnwrap(TelegramReadMessageID(message.id))
        let msgVal = Value.record(["id": .string(message.id), "peerId": .string(peer.id), "text": .string("edited")])
        let scopes: [LoomPluginContext] = [
            .messageMenu(message), .message, .chatMenu(peer), .chatHeader(peer), .chatInputAccessory(peer: peer, prefix: "/"),
            .sidePanel(peer), .floatingPanel(peer), .settings, .tab, .chatListMenu, .emptyChat, .chatListBadge(peer),
            .link(route: "open", payload: "a"), .command(name: "run", arguments: "b", peer: peer), .widget(peer),
            .page(peer, payload: .string("p")), .modal(peer), .overlay(.chat, peer: peer), .newMessage(message),
            .event(.messageEdit, TelegramEvent(kind: .edit, timestamp: 1, peerId: peerId, messageId: msgId, payload: TelegramEventRecords.edit(timestamp: 1, peerId: peer.id, messageId: message.id, message: msgVal, editedAt: 2))),
            .event(.messageDelete, TelegramEvent(kind: .delete, timestamp: 1, peerId: peerId, payload: TelegramEventRecords.delete(timestamp: 1, peerId: peer.id, messageIds: [message.id]))),
            .event(.reaction, TelegramEvent(kind: .reaction, timestamp: 1, peerId: peerId, messageId: msgId, payload: TelegramEventRecords.reaction(timestamp: 1, peerId: peer.id, messageId: message.id, reactions: .list([]), added: .list([.string("👍")])))),
            .event(.readState, TelegramEvent(kind: .readState, timestamp: 1, peerId: peerId, payload: TelegramEventRecords.readState(timestamp: 1, peerId: peer.id, maxIncomingReadId: 7, maxOutgoingReadId: 7, unreadCount: 0))),
            .event(.typing, TelegramEvent(kind: .typing, timestamp: 1, peerId: peerId, payload: TelegramEventRecords.typing(timestamp: 1, peerId: peer.id, activities: []))),
            .event(.chatListChange, TelegramEvent(kind: .chatListChange, timestamp: 1, peerId: peerId, payload: TelegramEventRecords.chatListChange(timestamp: 1, folder: "root", changeKind: "updated", peerIds: [peer.id]))),
            .event(.call, TelegramEvent(kind: .call, timestamp: 1, peerId: peerId, payload: TelegramEventRecords.call(timestamp: 1, peerId: peer.id, callId: "c1", state: "missed", isIncoming: true, isVideo: false))),
            .event(.storyPosted, TelegramEvent(kind: .storyPosted, timestamp: 1, peerId: peerId, payload: TelegramEventRecords.storyPosted(timestamp: 1, peerId: peer.id, storyId: 1, story: .record(["id": .int(1)])))),
            .timer
        ]
        XCTAssertEqual(Set(scopes.map(\.point)), Set(LoomPluginPoint.allCases))
        for context in scopes {
            let item = try XCTUnwrap(runtime.contributions(context).first)
            let session = try runtime.open(item, context: context, gesture: context.point.requiresGesture ? runtime.userGesture(plugin: item.pluginID) : nil)
            XCTAssertEqual(session.context, context)
            if let peer = context.peer {
                XCTAssertEqual(field(context.value({ _ in true }), "peerId"), .string(peer.id))
                XCTAssertNil(field(context.value({ _ in false }), "peerId"))
            }
            if context.point.background {
                var completed = false; session.run { completed = true }; XCTAssertTrue(completed)
            } else {
                let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 280, height: 180)))
                XCTAssertEqual(view.runtime.value(of: "invoked"), .string(context.point.rawValue))
            }
            session.cancel()
        }
        XCTAssertEqual(field(scopes[0].value { _ in true }, "messageId"), .string(message.id))
        XCTAssertNil(field(scopes[0].value { _ in false }, "messageId"))
        XCTAssertEqual(runtime.command("/run with words", peer: peer)?.1, .command(name: "run", arguments: "with words", peer: peer))
        XCTAssertNil(runtime.command("/run@realbot", peer: peer))
        XCTAssertEqual(runtime.link("tg://plugin?id=org.example.tests&route=open&payload=hello%20world")?.1, .link(route: "open", payload: "hello world"))
        XCTAssertEqual(runtime.link("TG://plugin?id=org.example.tests&route=open&payload=hello%20world")?.1, .link(route: "open", payload: "hello world"))
        XCTAssertEqual(runtime.link("tg://PLUGIN?id=org.example.tests&route=open")?.1, .link(route: "open", payload: ""))
        XCTAssertNil(runtime.link("tg://plugin?id=org.example.tests&id=second&route=open"))
        XCTAssertNil(runtime.link("https://plugin?id=org.example.tests&route=open"))
        XCTAssertThrowsError(try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.link).first), context: .link(route: "different", payload: "")))
        runtime.isPeerVisible = { _ in false }
        XCTAssertTrue(runtime.contributions(.chatMenu(peer)).isEmpty && runtime.command("/run", peer: peer) == nil)
        try runtime.registry.setEnabled(false, plugin: package.manifest.id)
        XCTAssertTrue(runtime.contributions(LoomPluginPoint.widget).isEmpty)
    }

    func testNetworkHostLifecycleConsentStorageAndCrashRecovery() throws {
        let netPkg = try LoomPluginPackage(files: files(source: "import network\nstate reply = \"\"\non fetch(url) { try { reply = await network.get(url) } catch e { reply = e } }\nText(reply)", grants: ["network:example.com"]))
        let netRt = try pluginTestRuntime(netPkg, consent: [])
        let netSession = try netRt.open(try XCTUnwrap(netRt.contributions(LoomPluginPoint.settings).first), context: .settings)
        let netView = try XCTUnwrap(netSession.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 220, height: 100)))
        for url in ["https://example.com", "https://sub.example.com", "http://example.com", "https://example.com:444", "https://name@example.com"] {
            XCTAssertTrue(netView.dispatch("fetch", [.string(url)])); pump(0.02)
        }
        XCTAssertFalse(netRt.registry.journal(netPkg.manifest.id).contains(where: \.allowed))
        XCTAssertNil(LoomPluginNetwork.url("https://example.com@other.com"))
        XCTAssertEqual(LoomPluginNetwork.url("https://example.com:443/data")?.host, "example.com")
        XCTAssertFalse(netSession.allows("network:sub.example.com"))

        let root = try scratch(), store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        let old = try LoomPluginPackage(files: files(grants: ["store"]))
        try install(old, into: registry)
        let id = old.manifest.id, storage = registry.storeSession(id)
        storage.prepare {}
        storage.apply([.set("key", .string("retained"))]) { _, _ in XCTFail() }
        let updatePlan = try registry.prepare(LoomPluginPackage(files: files(version: "2.0.0", grants: ["store", "notifications"])))
        XCTAssertEqual(updatePlan.added, ["store", "notifications"])
        try registry.install(updatePlan, consent: ["store"])
        XCTAssertEqual(registry.record(id)?.grants, ["store"])
        XCTAssertEqual(registry.storeSession(id).get("key"), .string("retained"))
        XCTAssertThrowsError(try registry.install(updatePlan, consent: ["notifications"]))
        XCTAssertThrowsError(try registry.prepare(old))
        try registry.setEnabled(false, plugin: id)
        XCTAssertEqual(try LoomPluginRegistry(root: root, store: { store }).record(id)?.enabled, false)
        try registry.remove(id)
        XCTAssertTrue(storage.isRevoked && registry.record(id) == nil)
        XCTAssertThrowsError(try registry.prepare(old))
        XCTAssertTrue(waitFor { (try? registry.prepare(old)) != nil })
        try install(old, into: registry)
        XCTAssertTrue(registry.storeSession(id).get("key") == nil && registry.journal(id).isEmpty)

        try registry.beginExecution(id)
        let warned = try LoomPluginRegistry(root: root, store: { store })
        XCTAssertEqual(warned.record(id)?.enabled, true)
        XCTAssertEqual(warned.record(id)?.notice, LoomPluginRegistry.crashWarning)
        try warned.beginExecution(id)
        let recovered = try LoomPluginRegistry(root: root, store: { store })
        XCTAssertEqual(recovered.record(id)?.enabled, false)
        XCTAssertEqual(recovered.record(id)?.notice, LoomPluginRegistry.crashStop)
        let clean = try LoomPluginRegistry(root: root, store: { store }, previousRunCrashed: false)
        try clean.setEnabled(true, plugin: id); try clean.beginExecution(id)
        XCTAssertEqual(try LoomPluginRegistry(root: root, store: { store }, previousRunCrashed: false).record(id)?.enabled, true)
        try clean.beginExecution(id); clean.endExecution(id)
        XCTAssertEqual(try LoomPluginRegistry(root: root, store: { store }).record(id)?.enabled, true)

        var legacyRecord = try XCTUnwrap(clean.record(id))
        legacyRecord.enabled = false; legacyRecord.notice = LoomPluginRegistry.legacyStopNotice
        let restoredLegacy = LoomPluginRegistry.recoverAfterLaunch([id: legacyRecord], crashed: [])[id]
        XCTAssertTrue(restoredLegacy?.enabled == true && restoredLegacy?.notice == nil)
        legacyRecord.notice = nil
        XCTAssertEqual(LoomPluginRegistry.recoverAfterLaunch([id: legacyRecord], crashed: [])[id]?.enabled, false)
    }

    func testTimerNewMessageAndSuspension() throws {
        let program = "import store\nstate context = [:]\non invoke(input) { emit(\"invoked\", input.point, input.messageId ?? \"tick\"); store.set(input.point, input.messageId ?? \"tick\") }\nText(\"Background\")"
        let package = try LoomPluginPackage(files: files(source: program, grants: ["store", "messages.read"], entries: [entry(.timer), entry(.newMessage)]))
        let runtime = try pluginTestRuntime(package)
        let timer = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first)
        runtime.setBackgroundSuspended(true)
        runtime.runBackground(timer, context: .timer)
        runtime.dispatchEvent(TelegramEvent(kind: .newMessage, timestamp: 1, peerId: TelegramReadPeerID(message.peer.id), messageId: TelegramReadMessageID(message.id), payload: TelegramEventRecords.newMessage(timestamp: 1, peerId: message.peer.id, messageId: message.id, message: .null)))
        XCTAssertNil(runtime.registry.storeSession(package.manifest.id).get("timer"))
        runtime.setBackgroundSuspended(false)
        runtime.confirmLocalWrite = { _, _, _ in XCTFail() }
        let timerSession = try runtime.open(timer, context: .timer)
        timerSession.run {}
        XCTAssertEqual(timerSession.recentEvents.first(where: { $0.name == "invoked" })?.args, [.string("timer"), .string("tick")])
        let messageSession = try runtime.open(try XCTUnwrap(runtime.contributions(.newMessage(message)).first), context: .newMessage(message))
        messageSession.run {}
        XCTAssertEqual(messageSession.recentEvents.first(where: { $0.name == "invoked" })?.args, [.string("newMessage"), .string(message.id)])
        XCTAssertNil(runtime.registry.storeSession(package.manifest.id).get("timer"))
        runtime.setAvailable(false)
        XCTAssertThrowsError(try runtime.open(timer, context: .timer))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "state context = [:]\non invoke(input) { after(0.05) {} }\nText(\"bg\")", entries: [entry(.timer)])))
    }

    func testBackgroundHandlerReceivesAsynchronousReadAndSkipsOversized() throws {
        let asyncProgram = "import telegram\nimport store\nstate contacts = nil from telegram.contacts.list()\non invoke(input) {}\non change(slot) { if slot == \"contacts\" && contacts != nil { emit(\"count\", contacts.count) } }\nText(\"BG\")"
        let deferred = DeferredContactRead()
        let rt1 = try pluginTestRuntime(LoomPluginPackage(files: files(source: asyncProgram, grants: ["contacts.read", "store"], entries: [entry(.timer)])), backend: { deferred })
        let bgSession = try rt1.open(try XCTUnwrap(rt1.contributions(LoomPluginPoint.timer).first), context: .timer)
        var finished = false
        bgSession.run { finished = true }
        XCTAssertFalse(finished)
        deferred.reply?(.list([.string("Ada")])); pump()
        XCTAssertTrue(finished)
        XCTAssertEqual(bgSession.recentEvents.first(where: { $0.name == "count" })?.args, [.int(1)])

        let capPkg = try LoomPluginPackage(files: files(source: "import telegram\nstate contacts = [] from telegram.contacts.list()\nText(\"Limited\")", grants: ["contacts.read"]))
        let mock = ReadBackend()
        mock.reply = .string(String(repeating: "x", count: LoomPluginLimits.telegramResponseBytes + 1))
        let rt2 = try pluginTestRuntime(capPkg, backend: { mock })
        let item = try XCTUnwrap(rt2.contributions(LoomPluginPoint.settings).first)
        let first = try rt2.open(item, context: .settings)
        let sibling = try rt2.open(item, context: .settings)
        XCTAssertNotNil(first.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 200, height: 100)))
        pump()
        XCTAssertEqual(rt2.registry.record(capPkg.manifest.id)?.enabled, true)
        XCTAssertTrue(rt2.registry.record(capPkg.manifest.id)?.notice?.contains("fewer items") == true)
        XCTAssertTrue(sibling.active)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "Media(\"privateControl\")")))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: Array(repeating: "Text(\"item\")", count: LoomPluginBudget.initial.nodes + 1).joined(separator: "\n"))))
    }

    func testPanelsCanDockUndockAndRestorePlacement() throws {
        let root = try scratch()
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: files(entries: [entry(.floatingPanel)])))
        let input = LoomPluginContext.floatingPanel(peer)
        let item = try XCTUnwrap(runtime.contributions(input).first)
        let window = pluginTestWindow(CGRect(x: 30, y: 30, width: 820, height: 580))
        let placement = root.appendingPathComponent("panels.json")
        let slot = LoomPlatformView(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        let dock: LoomPluginPanels.Dock = { content, _ in
            slot.subviews.forEach { $0.removeFromSuperview() }
            if let content { content.frame = slot.bounds; slot.addSubview(content) }
            return true
        }
        let panels = LoomPluginPanels(parent: window, persistence: placement, theme: { .light }, dock: dock), windows = PluginMemoryWindows()
        panels.makeWindow = windows.make
        let first = try panels.open(item, session: runtime.open(item, context: input))
        let firstWindow = try XCTUnwrap(windows.all.last)
        let second = try panels.open(item, session: runtime.open(item, context: input))
        XCTAssertEqual(windows.all.filter { $0.owner === window }.count, 2)
        XCTAssertTrue(panels.setDocked(first, true) && slot.subviews.count == 1)
        XCTAssertTrue(panels.setDocked(second, true) && firstWindow.owner === window)
        XCTAssertTrue(panels.setDocked(second, false) && slot.subviews.isEmpty)
        panels.close(second)
        let key = item.pluginID + ":" + item.entryID
        let saved = try XCTUnwrap(LoomPluginPanels.preparePlacements(at: placement)[key])
        panels.close(first)
        let restoredPanels = LoomPluginPanels(parent: window, persistence: placement, theme: { .dark }, dock: dock)
        restoredPanels.makeWindow = windows.make
        let restored = try restoredPanels.open(item, session: runtime.open(item, context: input))
        XCTAssertEqual(try LoomPluginPanels.preparePlacements(at: placement)[key], saved)
        restoredPanels.close(restored)
    }

    func testFloatingPanelWindowConfigurationAndManagementState() throws {
        let apiProgram = "import plugin\nstate window = [:] from plugin.windowState()\nButton(\"Resize\") { plugin.resizeWindow(800, 500) }"
        XCTAssertNoThrow(try LoomPluginPackage(files: files(source: apiProgram, entries: [entry(.floatingPanel)])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: apiProgram, entries: [entry(.settings)])))
        var panel = entry(.floatingPanel)
        panel["window"] = ["width": 600, "height": 420, "minWidth": 300, "minHeight": 240,
                           "maxWidth": 900, "maxHeight": 700, "resizable": true]
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: files(entries: [panel])))
        let item = try XCTUnwrap(runtime.contributions(.floatingPanel).first)
        let session = try runtime.open(item, context: .floatingPanel(peer))
        let parent = pluginTestWindow(CGRect(x: 0, y: 0, width: 1200, height: 900))
        let panels = LoomPluginPanels(parent: parent, persistence: try scratch().appendingPathComponent("panels.json"), theme: { .light }, dock: { _, _ in false })
        let windows = PluginMemoryWindows()
        panels.makeWindow = windows.make
        _ = try panels.open(item, session: session)
        func state(_ name: String) -> Value? {
            guard case let .record(fields) = panels.windowState(for: session) else { return nil }
            return fields[name]
        }
        let window = try XCTUnwrap(windows.all.last)
        XCTAssertEqual(window.frame.size, CGSize(width: 600, height: 420))
        XCTAssertEqual(window.minimumContentSize, CGSize(width: 300, height: 220))
        XCTAssertEqual(window.maximumContentSize, CGSize(width: 900, height: 680))
        XCTAssertEqual(state("width")?.asDouble ?? 0, 600, accuracy: 0.1)
        panels.windowAction(for: session, action: "resizeWindow", arguments: [.double(800), .double(500)])
        XCTAssertEqual(window.frame.size, CGSize(width: 800, height: 500))
        panels.windowAction(for: session, action: "maximizeWindow", arguments: [])
        XCTAssertTrue(state("maximized")?.isTruthy == true)
        XCTAssertEqual(window.frame.size, CGSize(width: 900, height: 700))
        panels.windowAction(for: session, action: "restoreWindow", arguments: [])
        XCTAssertEqual(state("maximized")?.isTruthy, false)
        XCTAssertEqual(window.frame.size, CGSize(width: 800, height: 500))
        panels.windowAction(for: session, action: "minimizeWindow", arguments: [])
        XCTAssertTrue(state("minimized")?.isTruthy == true)
        panels.windowAction(for: session, action: "restoreWindow", arguments: [])
        XCTAssertTrue(window.isVisible)
        panels.windowAction(for: session, action: "closeWindow", arguments: [])
        XCTAssertTrue(window.closed)
        XCTAssertFalse(session.active)
        _ = try panels.open(item, session: runtime.open(item, context: .floatingPanel(peer)))
        XCTAssertEqual(windows.all.last?.frame.size, CGSize(width: 800, height: 500))
        let fixed = LoomPluginManifest.Entry.WindowConfiguration(width: 600, height: 420, minWidth: 300, minHeight: 240, resizable: false)
        let fitted = LoomPluginPanelPlacement.fit(window.frame, within: parent.frame, configuration: fixed)
        XCTAssertEqual(fitted.size, CGSize(width: 300, height: 240))
    }

    func testWriteRequiresAppRenderedConfirmationSheetAndCannotAutoConfirm() throws {
        startPluginTestApplication()
        let program = """
        import telegram
        state context = [:]; state status = ""; state errCode = ""; state undoToken = ""
        on sendNow() { try { let r = await telegram.write.sendText("peer:0:42", "Exact preview body"); status = r.status; undoToken = r.undoToken ?? "" } catch err { errCode = err.code } }
        Text(status)
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["messages.read"])))
        let package = try LoomPluginPackage(files: files(source: program, grants: ["messages.write"]))
        let reads = TelegramReadMockBackend(), writes = PluginTestWrites()
        let runtime = try pluginTestRuntime(package, consent: [], backend: { reads }, writeBackend: { writes })
        let interface = try pluginTestInterface(runtime, directoryPrefix: "loom-plugin-write-", dock: { _, _ in true }).interface
        interface.openPluginTestModals()

        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 260, height: 140)))
        XCTAssertTrue(view.dispatch("sendNow")); pump()
        XCTAssertEqual(view.runtime.value(of: "errCode"), .string("ERR_PERMISSION_DENIED"))
        XCTAssertTrue(writes.executed.isEmpty)

        try runtime.registry.allow("messages.write", plugin: package.manifest.id, digest: package.digest)
        func confirmSheet() -> (any LoomPageView)? { pluginTestModals().first { $0.onEmit != nil && $0.runtime.value(of: "heading")?.asString == "Send Message" } }
        XCTAssertTrue(view.dispatch("sendNow"))
        XCTAssertTrue(waitFor { confirmSheet() != nil })
        let firstSheet = try XCTUnwrap(confirmSheet())
        XCTAssertEqual(firstSheet.runtime.trust, .app)
        XCTAssertEqual(firstSheet.runtime.value(of: "preview"), .string("Exact preview body"))
        XCTAssertEqual(firstSheet.runtime.value(of: "permission"), .string("messages.write"))
        firstSheet.onEmit?("cancel", [])
        XCTAssertTrue(waitFor { view.runtime.value(of: "status") == .string("cancelled") })
        XCTAssertTrue(writes.executed.isEmpty)

        let runtime2 = LoomPluginRuntime(registry: runtime.registry, backend: { reads }, writeBackend: { writes }, isPeerVisible: { _ in true })
        let session2 = try runtime2.open(item, context: .settings)
        let view2 = try XCTUnwrap(session2.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 260, height: 140)))
        XCTAssertTrue(view2.dispatch("sendNow")); pump()
        XCTAssertEqual(view2.runtime.value(of: "errCode"), .string("ERR_CONFIRMATION_UNAVAILABLE"))

        runtime2.confirmWrite = { proposal, authority, completion in completion(proposal.approve(hostAuthority: authority)) }
        XCTAssertTrue(view2.dispatch("sendNow"))
        XCTAssertTrue(waitFor { view2.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(writes.executed.count, 1)
        XCTAssertEqual(writes.executed.last?.values, ["peer:0:42", "Exact preview body"])
        XCTAssertNotEqual(view2.runtime.value(of: "undoToken"), .string(""))
        XCTAssertTrue(runtime.registry.journal(package.manifest.id).contains { $0.allowed && $0.operation == "telegram.write.sendText" })

        let interface2 = try pluginTestInterface(runtime2, directoryPrefix: "loom-plugin-write-", dock: { _, _ in true }).interface
        interface2.openPluginTestModals()
        XCTAssertTrue(view2.dispatch("sendNow"))
        XCTAssertTrue(waitFor { confirmSheet() != nil })
        let approveSheet = try XCTUnwrap(confirmSheet())
        approveSheet.onEmit?("confirm", []); pump()
        XCTAssertNotNil(confirmSheet())
        XCTAssertEqual(writes.executed.count, 1)
        approveSheet.onEmit?("cancel", [])
        XCTAssertTrue(waitFor { view2.runtime.value(of: "status") == .string("cancelled") })
        session.cancel(); session2.cancel()
    }

    func testBackgroundEventPointsFilterAndHideHiddenPeers() throws {
        let program = "import plugin\nstate context = [:]\non invoke(input) { let s = await plugin.notify(input.point + \":\" + input.event.kind) }\nText(\"BG\")"
        var mentionEntry = entry(.newMessage, id: "mentions")
        mentionEntry["filter"] = "mentions"
        let package = try LoomPluginPackage(files: files(source: program, grants: ["notifications", "messages.read"], entries: [mentionEntry, entry(.reaction, id: "reactions")]))
        let hidden = LoomPluginPeer(namespace: 0, id: 999)
        let runtime = try pluginTestRuntime(package, isPeerVisible: { $0 != hidden })
        var seconds = 100.0
        runtime.nowProvider = { Date(timeIntervalSince1970: seconds) }
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }

        func msgEvent(ts: Int, peer target: LoomPluginPeer, msgID: String, text: String, mention: Bool) -> TelegramEvent {
            let msg = Value.record(["id": .string(msgID), "peerId": .string(target.id), "text": .string(text)])
            return TelegramEvent(kind: .newMessage, timestamp: ts, peerId: TelegramReadPeerID(target.id), messageId: TelegramReadMessageID(msgID),
                                 payload: TelegramEventRecords.newMessage(timestamp: ts, peerId: target.id, messageId: msgID, message: msg, isMention: mention),
                                 metadata: TelegramEventMetadata(isIncoming: true, isMention: mention, text: text))
        }
        runtime.dispatchEvent(msgEvent(ts: 100, peer: hidden, msgID: "message:0:999:0:1", text: "@me secret", mention: true))
        runtime.dispatchEvent(msgEvent(ts: 101, peer: peer, msgID: message.id, text: "plain", mention: false))
        XCTAssertTrue(notices.isEmpty)
        runtime.dispatchEvent(msgEvent(ts: 102, peer: peer, msgID: message.id, text: "@me ping", mention: true))
        XCTAssertTrue(waitFor { notices == ["newMessage:newMessage"] })
        pump()
        seconds += 31
        runtime.dispatchEvent(TelegramEvent(kind: .reaction, timestamp: 103, peerId: TelegramReadPeerID(peer.id), messageId: TelegramReadMessageID(message.id),
                                            payload: TelegramEventRecords.reaction(timestamp: 103, peerId: peer.id, messageId: message.id, reactions: .list([]), added: .list([.string("🔥")]))))
        XCTAssertTrue(waitFor { notices == ["newMessage:newMessage", "reaction:reaction"] })
    }

    func testSharedHubDeduplicatesLiveSubscriptionsAcrossPlugins() throws {
        startPluginTestApplication()
        let program = "import telegram\nstate contacts = [] from telegram.contacts.list()\nText(\"\\(contacts.count)\")"
        let registry = try LoomPluginRegistry(pluginTestRoot: scratch())
        for id in ["org.example.one", "org.example.two"] {
            try install(LoomPluginPackage(files: files(id: id, source: program, grants: ["contacts.read"])), into: registry)
        }
        let mock = ReadBackend()
        mock.reply = .list([.record(["id": .string("peer:0:42"), "title": .string("Ada")])])
        let runtime = LoomPluginRuntime(registry: registry, backend: { mock }, isPeerVisible: { _ in true })
        let items = runtime.contributions(LoomPluginPoint.settings)
        XCTAssertEqual(items.count, 2)
        let s1 = try runtime.open(items[0], context: .settings)
        let s2 = try runtime.open(items[1], context: .settings)
        let v1 = try XCTUnwrap(s1.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 200, height: 100)))
        let v2 = try XCTUnwrap(s2.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 200, height: 100)))
        XCTAssertEqual(mock.reads.count, 1)
        XCTAssertEqual(v1.runtime.value(of: "contacts")?.asList?.count, 1)
        XCTAssertEqual(v2.runtime.value(of: "contacts")?.asList?.count, 1)
        s1.cancel(); XCTAssertEqual(mock.cancels, 0)
        s2.cancel(); XCTAssertEqual(mock.cancels, 1)
    }

    func testPluginConfirmActionAttributionAndBackgroundRejection() throws {
        let program = """
        import plugin
        state context = [:]
        state confirmed = "idle"
        on act() { try { confirmed = (await plugin.confirm("Mark read", "Mark 3?", "Mark Read", false)) ? "yes" : "no" } catch err { confirmed = "err:" + err } }
        on invoke(input) { if input.point == "timer" { try { confirmed = (await plugin.confirm("Bad", "BG")) ? "yes" : "no" } catch err { confirmed = "err:" + err } } }
        Text(confirmed)
        """
        let (runtime, session, view) = try settingsFixture(program, grants: [], points: [.settings, .timer])
        var seen: [(String, String, String)] = []
        var replyValue = true
        runtime.confirmAction = { record, title, _, button, _, done in seen.append((record.manifest.name, title, button)); done(replyValue) }
        XCTAssertTrue(view.dispatch("act"))
        XCTAssertTrue(waitFor { view.runtime.value(of: "confirmed") == .string("yes") })
        XCTAssertEqual(seen.first?.0, "Example")
        XCTAssertEqual(seen.first?.1, "Mark read")
        XCTAssertEqual(seen.first?.2, "Mark Read")
        replyValue = false
        XCTAssertTrue(view.dispatch("act"))
        XCTAssertTrue(waitFor { view.runtime.value(of: "confirmed") == .string("no") })
        session.cancel()

        let bgSession = try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first), context: .timer)
        var done = false
        bgSession.run { done = true }
        XCTAssertTrue(waitFor { done })
        XCTAssertEqual(seen.count, 2)
    }

    func testDynamicChatListBadgePerPeerAndPrivacyEnforcement() throws {
        let program = "import plugin\nstate context = [:]\non mark(peerId, label) { plugin.setBadge(peerId, label) }\nText(\"Badge\")"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["chats.read"], entries: [entry(.settings)])))
        let hiddenPeer = LoomPluginPeer(namespace: 0, id: 99)
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: files(source: program, grants: ["chats.read"], entries: [entry(.chatListBadge), entry(.sidePanel)])), isPeerVisible: { $0 != hiddenPeer })
        var allow: ((Bool) -> Void)?
        runtime.confirmLocalWrite = { _, _, complete in allow = complete }
        let session = try runtime.open(try XCTUnwrap(runtime.contributions(.sidePanel(peer)).first), context: .sidePanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 100)))
        XCTAssertEqual(runtime.badgeTitle(for: peer), "Example")
        XCTAssertTrue(view.dispatch("mark", [.string(peer.id), .string("3 unread")]))
        XCTAssertTrue(waitFor { allow != nil })
        XCTAssertEqual(runtime.badgeTitle(for: peer), "Example")
        allow?(true); allow = nil
        XCTAssertEqual(runtime.badgeTitle(for: peer), "3 unread")
        XCTAssertNil(runtime.badgeTitle(for: LoomPluginPeer(namespace: 0, id: 43)))
        XCTAssertTrue(view.dispatch("mark", [.string(hiddenPeer.id), .string("secret")]))
        pump()
        XCTAssertNil(allow)
        XCTAssertNil(runtime.badgeTitle(for: hiddenPeer))
        XCTAssertTrue(view.dispatch("mark", [.string(peer.id), .string("")]))
        XCTAssertTrue(waitFor { allow != nil })
        allow?(true)
        XCTAssertNil(runtime.badgeTitle(for: peer))
        session.cancel()
    }

    func testPluginLocalizationPluralRulesAndThemePreservation() throws {
        var members = try files(source: "state n = 2\nVStack { Text(l10n(\"Title\")).id(\"title\"); Text(l10nPlural(\"Items\", n)).id(\"plural\") }", entries: [entry(.floatingPanel)])
        members["l10n/en.json"] = Data(#"{"Title":"Reading List","Items_one":"%d item","Items_other":"%d items"}"#.utf8)
        members["l10n/ru.json"] = Data(#"{"Title":"Список чтения","Items_one":"%d запись","Items_few":"%d записи","Items_many":"%d записей","Items_other":"%d записей"}"#.utf8)
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: members), consent: [])
        let item = try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first)
        let session = try runtime.open(item, context: .floatingPanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "ru"), frame: CGRect(x: 0, y: 0, width: 280, height: 140)))
        XCTAssertEqual(view.element(withId: "title")?.style.text, "Список чтения")
        XCTAssertEqual(view.element(withId: "plural")?.style.text, "2 записи")
        view.publish("n", .int(5)); view.updateNow()
        XCTAssertEqual(view.element(withId: "plural")?.style.text, "5 записей")
        view.update(theme: session.uiContext(theme: .dark)); view.updateNow()
        XCTAssertEqual(view.element(withId: "title")?.style.text, "Список чтения")
        XCTAssertEqual(view.element(withId: "plural")?.style.text, "5 записей")
        session.cancel()

        runtime.appLocale = { Locale(identifier: "ru") }
        let panel = try runtime.open(item, context: .floatingPanel(peer))
        let followed = try XCTUnwrap(panel.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 280, height: 140)))
        XCTAssertEqual(followed.element(withId: "title")?.style.text, "Список чтения")
        panel.cancel()
    }

    func testPluginTextsFollowTheLanguageOfTheUser() throws {
        var members = try files(source: "state n = 2\nText(l10nPlural(\"Files\", n)).id(\"files\")", entries: [entry(.floatingPanel)])
        members["l10n/en.json"] = Data(#"{"Files_one":"%1$d file","Files_other":"%1$d files"}"#.utf8)
        members["l10n/pl.json"] = Data(#"{"Files_one":"%1$d plik","Files_few":"%1$d pliki","Files_many":"%1$d plików"}"#.utf8)
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: members), consent: [])
        let item = try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first)
        for (language, two, twentyOne) in [("pl_PL", "2 pliki", "21 plików"), ("ru", "2 files", "21 files")] {
            let session = try runtime.open(item, context: .floatingPanel(peer))
            let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: language), frame: CGRect(x: 0, y: 0, width: 280, height: 140)))
            XCTAssertEqual(view.element(withId: "files")?.style.text, two)
            view.publish("n", .int(21)); view.updateNow()
            XCTAssertEqual(view.element(withId: "files")?.style.text, twentyOne)
            view.publish("n", .int(.min)); view.updateNow()
            XCTAssertEqual(view.element(withId: "files")?.style.text.hasPrefix("\(Int.min) "), true)
            session.cancel()
        }
    }

    func testNavigationAndClipboardBrokersAndSecurity() throws {
        let program = """
        import plugin
        state context = [:]
        state openedChat = false; state openedHidden = true; state openedSecret = true
        state openedHttps = false; state openedLocal = true; state openedLoop = true; state rawURL = ""
        on navVisible { openedChat = await plugin.openChat("peer:0:42", "message:0:42:0:7") }
        on navHidden { openedHidden = await plugin.openChat("peer:0:99") }
        on navSecret { openedSecret = await plugin.openChat("peer:3:1") }
        on urlHttps { openedHttps = await plugin.openURL("https://core.telegram.org/loom") }
        on urlLocal { openedLocal = await plugin.openURL("https://localhost/secret") }
        on urlLoop { openedLoop = await plugin.openURL("tg://plugin?id=org.example.demo&route=open") }
        on selectedURL(url) { rawURL = url }
        on openSelected { openedHttps = await plugin.openURL(rawURL) }
        on copy(s) { plugin.copyText(s) }
        on timeCopy { after(0.01) { plugin.copyText("timer") } }
        VStack {
            Button("Copy") { plugin.copyText("hello") }.id("copy")
            Button("Deferred") { after(0.01) { plugin.copyText("deferred") } }.id("deferred")
            Button("Resume") { let _ = await plugin.openChat("peer:0:42"); plugin.copyText("resumed") }.id("resume")
        }
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: [], entries: [entry(.floatingPanel)])))
        let package = try LoomPluginPackage(files: files(source: program, grants: ["messages.read", "links:core.telegram.org", "links:example.com", "links:telegram", "clipboard"], entries: [entry(.floatingPanel)]))
        let hidden = LoomPluginPeer(namespace: 0, id: 99)
        let runtime = try pluginTestRuntime(package, isPeerVisible: { $0 != hidden })
        var navigated: [(LoomPluginPeer, LoomPluginMessage?)] = []
        runtime.openChatAction = { navigated.append(($0, $1)); return true }
        var promptedURLs: [URL] = [], openedURLs: [URL] = [], approveURL: ((Bool) -> Void)?
        runtime.openURLAction = { _, url, done in promptedURLs.append(url); approveURL = done }
        runtime.openApprovedURL = { url, call in openedURLs.append(url); call.reply(.bool(true)) }
        var copied: [String] = []
        runtime.copyTextAction = { copied.append($0); return true }

        let session = try runtime.open(try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first), context: .floatingPanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        for h in ["navVisible", "navHidden", "navSecret", "urlHttps"] { XCTAssertTrue(view.dispatch(h)) }
        XCTAssertTrue(waitFor { approveURL != nil })
        XCTAssertTrue(openedURLs.isEmpty)
        approveURL?(true); approveURL = nil
        XCTAssertTrue(view.dispatch("urlLocal") && view.dispatch("urlLoop"))
        pump(); view.updateNow()

        XCTAssertEqual(view.runtime.value(of: "openedChat"), .bool(true))
        XCTAssertEqual(navigated.count, 1)
        XCTAssertEqual(navigated.first?.0, peer)
        XCTAssertEqual(navigated.first?.1?.id, "message:0:42:0:7")
        XCTAssertEqual(view.runtime.value(of: "openedHidden"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "openedSecret"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "openedHttps"), .bool(true))
        XCTAssertEqual(promptedURLs.map(\.absoluteString), ["https://core.telegram.org/loom"])
        XCTAssertEqual(view.runtime.value(of: "openedLocal"), .bool(false))
        XCTAssertEqual(view.runtime.value(of: "openedLoop"), .bool(false))

        XCTAssertTrue(view.dispatch("copy", [.string("scripted")]) && view.dispatch("timeCopy"))
        let button = try XCTUnwrap(view.element(withId: "copy"))
        XCTAssertTrue(view.automationTap(button))
        for id in ["deferred", "resume"] {
            let el = try XCTUnwrap(view.element(withId: id))
            view.runtime.perform(action: try XCTUnwrap(el.style.onTap), on: el, directInput: true)
        }
        pump()
        XCTAssertTrue(copied.isEmpty)
        let action = try XCTUnwrap(button.style.onTap)
        view.runtime.perform(action: action, on: button, directInput: true)
        view.runtime.perform(action: action, on: button, directInput: true)
        XCTAssertEqual(copied, ["hello"])

        for deniedURL in ["https://other.example.com/denied", "tg://join?invite=abc"] {
            XCTAssertTrue(view.dispatch("selectedURL", [.string(deniedURL)]) && view.dispatch("openSelected"))
            pump()
            XCTAssertNil(approveURL)
        }
        runtime.telegramLinkAllowed = { !$0.absoluteString.contains("proxy") }
        XCTAssertTrue(view.dispatch("selectedURL", [.string("tg://proxy?server=a.example&port=443&secret=00")]) && view.dispatch("openSelected"))
        pump()
        XCTAssertNil(approveURL)
        XCTAssertTrue(view.dispatch("selectedURL", [.string("https://t.me/durov")]) && view.dispatch("openSelected"))
        XCTAssertTrue(waitFor { approveURL != nil })
        approveURL?(true); approveURL = nil; pump()
        XCTAssertTrue(view.dispatch("selectedURL", [.string("http://example.com/late")]) && view.dispatch("openSelected"))
        XCTAssertTrue(waitFor { approveURL != nil })
        session.cancel()
        approveURL?(true)
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["https://core.telegram.org/loom", "https://t.me/durov"])
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import plugin\nText(plugin.readClipboard())")))
    }

    func testOpenPanelPayloadWidgetSizeAndReinvoke() throws {
        let widgetDoc = """
        import plugin
        state context = [:]
        on drill { plugin.openPanel("panel", ["itemId": "r-1", "filter": "due"]) }
        on drillHidden { plugin.openPanel("panel", ["peerId": "peer:0:99"]) }
        on drillHuge { plugin.openPanel("panel", ["blob": "\(String(repeating: "x", count: 5000))"]) }
        Text(context.widgetSize ?? "")
        """
        let panelDoc = """
        state context = [:]
        state seen = ""
        on invoke(input) {
            seen = input.payload != nil ? (input.payload.itemId ?? "none") : "empty"
        }
        Text(seen).id("seen")
        """
        var badEntry = entry(.floatingPanel)
        badEntry["size"] = "compact"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: panelDoc, entries: [badEntry])))

        let package = try multiDocPackage(
            id: "org.example.payload", name: "Payload Demo",
            docs: ["widget": widgetDoc, "panel": panelDoc], grants: ["messages.read"],
            entries: [.init(id: "widget", point: .widget, document: "widget", title: "Widget", size: .compact),
                      .init(id: "panel", point: .floatingPanel, document: "panel", title: "Panel")]
        )
        let hidden = LoomPluginPeer(namespace: 0, id: 99)
        let runtime = try pluginTestRuntime(package, isPeerVisible: { $0 != hidden })
        var openedPanels: [(LoomPluginContribution, LoomPluginContext)] = []
        runtime.showPanel = { item, ctx in openedPanels.append((item, ctx)) }

        let widgetItem = try XCTUnwrap(runtime.contributions(.widget(peer, size: .compact)).first)
        XCTAssertEqual(widgetItem.widgetSize, .compact)
        let widgetSession = try runtime.open(widgetItem, context: .widget(peer, size: .compact))
        let widgetView = try XCTUnwrap(widgetSession.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 290, height: 156)))
        XCTAssertEqual(field(widgetView.runtime.value(of: "context") ?? .null, "widgetSize"), .string("compact"))
        for handler in ["drill", "drillHidden", "drillHuge"] { XCTAssertTrue(widgetView.dispatch(handler)) }
        pump()
        XCTAssertEqual(openedPanels.count, 1)

        let panelSession = try runtime.open(openedPanels[0].0, context: openedPanels[0].1)
        let panelView = try XCTUnwrap(panelSession.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 320, height: 240)))
        XCTAssertEqual(panelView.runtime.value(of: "seen"), .string("r-1"))
        panelSession.reinvoke(.floatingPanel(peer, payload: .record(["itemId": .string("r-2")])))
        XCTAssertEqual(panelView.runtime.value(of: "seen"), .string("r-2"))
        panelSession.cancel()
        widgetSession.cancel()
    }

    func testChatInputAccessoryPointAnd64ElementBudget() throws {
        startPluginTestApplication()
        let okProgram = "state context = [:]\nHStack { Text(context.inputPrefix ?? \"\").id(\"prefix\") }"
        let heavyProgram = "state items = range(70)\nHStack { for i in items key i { Text(\"\\(i)\") } }"
        let registry = try LoomPluginRegistry(pluginTestRoot: scratch())
        try install(LoomPluginPackage(files: files(id: "org.example.acc-ok", source: okProgram, grants: ["chats.read"], entries: [entry(.chatInputAccessory)])), into: registry)
        try install(LoomPluginPackage(files: files(id: "org.example.acc-heavy", source: heavyProgram, grants: ["chats.read"], entries: [entry(.chatInputAccessory)])), into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })

        let heavyItem = try XCTUnwrap(runtime.contributions(.chatInputAccessory(peer: peer, prefix: "")).first { $0.pluginID == "org.example.acc-heavy" })
        let heavySession = try runtime.open(heavyItem, context: .chatInputAccessory(peer: peer, prefix: ""))
        XCTAssertNil(heavySession.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 390, height: 44)))
        pump()
        XCTAssertEqual(registry.record("org.example.acc-heavy")?.enabled, false)

        let parent = pluginTestWindow(CGRect(x: 0, y: 0, width: 480, height: 420))
        let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: try scratch().appendingPathComponent("panels.json"), theme: { .light }, dock: { _, _ in false })
        let handle = try XCTUnwrap(interface.inputAccessory(for: peer, prefix: "/ty"))
        let hostedView = handle.view
        XCTAssertEqual(hostedView.element(withId: "prefix")?.style.text, "/ty")
        handle.updatePrefix("/type")
        XCTAssertTrue(handle.isActive())
        XCTAssertEqual(hostedView.element(withId: "prefix")?.style.text, "/type")
        handle.updatePrefix(String(repeating: "名", count: 100))
        XCTAssertEqual(hostedView.element(withId: "prefix")?.style.text.utf8.count, 255)
        handle.close()
        XCTAssertFalse(handle.isActive())
    }

    func testHostImageDelegationDownscaleAndPrivacyGuard() throws {
        let dim = LoomPluginLimits.hostImagePixelDimension * 2
        let bigImage = try XCTUnwrap(LoomPictureDrawing(size: CGSize(width: dim, height: dim)).image())
        let provider = PluginTestImages()
        var visible = true
        let images = LoomPluginImages(files: [:], hostProvider: provider, canSeePeer: { visible && $0 == "peer:2:42" },
                                      allows: { ["chats.read", "gifts.read", "messages.read"].contains($0) })
        func load(_ key: String) -> LoomPixelImage? {
            var out: LoomPixelImage?
            let sent = provider.requests.count
            _ = images.loadImage(key, size: CGSize(width: 40, height: 40), scale: 2) { img, _ in out = img }
            for request in provider.requests.dropFirst(sent) {
                request.update(bigImage)
                request.completion()
            }
            return out
        }

        XCTAssertTrue(images.handles("peer:2:42") && images.handles("sticker:gift:1"))
        for bad in ["../etc/passwd", "photo:/tmp/secret.png", "photo:42", "sticker:file:///some.png"] { XCTAssertFalse(images.handles(bad)) }
        let loadedPeer = load("peer:2:42")
        XCTAssertEqual(loadedPeer?.width, LoomPluginLimits.hostImagePixelDimension)
        XCTAssertEqual(loadedPeer?.height, LoomPluginLimits.hostImagePixelDimension)
        XCTAssertNil(load("peer:0:99"))
        XCTAssertNil(load("peer:3:1"))
        XCTAssertNotNil(load("sticker:gift:1"))
        XCTAssertEqual(provider.requests.map(\.key), ["peer:2:42", "sticker:gift:1"])

        var photoDelivered: LoomPixelImage?
        var photoCompleted = false
        let photo = "photo:message:2:42:0:10"
        _ = images.loadImage(photo, size: CGSize(width: 40, height: 40), scale: 2) { img, _ in photoDelivered = img; photoCompleted = true }
        visible = false
        provider.requests.last?.update(bigImage)
        XCTAssertTrue(photoCompleted)
        XCTAssertNil(photoDelivered)
        XCTAssertNil(load("peer:2:42"))
        XCTAssertNil(load("photo:message:0:99:0:10"))
        XCTAssertEqual(provider.requests.map(\.key), ["peer:2:42", "sticker:gift:1", photo])
    }

    func testMicroBatchedNewMessagesAsyncNotifyAndScheduledNotifications() throws {
        let bgProgram = "import plugin\nstate context = [:]\non invoke(input) { let s = await plugin.notify(str(input.batchCount ?? 0)) }\nText(\"\")"
        let uiProgram = """
        import plugin
        state scheduled = [] from plugin.scheduledNotifications()
        state firstNotify = false
        state secondNotify = true
        state added = false
        on ping { firstNotify = await plugin.notify("First"); secondNotify = await plugin.notify("Throttled") }
        on sched(id, at, title) { added = await plugin.scheduleNotification(id, at, title, "Detail") }
        on cancel(id) { plugin.cancelNotification(id) }
        Text("\\(scheduled.count)")
        """
        let package = try multiDocPackage(
            id: "org.example.batch", name: "Batch", docs: ["bg": bgProgram, "ui": uiProgram],
            grants: ["messages.read", "notifications"],
            entries: [.init(id: "bg", point: .newMessage, document: "bg", title: "Watcher"),
                      .init(id: "ui", point: .floatingPanel, document: "ui", title: "Panel")]
        )
        let runtime = try pluginTestRuntime(package)
        var nowEpoch = 1_795_300_000
        runtime.nowProvider = { Date(timeIntervalSince1970: TimeInterval(nowEpoch)) }
        var shown: [(String, String)] = []
        runtime.showNotification = { shown.append(($0, $1)) }
        var approve = false
        var notificationPreview: [TelegramWritePreviewField] = []
        runtime.confirmLocalWrite = { _, fields, done in notificationPreview = fields; done(approve) }

        for i in 1...4 {
            let msg = LoomPluginMessage(peer: peer, namespace: 0, id: Int32(i))
            runtime.dispatchEvent(TelegramEvent(kind: .newMessage, timestamp: 1, peerId: TelegramReadPeerID(msg.peer.id), messageId: TelegramReadMessageID(msg.id),
                                                payload: TelegramEventRecords.newMessage(timestamp: 1, peerId: msg.peer.id, messageId: msg.id, message: .null)))
        }
        XCTAssertTrue(waitFor { shown.count == 1 })
        nowEpoch += 31
        XCTAssertTrue(waitFor { shown.count == 2 })
        XCTAssertEqual(shown.map(\.0), ["Plugin · Batch", "Plugin · Batch"])
        XCTAssertEqual(shown.map(\.1), ["1", "3"])
        nowEpoch += 31

        let uiSession = try runtime.open(.floatingPanel(peer))
        let uiView = try XCTUnwrap(uiSession.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        XCTAssertTrue(uiView.dispatch("ping"))
        pump()
        uiView.updateNow()
        XCTAssertEqual(uiView.runtime.value(of: "firstNotify"), .bool(true))
        XCTAssertEqual(uiView.runtime.value(of: "secondNotify"), .bool(false))
        XCTAssertEqual(shown.count, 3)

        XCTAssertTrue(uiView.dispatch("sched", [.string("declined"), .int(nowEpoch + 60), .string("Exact title")]))
        XCTAssertTrue(waitFor { !notificationPreview.isEmpty })
        XCTAssertTrue(runtime.registry.scheduledNotifications(plugin: "org.example.batch").isEmpty)
        XCTAssertEqual(notificationPreview.map(\.value).suffix(2), ["Exact title", "Detail"])
        approve = true
        for i in 0..<32 {
            XCTAssertTrue(uiView.dispatch("sched", [.string("rem-\(i)"), .int(nowEpoch + 60 + i), .string("Remind \(i)")]))
            pump(0.01)
        }
        XCTAssertEqual(runtime.registry.scheduledNotifications(plugin: "org.example.batch").count, 32)
        XCTAssertTrue(uiView.dispatch("sched", [.string("rem-overflow"), .int(nowEpoch + 200), .string("Overflow")]))
        pump(0.02)
        XCTAssertEqual(uiView.runtime.value(of: "added"), .bool(false))
        XCTAssertTrue(uiView.dispatch("cancel", [.string("rem-1")]))
        XCTAssertTrue(waitFor { runtime.registry.scheduledNotifications(plugin: "org.example.batch").count == 31 })

        runtime.setBackgroundSuspended(true)
        nowEpoch += 61
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.last?.1, "Remind 0 — Detail")
        nowEpoch += 2
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.count, 4)
        nowEpoch += 28
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.last?.1, "Remind 2 — Detail")

        runtime.setAvailable(false)
        nowEpoch += 500
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.count, 5)
        try runtime.registry.revoke("notifications", plugin: "org.example.batch")
        XCTAssertTrue(runtime.registry.scheduledNotifications(plugin: "org.example.batch").isEmpty)
        uiSession.cancel()
    }

    func testRemindersAskForTheTimeOnlyWhenOneCanBeShown() throws {
        let registry = try LoomPluginRegistry(pluginTestRoot: scratch()), ids = ["org.example.one", "org.example.two"]
        for id in ids { try install(LoomPluginPackage(files: files(id: id, grants: ["notifications"])), into: registry) }
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        var asked = 0, shown: [String] = []
        func remind(_ id: String, _ title: String, in seconds: Double) throws {
            let item = LoomPluginScheduledNotification(id: title, fireAt: Int(Date().timeIntervalSince1970 + seconds), title: title)
            XCTAssertTrue(try registry.scheduleNotification(item, plugin: id, digest: XCTUnwrap(registry.record(id)).digest))
        }
        try remind(ids[0], "far", in: 10_000_000_000)
        runtime.nowProvider = { asked += 1; return Date() }
        runtime.showNotification = { shown.append($1) }
        XCTAssertEqual(asked, 1)
        pump(2.5)
        XCTAssertEqual(asked, 1)
        for (id, title) in zip(ids + ids, ["a1", "b1", "a2", "b2"]) { try remind(id, title, in: 1) }
        XCTAssertTrue(waitFor { shown.count == 1 })
        XCTAssertEqual(shown, ["a1"])
        XCTAssertTrue(waitFor { shown.count == 2 })
        XCTAssertEqual(shown, ["a1", "b1"])
        asked = 0
        pump(2.5)
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(registry.scheduledNotifications(plugin: ids[1]).map(\.id), ["b2"])
        runtime.setAvailable(false)
        runtime.setAvailable(true)
        XCTAssertEqual(asked, 1)
    }

    private func settingsFixture(_ program: String, grants: [String] = ["store"], points: [LoomPluginPoint] = [.settings]) throws -> (LoomPluginRuntime, LoomPluginSession, any LoomPageView) {
        let members = try files(source: program, grants: grants, entries: points.map { entry($0) })
        let runtime = try pluginTestRuntime(LoomPluginPackage(files: members), consent: Set(grants))
        let session = try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first), context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        return (runtime, session, view)
    }

    func testLocalStoreMutationsRequireAnExactBatchConfirmationAndCloudIsUnavailable() throws {
        let program = "import store\non save { store.set(\"note\", [\"hello\", \"world\"]); store.remove(\"stale\") }\nText(\"Storage\")"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import store\nText(store.sync())", grants: ["store"])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["store", "store.sync"])))
        let (runtime, session, view) = try settingsFixture(program)
        let storage = runtime.registry.storeSession(session.id)
        XCTAssertTrue(view.dispatch("save"))
        pump()
        XCTAssertNil(storage.get("note"))
        var decisions: [(Bool) -> Void] = []
        var displayed: [TelegramWritePreviewField] = []
        runtime.confirmLocalWrite = { _, fields, done in displayed = fields; decisions.append(done) }
        XCTAssertTrue(view.dispatch("save"))
        XCTAssertTrue(waitFor { decisions.count == 1 })
        XCTAssertEqual(displayed.map(\.value), [#"["hello","world"]"#, #""stale""#])
        decisions[0](false)
        XCTAssertNil(storage.get("note"))
        XCTAssertTrue(view.dispatch("save"))
        XCTAssertTrue(waitFor { decisions.count == 2 })
        decisions[1](true)
        XCTAssertEqual(storage.get("note"), .list([.string("hello"), .string("world")]))
        session.cancel()
    }

    func testOptInStoreAutosaveSkipsSetReviewButStillReviewsRemoval() throws {
        let program = "import store\non set { store.set(\"draft\", \"Meet at 5\") }\non mixed { store.set(\"draft\", \"Meet at 6\"); store.remove(\"draft\") }\non remove { store.remove(\"draft\") }\non clear { store.clear() }\nText(\"Storage\")"
        let (runtime, session, view) = try settingsFixture(program)
        try runtime.registry.setStoreAutosave(true, plugin: session.id)
        let storage = runtime.registry.storeSession(session.id)
        XCTAssertTrue(view.dispatch("mixed"))
        pump()
        XCTAssertNil(storage.get("draft"))
        var decisions: [(Bool) -> Void] = []
        runtime.confirmLocalWrite = { _, _, done in decisions.append(done) }
        XCTAssertTrue(view.dispatch("set"))
        XCTAssertTrue(waitFor { storage.get("draft") == .string("Meet at 5") })
        XCTAssertTrue(decisions.isEmpty)
        for event in ["mixed", "remove", "clear"] {
            XCTAssertTrue(view.dispatch(event))
            XCTAssertTrue(waitFor { decisions.count == 1 })
            pump()
            XCTAssertEqual(storage.get("draft"), .string("Meet at 5"))
            try XCTUnwrap(decisions.popLast())(false)
            XCTAssertEqual(storage.get("draft"), .string("Meet at 5"))
        }
        XCTAssertTrue(view.dispatch("mixed"))
        XCTAssertTrue(waitFor { decisions.count == 1 })
        try XCTUnwrap(decisions.popLast())(true)
        XCTAssertTrue(waitFor { storage.get("draft") == nil })
        XCTAssertTrue(view.dispatch("set"))
        XCTAssertTrue(waitFor { storage.get("draft") == .string("Meet at 5") })
        XCTAssertTrue(decisions.isEmpty)
        session.cancel()
    }

    func testLocalStoreReviewMetadataReachesTheConfirmationHost() throws {
        let program = "import store\nimport plugin\non remove { store.remove(\"n.42\", [\"title\": \"Delete note?\", \"action\": \"Delete\", \"preview\": \"Trip notes\"]) }\non twice { store.remove(\"n.42\", [\"title\": \"Delete note?\", \"action\": \"Delete\", \"preview\": \"Trip notes\"]); store.remove(\"n.42\", [\"title\": \"Delete note?\", \"action\": \"Delete\", \"preview\": \"Trip notes\"]) }\non mixed(peer) { store.remove(\"n.42\", [\"title\": \"Delete note?\", \"action\": \"Delete\", \"preview\": \"Trip notes\"]); plugin.setBadge(peer, \"new\") }\nText(\"Storage\")"
        let (runtime, session, view) = try settingsFixture(program, grants: ["store", "chats.read"], points: [.settings, .chatListBadge])
        var decisions: [(Bool) -> Void] = []
        var review: LoomStoreReview?
        runtime.confirmLocalWriteWithReview = { _, _, metadata, done in
            review = metadata
            decisions.append(done)
        }
        XCTAssertTrue(view.dispatch("remove"))
        XCTAssertTrue(waitFor { decisions.count == 1 })
        XCTAssertEqual(review?.title, "Delete note?")
        XCTAssertEqual(review?.action, "Delete")
        XCTAssertEqual(review?.preview, "Trip notes")
        decisions[0](false)
        XCTAssertTrue(view.dispatch("twice"))
        XCTAssertTrue(waitFor { decisions.count == 2 })
        XCTAssertEqual(review?.preview, "Trip notes\nTrip notes")
        decisions[1](false)
        XCTAssertTrue(view.dispatch("mixed", [.string(peer.id)]))
        XCTAssertTrue(waitFor { decisions.count == 3 })
        XCTAssertNil(review?.title)
        decisions[2](false)
        session.cancel()
    }

    func testScheduledMutePolicyAndPluginCap32() throws {
        XCTAssertEqual(LoomPluginRegistry.maxPlugins, 32)
        let targetPeer = LoomPluginPeer(namespace: 2, id: 42)
        let uiProgram = """
        import plugin
        import telegram
        state writeResult = ""
        state approved = false
        on approve { approved = await plugin.authorizeMuteSchedule(["peer:2:42"], 540, 1080) }
        on writeMute { try { let r = await telegram.write.mute("peer:2:42", 3600); writeResult = r.status } catch err { writeResult = err.code } }
        Text("Focus")
        """
        let timerProgram = "import telegram\nstate context = [:]\non invoke(input) { try { let r = await telegram.write.mute(\"peer:2:42\", 3600); emit(\"writeResult\", r.status) } catch err { emit(\"writeResult\", err.code) } }\nText(\"\")"
        let package = try multiDocPackage(
            id: "org.example.focus-sched", name: "Focus", docs: ["ui": uiProgram, "timer": timerProgram],
            grants: ["chats.mute.scheduled"],
            entries: [.init(id: "ui", point: .floatingPanel, document: "ui", title: "Focus"),
                      .init(id: "tick", point: .timer, document: "timer", title: "Tick", interval: 60)]
        )
        let reads = TelegramReadMockBackend(), writes = PluginTestWrites()
        let runtime = try pluginTestRuntime(package, backend: { reads }, writeBackend: { writes })
        let components = DateComponents(year: 2026, month: 11, day: 24, hour: 12, minute: 0)
        runtime.nowProvider = { Calendar.current.date(from: components) ?? Date() }
        var askedPeers: [LoomPluginPeer] = []
        runtime.authorizeMuteScheduleAction = { _, peers, _, _, done in askedPeers = peers; done(true) }

        let uiSession = try runtime.open(try XCTUnwrap(runtime.contributions(.floatingPanel(targetPeer)).first), context: .floatingPanel(targetPeer))
        let uiView = try XCTUnwrap(uiSession.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 120)))
        XCTAssertTrue(uiView.dispatch("approve"))
        pump()
        uiView.updateNow()
        XCTAssertEqual(uiView.runtime.value(of: "approved"), .bool(true))
        XCTAssertEqual(askedPeers, [targetPeer])
        XCTAssertNotNil(runtime.registry.record("org.example.focus-sched")?.scheduledMutePolicy)
        var proposals: [TelegramWriteProposal] = []
        var approveWrite: ((Bool) -> Void)?
        runtime.confirmWrite = { proposal, authority, done in
            proposals.append(proposal)
            approveWrite = { done($0 ? proposal.approve(hostAuthority: authority) : nil) }
        }

        let timerSession = try runtime.open(try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first), context: .timer)
        let doneInWindow = expectation(description: "in-window")
        timerSession.run { doneInWindow.fulfill() }
        wait(for: [doneInWindow], timeout: 3)
        XCTAssertEqual(timerSession.recentEvents.first(where: { $0.name == "writeResult" })?.args, [.string("ERR_CONFIRMATION_UNAVAILABLE")])
        XCTAssertTrue(proposals.isEmpty)

        XCTAssertTrue(uiView.dispatch("writeMute"))
        XCTAssertTrue(waitFor { approveWrite != nil })
        XCTAssertEqual(proposals.first?.targetPeerId, targetPeer.id)
        XCTAssertTrue(proposals.first?.fields.contains(.init(label: "Policy", value: "Saved quiet hours")) == true)
        try XCTUnwrap(approveWrite)(true)
        XCTAssertTrue(waitFor { uiView.runtime.value(of: "writeResult") == .string("executed") })
        XCTAssertEqual(writes.executed.map(\.operation), [.mute])
        XCTAssertEqual(writes.executed.first?.values.first, .string(targetPeer.id))
        try runtime.registry.revoke("chats.mute.scheduled", plugin: "org.example.focus-sched")
        XCTAssertNil(runtime.registry.record("org.example.focus-sched")?.scheduledMutePolicy)
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }
}

private final class ReadBackend: TelegramReadBackend {
    var reads: [TelegramReadSource] = []
    var cancels = 0
    var reply: Value = .list([])

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
               complete: @escaping () -> Void) -> () -> Void {
        reads.append(source)
        emit(reply)
        return { [weak self] in self?.cancels += 1 }
    }
}

private final class EventBackend: TelegramReadBackend {
    var emitters: [TelegramReadSource: (Value) -> Void] = [:]

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        emitters[source] = emit
        return { [weak self] in self?.emitters[source] = nil }
    }
}

private final class DeferredContactRead: TelegramReadBackend {
    var reply: ((Value) -> Void)?

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        reply = emit
        return { [weak self] in self?.reply = nil }
    }
}

private var openModals: [any LoomPageView] = []

private func pluginTestModals() -> [any LoomPageView] { openModals }

extension LoomPluginInterface {
    func openPluginTestModals() {
        presentModal = { request, event, _ in
            let view = Self.view(request.id, theme: .light, state: request.state)
            view.onEmit = event
            view.dispatch("appear")
            openModals.append(view)
            return LoomPluginModalPresentation(view: view) { openModals.removeAll { $0 === view } }
        }
    }
}
