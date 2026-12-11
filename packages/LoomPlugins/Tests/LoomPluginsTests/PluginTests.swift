import AppKit
import CryptoKit
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
import LoomAssetServer
@_spi(LoomPluginTools) @testable import LoomPlugins

final class PluginTests: XCTestCase {
    func testMetadataRejectsDuplicateKeys() throws {
        XCTAssertThrowsError(try LoomPluginMetadata.checked([String: String].self, from: Data(#"{"a":"1","a":"2"}"#.utf8)))
        XCTAssertThrowsError(try LoomPluginMetadata.checked([String: String].self, from: Data(#"{"a":"1","\u0061":"2"}"#.utf8)))
        XCTAssertEqual(try LoomPluginMetadata.checked([String: String].self, from: Data(#"{"a":"1","b":"2"}"#.utf8)), ["a": "1", "b": "2"])
    }

    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private typealias JSON = [String: Any]
    private let peer = LoomPluginPeer(namespace: 0, id: 42)
    private var message: LoomPluginMessage { LoomPluginMessage(peer: peer, namespace: 0, id: 7) }
    private let source = "state context = [:]\non invoke(input) {}\nText(context.point)"

    private func entry(_ point: LoomPluginPoint, id: String? = nil, trigger: String? = nil) -> JSON {
        var result: JSON = ["id": id ?? point.rawValue.lowercased(), "point": point.rawValue, "document": "main", "title": "Example"]
        if let trigger { result["trigger"] = trigger }
        if point == .timer { result["interval"] = 60 }
        if point == .overlay { result["target"] = "chat" }
        return result
    }

    private func files(id: String = "org.example.tests", version: String = "1.0.0", source: String? = nil,
                       grants: [String] = [], entries: [JSON]? = nil,
                       change: (inout JSON) -> Void = { _ in }) throws -> [String: Data] {
        var manifest: JSON = [
            "format": 1, "id": id, "name": "Example", "version": version, "author": "Tests",
            "minimumEngineVersion": "1.0.0", "documents": ["main": "documents/main.loom"],
            "permissions": grants.map { ["id": $0, "required": false, "reason": "Needed for the test"] },
            "extensions": entries ?? [entry(.settings)]
        ]
        change(&manifest)
        return ["plugin.json": try JSONSerialization.data(withJSONObject: manifest, options: .sortedKeys),
                "documents/main.loom": Data((source ?? self.source).utf8)]
    }

    private func scratch() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("loom-plugins-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private func install(_ package: LoomPluginPackage, into registry: LoomPluginRegistry, grants: Set<String>? = nil) throws {
        let plan = try registry.prepare(package)
        try registry.install(plan, consent: grants ?? plan.added)
    }

    private func pump(_ time: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: time))
    }

    private func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { pump() }
        return condition()
    }

    func testEditorReferenceUsesRegistryAndExtensionPoints() {
        var data = LoomCompletionData(libraries: Array(LoomPluginLibraries.declarations().libraries.values), trust: .user)
        LoomPluginEditor.addReference(to: &data)
        XCTAssertEqual(data.pluginExtensionPoints.map(\.name), LoomPluginPoint.allCases.map(\.rawValue))
        let point = "Text(context.point == \"chat"
        let points = LoomCompletion.complete(point, cursor: point.utf16.count, data: data).items
        XCTAssertTrue(points.contains { $0.label == "chatHeader" })

        let source = "import network\non invoke(input) { await network."
        let items = LoomCompletion.complete(source, cursor: source.utf16.count, data: data).items
        XCTAssertEqual(items.map(\.label), ["get"])
        XCTAssertEqual(items.first?.kind, .async)
    }

    func testManifestRejectsIdentityCompatibilityPermissionsAndExtensionErrors() throws {
        for change: (inout JSON) -> Void in [
            { $0["format"] = 2 }, { $0["id"] = "org../root" }, { $0["version"] = "1.00.0" },
            { $0["minimumEngineVersion"] = "3.0.0" }, { $0["name"] = "" },
            { $0["documents"] = ["main": "documents/../main.loom"] },
            { $0["permissions"] = [["id": "store", "required": true, "reason": " "]] },
            { $0["permissions"] = [["id": "account.delete", "required": false, "reason": "Reason"]] },
            { $0["extensions"] = [self.entry(.timer).merging(["interval": 1]) { _, rhs in rhs }] },
            { $0["extensions"] = [self.entry(.command)] },
            { $0["extensions"] = [self.entry(.newMessage)] },
            { $0["extensions"] = [self.entry(.call)] },
            { $0["extensions"] = [self.entry(.newMessage).merging(["filter": "invalidFilter"]) { _, rhs in rhs }] },
            { $0["extensions"] = [self.entry(.settings), self.entry(.settings)] },
            { $0["extensions"] = [self.entry(.command, id: "one", trigger: "hello"), self.entry(.command, id: "two", trigger: "hello")] }
        ] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(change: change)))
        }
        for host in ["*.example.com", "127.0.0.1", "example.com.", "example.com:443", "a.local", "example.com/path", "EXAMPLE.com"] {
            XCTAssertThrowsError(try LoomPluginPackage(files: files(grants: ["network:" + host])))
        }
        let valid = try LoomPluginPackage(files: files(grants: ["network:api.example.com", "network:www.example.com", "store"]))
        XCTAssertEqual(valid.manifest.requestedGrants, ["network:api.example.com", "network:www.example.com", "store"])
    }

    @available(macOS 10.15, *)
    func testCanonicalDigestSignatureAndRejectsPackagedBytecode() throws {
        let good = try LoomPluginPackage(files: files())
        var payload = good.files
        let digest = LoomPluginPackage.hash(payload)
        payload["integrity.sha256"] = Data(digest.utf8)
        XCTAssertEqual(try LoomPluginPackage(files: payload).digest, digest)
        let key = Curve25519.Signing.PrivateKey()
        let digestData = Data(stride(from: 0, to: 64, by: 2).map { i in
            let a = digest.index(digest.startIndex, offsetBy: i)
            return UInt8(digest[a..<digest.index(a, offsetBy: 2)], radix: 16)!
        })
        payload["signature.json"] = try JSONEncoder().encode(LoomPluginSignature(keyID: "key", signature: key.signature(for: digestData)))
        let trusted = LoomPluginPackage.ed25519(keys: ["key": key.publicKey])
        XCTAssertNotNil(try LoomPluginPackage(files: payload, verifier: trusted).signer)
        XCTAssertThrowsError(try LoomPluginPackage(files: payload))
        XCTAssertThrowsError(try LoomPluginPackage(files: payload, verifier: LoomPluginPackage.ed25519(keys: [:])))
        payload["documents/main.loomb"] = try XCTUnwrap(good.document("main")).encoded()
        XCTAssertThrowsError(try LoomPluginPackage(files: payload, verifier: trusted))
        payload["integrity.sha256"] = nil
        payload["signature.json"] = nil
        XCTAssertThrowsError(try LoomPluginPackage(files: payload))
        XCTAssertThrowsError(try LoomPluginPackage(files: payload, development: true))
    }

    func testInstalledPackagesPersistOnlySourcesAndCompileOnceOnReload() throws {
        let original = try LoomPluginPackage(files: files())
        let root = try scratch()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        var calls = 0
        let compile: LoomPluginPackage.Compile = { source, identifier, modules in
            XCTAssertFalse(Thread.isMainThread)
            calls += 1
            XCTAssertEqual(source, self.source)
            XCTAssertEqual(identifier, "documents/main.loom")
            return try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: identifier)
        }
        let id = original.manifest.id
        let registry = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        try install(original, into: registry)
        XCTAssertEqual(try registry.package(id).document("main"), original.document("main"))
        XCTAssertEqual(calls, 0)
        let path = root.appendingPathComponent(id + "-" + original.digest + ".package")
        let installed = try LoomPluginArchive.installedFiles(Data(contentsOf: path))
        XCTAssertEqual(installed, original.files)

        let reloaded = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        XCTAssertThrowsError(try reloaded.package(id))
        XCTAssertTrue(waitFor { reloaded.activeRecords.count == 1 })
        XCTAssertEqual(try reloaded.package(id).document("main"), original.document("main"))
        XCTAssertEqual(try reloaded.package(id).document("main"), original.document("main"))
        XCTAssertEqual(calls, 1)

        try reloaded.setEnabled(false, plugin: id)
        let disabled = try LoomPluginRegistry(root: root, store: { store }, compile: compile)
        XCTAssertTrue(disabled.activeRecords.isEmpty)
        try disabled.setEnabled(true, plugin: id)
        XCTAssertTrue(waitFor { disabled.activeRecords.count == 1 })
        XCTAssertEqual(try disabled.package(id).document("main"), original.document("main"))
        XCTAssertEqual(calls, 2)
    }

    func testLegacyBytecodeIsIgnoredEvenWhenTheIndexClaimsItsDigest() throws {
        let package = try LoomPluginPackage(files: files(source: "state marker = \"source\"\nText(marker)"))
        let root = try scratch()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        try install(package, into: LoomPluginRegistry(root: root, store: { store }))
        let id = package.manifest.id
        let path = root.appendingPathComponent(id + "-" + package.digest + ".package")
        let compiled = ["main": Data("tampered bytecode".utf8)]
        struct LegacyPackage: Encodable {
            let files: [String: Data]
            let compiled: [String: Data]
        }
        try PropertyListEncoder().encode(LegacyPackage(files: package.files, compiled: compiled)).write(to: path)

        let indexURL = root.appendingPathComponent("index.json")
        var index = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: indexURL)) as? JSON)
        var records = try XCTUnwrap(index["records"] as? [String: JSON])
        records[id]?["compiledDigest"] = LoomPluginPackage.hash(compiled)
        index["records"] = records
        try JSONSerialization.data(withJSONObject: index).write(to: indexURL)

        let reloaded = try LoomPluginRegistry(root: root, store: { store }, compile: { source, id, modules in
            try LoomCompiler.compile(source, libraries: LoomPluginLibraries.declarations(), trust: .user, modules: modules, sourceID: id)
        })
        let runtime = LoomPluginRuntime(registry: reloaded, backend: { nil }, isPeerVisible: { _ in true })
        XCTAssertTrue(runtime.contributions(LoomPluginPoint.settings).isEmpty)
        XCTAssertTrue(waitFor { !runtime.contributions(LoomPluginPoint.settings).isEmpty })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 240, height: 160)))
        XCTAssertEqual(view.runtime.value(of: "marker"), .string("source"))
        session.cancel()

        try FileManager.default.removeItem(at: indexURL)
        let withoutIndex = try LoomPluginRegistry(root: root, store: { store })
        let orphaned = LoomPluginRuntime(registry: withoutIndex, backend: { nil }, isPeerVisible: { _ in true })
        XCTAssertTrue(orphaned.contributions(LoomPluginPoint.settings).isEmpty)
        XCTAssertThrowsError(try orphaned.open(item, context: .settings))
    }

    func testMessageEntriesRunInTheGameProfileWithoutGrants() throws {
        let game = "import p2d\nimport parts from \"./parts/hud.loom\"\nstate score = 0\nVStack { parts.Title(score: score)\nPhysics(gravity: [0, 400]) { Circle().frame(width: 8, height: 8).body(.dynamic).id(\"ball\") }.frame(width: 120, height: 80)\nButton(\"Kick\") { p2d.push(\"ball\", 0, -200) }.id(\"kick\") }"
        var bubble = try files(source: game, entries: [entry(.message, id: "bubble")])
        bubble["documents/parts/hud.loom"] = Data("component Title(score = 0) { Text(\"Score \\(score)\").id(\"score\") }".utf8)
        let package = try LoomPluginPackage(files: bubble)
        XCTAssertEqual(package.manifest.messageEntry?.id, "bubble")
        XCTAssertEqual(package.manifest.messageDocument, "documents/main.loom")
        XCTAssertEqual(LoomPluginPackage.messageDocuments(package.manifest), ["main"])
        XCTAssertTrue(package.manifest.requestedGrants.isEmpty)
        let document = try XCTUnwrap(package.document("main"))
        XCTAssertNil(LoomWidgetProfile.libraries.violation(document, trust: .untrusted))
        XCTAssertEqual(package.manifest.places(localize: { $0 }), ["Example — Shown live inside an assistant chat message."])

        let root = try scratch()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        let plan = try registry.prepare(package)
        XCTAssertTrue(plan.added.isEmpty)
        try registry.install(plan, consent: plan.added)
        XCTAssertEqual(registry.record(package.manifest.id)?.grants, [])

        let reader = "import telegram\nstate chats = [] from telegram.chats.unreadPeerIds(folder: \"root\")\nText(\"\\(count(chats ?? []))\")"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: reader, grants: ["chats.read"], entries: [entry(.message, id: "bubble")])),
                             "a message document never reaches account data, even when the manifest asks for it")
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import store\nButton(\"Save\") { store.set(\"k\", 1) }", grants: ["store"], entries: [entry(.message, id: "bubble")])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: game, entries: [entry(.floatingPanel)])), "panels keep the plugin profile")
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: game, entries: [entry(.message, id: "one"), entry(.message, id: "two")])))
        let shared = try LoomPluginPackage(files: files(source: source, entries: [entry(.message, id: "bubble"), entry(.settings)]))
        XCTAssertTrue(LoomPluginPackage.messageDocuments(shared.manifest).isEmpty, "a document shared with another place keeps the plugin profile")
    }

    func testCorruptInstalledSourcesAreQuarantined() throws {
        let package = try LoomPluginPackage(files: files())
        let root = try scratch()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        try install(package, into: registry)
        let installed = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(installed.contributions(LoomPluginPoint.settings).first)
        let path = root.appendingPathComponent(package.manifest.id + "-" + package.digest + ".package")
        try Data([1]).write(to: path)
        let invalid = try LoomPluginRegistry(root: root, store: { store })
        let runtime = LoomPluginRuntime(registry: invalid, backend: { nil }, isPeerVisible: { _ in true })
        XCTAssertThrowsError(try runtime.open(item, context: .settings))
        XCTAssertTrue(waitFor { invalid.record(package.manifest.id)?.enabled == false })
        XCTAssertEqual(invalid.record(package.manifest.id)?.enabled, false)
    }

    func testFolderRejectsLinksAndEscapingModules() throws {
        let root = try scratch()
        for (path, data) in try files() {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        XCTAssertNoThrow(try LoomPluginPackage(folder: root))
        let link = root.appendingPathComponent("documents/linked.loom")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("documents/main.loom"))
        XCTAssertThrowsError(try LoomPluginPackage(folder: root))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import \"../../plugin.json\"\nText(\"No\")")))
    }

    func testZipStoredAndDeflatedAndRejectsTampering() throws {
        let root = try scratch()
        let members = try files()
        for (path, data) in members {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        for method in ["-0", "-9"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            process.arguments = ["-q", "-X", method, "archive-\(method).zip"] + members.keys.sorted()
            process.currentDirectoryURL = root
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
            let archive = try Data(contentsOf: root.appendingPathComponent("archive-\(method).zip"))
            XCTAssertEqual(try LoomPluginPackage(archive: archive).files, members)
            XCTAssertThrowsError(try LoomPluginPackage(archive: archive.dropLast()))
            var modified = archive
            modified[75] ^= 0x20
            XCTAssertThrowsError(try LoomPluginPackage(archive: modified))
        }
    }

    func testPermissionChecksAtRuntimeAndRuntimeGrantRevocation() throws {
        _ = NSApplication.shared
        let program = """
        import plugin
        import telegram
        import store
        state context = [:]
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
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 300, height: 180)))
        XCTAssertEqual(mock.reads, [])
        XCTAssertTrue(view.handle("save"))
        XCTAssertNil(registry.storeSession(package.manifest.id).get("key"))
        XCTAssertTrue(view.handle("ask"))
        pump()
        XCTAssertEqual(view.runtime.trust, .user)
        XCTAssertEqual(mock.reads, [.contactsList])
        XCTAssertEqual(view.runtime.value(of: "answer"), .bool(true))
        XCTAssertTrue(registry.journal(package.manifest.id).contains { !$0.allowed && $0.operation == "telegram.contacts.list" })
        XCTAssertTrue(registry.journal(package.manifest.id).contains { $0.allowed && $0.operation == "telegram.contacts.list" })
        try registry.revoke("contacts.read", plugin: package.manifest.id)
        XCTAssertFalse(session.active)
        XCTAssertEqual(mock.cancels, 1)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["store"])))
    }

    func testPeerContextRequiresAUserGrantedChatOrMessagePermissionAndVisiblePeer() throws {
        _ = NSApplication.shared
        let package = try LoomPluginPackage(files: files(grants: ["stats.read", "gifts.read", "chats.read"], entries: [entry(.sidePanel)]))
        let id = package.manifest.id
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry, grants: ["stats.read", "gifts.read"])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let context = LoomPluginContext.sidePanel(peer)
        let item = try XCTUnwrap(runtime.contributions(context).first)
        let session = try runtime.open(item, context: context)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: CGRect(x: 0, y: 0, width: 280, height: 180)))
        XCTAssertNil(field(try XCTUnwrap(view.runtime.value(of: "context")), "peerId"))

        var completePrompt: ((Bool) -> Void)?
        runtime.requestPermission = { _, grant, complete in
            XCTAssertEqual(grant, "chats.read")
            completePrompt = complete
        }
        var granted: Bool?
        runtime.requestGrant(id, grant: "chats.read") { granted = $0 }
        XCTAssertNil(granted)
        try XCTUnwrap(completePrompt)(false)
        XCTAssertEqual(granted, false)
        XCTAssertNil(field(try XCTUnwrap(view.runtime.value(of: "context")), "peerId"))

        runtime.requestGrant(id, grant: "chats.read") { granted = $0 }
        try XCTUnwrap(completePrompt)(true)
        view.updateNow()
        XCTAssertEqual(granted, true)
        XCTAssertEqual(field(try XCTUnwrap(view.runtime.value(of: "context")), "peerId"), .string(peer.id))

        let hidden = LoomPluginPeer(namespace: 2, id: 71)
        let secret = LoomPluginPeer(namespace: 3, id: 72)
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [hidden.id], isPrivate: false))
        for excluded in [hidden, secret] {
            let excludedContext = LoomPluginContext.sidePanel(excluded)
            XCTAssertTrue(runtime.contributions(excludedContext).isEmpty)
            XCTAssertThrowsError(try runtime.open(item, context: excludedContext))
            session.reinvoke(excludedContext)
            XCTAssertEqual(session.context, context)
        }
        let hiddenMessage = LoomPluginMessage(peer: hidden, namespace: 0, id: 7)
        XCTAssertThrowsError(try runtime.open(item, context: .sidePanel(peer, message: hiddenMessage)))
        runtime.privacyDidChange(visibility: TelegramReadVisibility(hiddenPeerIds: [peer.id], isPrivate: false))
        XCTAssertFalse(session.active)
    }

    func testEveryExtensionHasTypedContextAndRoutesMatch() throws {
        _ = NSApplication.shared
        let program = """
        state context = [:]
        state invoked = ""
        on invoke(input) { invoked = input.point }
        Text(invoked)
        """
        let extensionEntries = LoomPluginPoint.allCases.map {
            entry($0, trigger: $0 == .link ? "open" : $0 == .command ? "run" : nil)
        }
        let package = try LoomPluginPackage(files: files(
            source: program,
            grants: ["messages.read", "chats.read", "calls.read", "stories.read", "ui.page", "ui.modal", "ui.overlay"],
            entries: extensionEntries
        ))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let peerId = try XCTUnwrap(TelegramReadPeerID(peer.id))
        let msgId = try XCTUnwrap(TelegramReadMessageID(message.id))
        let msgVal = Value.record(["id": .string(message.id), "peerId": .string(peer.id), "text": .string("edited")])
        let scopes: [LoomPluginContext] = [
            .messageMenu(message), .message, .chatMenu(peer), .chatHeader(peer), .chatInputAccessory(peer: peer, prefix: "/"),
            .sidePanel(peer), .floatingPanel(peer),
            .settings, .tab, .chatListMenu, .emptyChat, .chatListBadge(peer), .link(route: "open", payload: "a"), .command(name: "run", arguments: "b", peer: peer),
            .widget(peer), .page(peer, payload: .string("p")), .modal(peer), .overlay(.chat, peer: peer), .newMessage(message),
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
            let gesture = context.point.requiresGesture ? runtime.userGesture(plugin: item.pluginID) : nil
            let session = try runtime.open(item, context: context, gesture: gesture)
            XCTAssertEqual(session.context, context)
            XCTAssertEqual(session.context.value({ _ in true }), context.value({ _ in true }))
            if let peer = context.peer {
                XCTAssertEqual(field(context.value({ _ in true }), "peerId"), .string(peer.id))
                XCTAssertEqual(field(context.value({ _ in false }), "peerId"), nil)
            }
            if context.point.background {
                var completed = false
                session.run { completed = true }
                XCTAssertTrue(completed)
            } else {
                let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 280, height: 180)))
                XCTAssertEqual(view.runtime.value(of: "invoked"), .string(context.point.rawValue))
            }
            session.cancel()
        }
        XCTAssertEqual(field(scopes[0].value { _ in true }, "messageId"), .string(message.id))
        XCTAssertNil(field(scopes[0].value { _ in false }, "messageId"))
        XCTAssertEqual(runtime.command("/run with words", peer: peer)?.1, .command(name: "run", arguments: "with words", peer: peer))
        XCTAssertNil(runtime.command("/run@realbot", peer: peer))
        XCTAssertEqual(runtime.link("tg://plugin?id=org.example.tests&route=open&payload=hello%20world")?.1, .link(route: "open", payload: "hello world"))
        XCTAssertNil(runtime.link("tg://plugin?id=org.example.tests&id=second&route=open"))
        XCTAssertNil(runtime.link("https://plugin?id=org.example.tests&route=open"))
        let link = try XCTUnwrap(runtime.contributions(LoomPluginPoint.link).first)
        XCTAssertThrowsError(try runtime.open(link, context: .link(route: "different", payload: "")))
        runtime.isPeerVisible = { _ in false }
        XCTAssertTrue(runtime.contributions(.chatMenu(peer)).isEmpty)
        XCTAssertNil(runtime.command("/run", peer: peer))
        try registry.setEnabled(false, plugin: package.manifest.id)
        XCTAssertTrue(runtime.contributions(LoomPluginPoint.widget).isEmpty)
    }

    func testNetworkHostMustExactlyMatchADeclaredGrant() throws {
        let program = """
        import network
        state reply = ""
        on fetch(url) {
            try { reply = await network.get(url) }
            catch error { reply = error }
        }
        Text(reply)
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["network:example.com"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry, grants: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 220, height: 100)))
        for url in ["https://example.com", "https://sub.example.com", "http://example.com", "https://example.com:444", "https://name@example.com"] {
            XCTAssertTrue(view.handle("fetch", [.string(url)]))
            pump(0.02)
        }
        XCTAssertFalse(registry.journal(package.manifest.id).contains(where: \.allowed))
        XCTAssertNil(LoomPluginNetwork.url("https://example.com@other.com"))
        XCTAssertEqual(LoomPluginNetwork.url("https://example.com:443/data")?.host, "example.com")
        XCTAssertFalse(session.allows("network:sub.example.com"))
    }

    func testLifecycleConsentAndStorageDeletion() throws {
        let root = try scratch()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        let old = try LoomPluginPackage(files: files(grants: ["store"]))
        try install(old, into: registry)
        let id = old.manifest.id
        let storage = registry.storeSession(id)
        storage.prepare {}
        storage.apply([.set("key", .string("retained"))]) { _, _ in XCTFail("Write failed") }
        let update = try LoomPluginPackage(files: files(version: "2.0.0", grants: ["store", "notifications"]))
        let updatePlan = try registry.prepare(update)
        XCTAssertEqual(updatePlan.added, ["store", "notifications"])
        try registry.install(updatePlan, consent: ["store"])
        XCTAssertEqual(registry.record(id)?.grants, ["store"])
        XCTAssertEqual(registry.storeSession(id).get("key"), .string("retained"))
        XCTAssertThrowsError(try registry.install(updatePlan, consent: ["notifications"]))
        XCTAssertThrowsError(try registry.prepare(old))
        try registry.setEnabled(false, plugin: id)
        XCTAssertEqual(try LoomPluginRegistry(root: root, store: { store }).record(id)?.enabled, false)
        try registry.remove(id)
        XCTAssertTrue(storage.isRevoked)
        XCTAssertNil(registry.record(id))
        XCTAssertThrowsError(try registry.prepare(old))
        XCTAssertTrue(waitFor { (try? registry.prepare(old)) != nil })
        try install(old, into: registry)
        XCTAssertNil(registry.storeSession(id).get("key"))
        XCTAssertEqual(registry.journal(id), [])
    }

    @available(macOS 10.15, *)
    func testInstallConsentAndSettingsActions() throws {
        let app = NSApplication.shared
        let root = try scratch()
        let package = try LoomPluginPackage(files: files(grants: ["store", "notifications"]))
        let key = Curve25519.Signing.PrivateKey()
        let trust = LoomPluginInstallTrust(official: nil) { signature, digest in
            guard key.publicKey.isValidSignature(signature.signature, for: digest) else {
                throw LoomPluginInstallFailure.localSignature
            }
            return "developer:fixture"
        }
        let archive = try LoomPluginArchive.export(files: package.files, sign: {
            LoomPluginSignature(keyID: LoomPluginInstallTrust.developerKeyID, signature: try key.signature(for: $0))
        })
        try archive.archive.write(to: root.appendingPathComponent("fixture.loomplugin"))

        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root.appendingPathComponent("registry"), store: { store })
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 10, y: 10, width: 600, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: root.appendingPathComponent("panels.json"), theme: { .light },
                                            compile: { _, _, _ in try XCTUnwrap(package.document("main")) }, trust: trust, localize: { key in
            ["Plugins.Title": "Plugins", "Plugins.InstallTitle": "Install %@?", "Plugins.AllowPermission": "Allow %@ to use this permission?"][key] ?? key
        }, dock: { _, _ in true })
        defer { interface.dismiss() }
        func consent(_ heading: String) -> LoomView? {
            descendantLoomViews(app.windows).first {
                $0.onEmit != nil && $0.runtime.value(of: "heading")?.asString == heading
            }
        }
        func grantSelections(_ view: LoomView) -> [Value]? {
            view.runtime.value(of: "grants")?.asList?.compactMap {
                guard case let .record(fields) = $0 else { return nil }
                return fields["allowed"]
            }
        }
        interface.show()
        interface.install(root.appendingPathComponent("fixture.loomplugin"))
        XCTAssertTrue(waitFor { consent("Install Example?") != nil })
        let id = package.manifest.id
        XCTAssertNil(registry.record(id))
        let sheet = try XCTUnwrap(consent("Install Example?"))
        let unchecked = sheet.runtime.value(of: "grants")
        XCTAssertEqual(grantSelections(sheet), [.bool(false), .bool(false)])
        sheet.onEmit?("grant", [.string("notifications")])
        sheet.onEmit?("accept", [])
        XCTAssertNotEqual(sheet.runtime.value(of: "grants"), unchecked)
        XCTAssertEqual(grantSelections(sheet), [.bool(true), .bool(false)])
        XCTAssertNil(registry.record(id))
        sheet.onEmit?("cancel", [])
        XCTAssertTrue(waitFor { consent("Install Example?") == nil })

        try install(package, into: registry, grants: ["store"])
        var grantResult: Bool?
        runtime.requestGrant(id, grant: "notifications") { grantResult = $0 }
        let grantSheet = try XCTUnwrap(consent("Allow Example to use this permission?"))
        XCTAssertEqual(grantSelections(grantSheet), [.bool(false)])
        grantSheet.onEmit?("toggle", [.string("notifications")])
        XCTAssertEqual(grantSelections(grantSheet), [.bool(true)])
        grantSheet.onEmit?("accept", [])
        XCTAssertNil(grantResult)
        XCTAssertEqual(registry.record(id)?.grants, ["store"])
        grantSheet.onEmit?("cancel", [])
        XCTAssertTrue(waitFor { grantResult == false })

        let manager = try XCTUnwrap(app.windows.first { $0.isVisible && $0.title == "Plugins" }?.contentView as? LoomView)
        manager.onEmit?("toggleGrant", [.string(id), .string("store")])
        XCTAssertEqual(registry.record(id)?.grants, [])
        XCTAssertEqual(registry.record(id)?.enabled, true)
        manager.onEmit?("toggleGrant", [.string(id), .string("notifications")])
        XCTAssertEqual(registry.record(id)?.grants, ["notifications"])
        manager.onEmit?("enable", [.string(id)])
        XCTAssertEqual(registry.record(id)?.enabled, false)
    }

    func testCrashRecoveryQuarantinesOnlyTheRecordedVersion() throws {
        let root = try scratch()
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        let package = try LoomPluginPackage(files: files())
        try install(package, into: registry)
        try registry.beginExecution(package.manifest.id)
        let warned = try LoomPluginRegistry(root: root, store: { store })
        XCTAssertEqual(warned.record(package.manifest.id)?.enabled, true)
        XCTAssertEqual(warned.record(package.manifest.id)?.notice, LoomPluginRegistry.crashWarning)
        try warned.beginExecution(package.manifest.id)
        let recovered = try LoomPluginRegistry(root: root, store: { store })
        XCTAssertEqual(recovered.record(package.manifest.id)?.enabled, false)
        XCTAssertEqual(recovered.record(package.manifest.id)?.notice, LoomPluginRegistry.crashStop)
        let clean = try LoomPluginRegistry(root: root, store: { store }, previousRunCrashed: false)
        XCTAssertEqual(clean.record(package.manifest.id)?.enabled, false)
        try clean.setEnabled(true, plugin: package.manifest.id)
        try clean.beginExecution(package.manifest.id)
        XCTAssertEqual(try LoomPluginRegistry(root: root, store: { store }, previousRunCrashed: false).record(package.manifest.id)?.enabled, true)
        let recoveredAgain = try LoomPluginRegistry(root: root, store: { store })
        try recoveredAgain.setEnabled(true, plugin: package.manifest.id)
        try recoveredAgain.beginExecution(package.manifest.id)
        recoveredAgain.endExecution(package.manifest.id)
        XCTAssertEqual(try LoomPluginRegistry(root: root, store: { store }).record(package.manifest.id)?.enabled, true)
    }

    func testTimerNewMessageAndSuspension() throws {
        let program = """
        import store
        state context = [:]
        on invoke(input) {
            emit("invoked", input.point, input.messageId ?? "tick")
            store.set(input.point, input.messageId ?? "tick")
        }
        Text("Background")
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["store", "messages.read"], entries: [entry(.timer), entry(.newMessage)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let timer = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first)
        runtime.setBackgroundSuspended(true)
        runtime.runBackground(timer, context: .timer)
        runtime.newMessage(message)
        XCTAssertNil(registry.storeSession(package.manifest.id).get("timer"))
        runtime.setBackgroundSuspended(false)
        runtime.confirmLocalWrite = { _, _, _ in XCTFail("A background write opened a confirmation sheet") }
        let timerSession = try runtime.open(timer, context: .timer)
        timerSession.run {}
        XCTAssertEqual(timerSession.recentEvents.first(where: { $0.name == "invoked" })?.args, [.string("timer"), .string("tick")])
        let messageItem = try XCTUnwrap(runtime.contributions(.newMessage(message)).first)
        let messageSession = try runtime.open(messageItem, context: .newMessage(message))
        messageSession.run {}
        XCTAssertEqual(messageSession.recentEvents.first(where: { $0.name == "invoked" })?.args, [.string("newMessage"), .string(message.id)])
        XCTAssertNil(registry.storeSession(package.manifest.id).get("timer"))
        XCTAssertNil(registry.storeSession(package.manifest.id).get("newMessage"))
        runtime.setAvailable(false)
        XCTAssertThrowsError(try runtime.open(timer, context: .timer))
    }

    func testBackgroundHandlerReceivesAsynchronousReadBeforeFinishing() throws {
        let program = """
        import telegram
        import store
        state contacts = nil from telegram.contacts.list()
        on invoke(input) {}
        on change(slot) {
            if slot == "contacts" && contacts != nil { emit("count", contacts.count) }
        }
        Text("Background")
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["contacts.read", "store"], entries: [entry(.timer)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let backend = DeferredContactRead()
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        let timer = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first)
        let session = try runtime.open(timer, context: .timer)
        var finished = false
        session.run { finished = true }
        XCTAssertFalse(finished)
        backend.reply?(.list([.string("Ada")]))
        pump()
        XCTAssertTrue(finished)
        XCTAssertEqual(session.recentEvents.first(where: { $0.name == "count" })?.args, [.int(1)])
    }

    func testOversizedTelegramReadIsSkippedWithoutDisablingThePlugin() throws {
        _ = NSApplication.shared
        let program = """
        import telegram
        state contacts = [] from telegram.contacts.list()
        Text("Limited")
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["contacts.read"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let mock = ReadBackend()
        mock.reply = .string(String(repeating: "x", count: LoomPluginLimits.telegramResponseBytes + 1))
        let runtime = LoomPluginRuntime(registry: registry, backend: { mock }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let first = try runtime.open(item, context: .settings)
        let sibling = try runtime.open(item, context: .settings)
        XCTAssertNotNil(first.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 200, height: 100)))
        pump()
        XCTAssertEqual(registry.record(package.manifest.id)?.enabled, true)
        XCTAssertTrue(registry.record(package.manifest.id)?.notice?.contains("fewer items") == true)
        XCTAssertTrue(sibling.active)
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "Media(\"privateControl\")")))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: Array(repeating: "Text(\"item\")", count: LoomPluginBudget.initial.nodes + 1).joined(separator: "\n"))))
    }

    func testPanelHeaderUsesTheInterfaceLocalizer() throws {
        _ = NSApplication.shared
        let root = try scratch()
        let package = try LoomPluginPackage(files: files(entries: [entry(.floatingPanel)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let input = LoomPluginContext.floatingPanel(peer)
        let item = try XCTUnwrap(runtime.contributions(input).first)
        let window = NSWindow(contentRect: NSRect(x: 30, y: 30, width: 820, height: 580), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let slot = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        let panels = LoomPluginPanels(parent: window, persistence: root.appendingPathComponent("panels.json"), theme: { .light },
                                      localize: { "Localized " + $0 }, dock: { content, _ in
            if let content { slot.addSubview(content) }
            return true
        })
        let id = try panels.open(item, session: runtime.open(item, context: input), docked: true)
        defer { panels.close(id) }
        func label(_ element: Element) -> String? {
            if !element.style.text.isEmpty { return element.style.text }
            return element.children.lazy.compactMap(label).first
        }
        func headerTitle(_ elementID: String) throws -> String? {
            let body = try XCTUnwrap(panels.dockedView)
            let header = try XCTUnwrap(body.subviews.compactMap { $0 as? LoomView }.first { $0.element(id: elementID) != nil })
            header.updateNow()
            return try label(XCTUnwrap(header.element(id: elementID)))
        }
        XCTAssertEqual(try headerTitle("dock"), "Localized Plugins.Panel.Undock")
        XCTAssertEqual(try headerTitle("close"), "Localized Plugins.Close")
        panels.updateTheme()
        XCTAssertEqual(try headerTitle("dock"), "Localized Plugins.Panel.Undock")
    }

    func testPanelsCanDockUndockAndRestorePlacement() throws {
        _ = NSApplication.shared
        let root = try scratch()
        let package = try LoomPluginPackage(files: files(entries: [entry(.floatingPanel)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root, store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let input = LoomPluginContext.floatingPanel(peer)
        let item = try XCTUnwrap(runtime.contributions(input).first)
        let window = NSWindow(contentRect: NSRect(x: 30, y: 30, width: 820, height: 580), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let placement = root.appendingPathComponent("panels.json")
        let slot = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 500))
        let dock: LoomPluginPanels.Dock = { content, _ in
            for view in slot.subviews { view.removeFromSuperview() }
            if let content { content.frame = slot.bounds; slot.addSubview(content) }
            return true
        }
        let panels = LoomPluginPanels(parent: window, persistence: placement, theme: { .light }, dock: dock)
        let first = try panels.open(item, session: runtime.open(item, context: input))
        let second = try panels.open(item, session: runtime.open(item, context: input))
        XCTAssertEqual(panels.count, 2)
        XCTAssertTrue(panels.setDocked(first, true))
        XCTAssertTrue(panels.dockedView?.superview === slot)
        XCTAssertTrue(panels.setDocked(second, true))
        XCTAssertFalse(try XCTUnwrap(panels.placement(first)).docked)
        XCTAssertTrue(panels.setDocked(second, false))
        XCTAssertTrue(slot.subviews.isEmpty)
        panels.close(second)
        panels.setPinned(true, id: first)
        panels.setCollapsed(true, id: first)
        let saved = try XCTUnwrap(panels.placement(first))
        panels.close(first)
        let restoredPanels = LoomPluginPanels(parent: window, persistence: placement, theme: { .dark }, dock: dock)
        let restored = try restoredPanels.open(item, session: runtime.open(item, context: input))
        XCTAssertEqual(restoredPanels.placement(restored), saved)
        restoredPanels.close(restored)
    }

    func testWriteRequiresAppRenderedConfirmationSheetAndCannotAutoConfirm() throws {
        let app = NSApplication.shared
        let root = try scratch()
        let program = """
        import telegram
        state context = [:]
        state status = ""
        state errCode = ""
        state undoToken = ""
        on sendNow() {
            try {
                let res = await telegram.write.sendText("peer:0:42", "Exact preview body")
                status = res.status
                undoToken = res.undoToken ?? ""
            } catch err {
                errCode = err.code
            }
        }
        Text(status)
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["messages.read"])))
        let package = try LoomPluginPackage(files: files(source: program, grants: ["messages.write"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: root.appendingPathComponent("reg"), store: { store })
        try install(package, into: registry, grants: [])
        let engine = TelegramMockEngine(preset: .standard)
        let beforeCount = engine.messages(in: "peer:0:42").count
        let runtime = LoomPluginRuntime(registry: registry, backend: { engine }, writeBackend: { engine }, isPeerVisible: { _ in true })
        let window = NSWindow(contentRect: NSRect(x: 20, y: 20, width: 640, height: 500), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let interface = LoomPluginInterface(runtime: runtime, parent: window, placementFile: root.appendingPathComponent("panels.json"), theme: { .light }, dock: { _, _ in true })
        defer { interface.dismiss() }

        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 260, height: 140)))
        XCTAssertTrue(view.handle("sendNow"))
        pump()
        XCTAssertEqual(view.runtime.value(of: "errCode"), .string("ERR_PERMISSION_DENIED"))
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, beforeCount)

        try registry.allow("messages.write", plugin: package.manifest.id, digest: package.digest)
        func confirmSheet() -> LoomView? {
            descendantLoomViews(app.windows).first {
                $0.onEmit != nil && $0.runtime.value(of: "heading")?.asString == "Send Message"
            }
        }

        XCTAssertTrue(view.handle("sendNow"))
        XCTAssertTrue(waitFor { confirmSheet() != nil })
        let firstSheet = try XCTUnwrap(confirmSheet())
        XCTAssertEqual(firstSheet.runtime.trust, .app)
        XCTAssertEqual(firstSheet.runtime.value(of: "preview"), .string("Exact preview body"))
        XCTAssertEqual(firstSheet.runtime.value(of: "permission"), .string("messages.write"))
        firstSheet.onEmit?("cancel", [])
        XCTAssertTrue(waitFor { view.runtime.value(of: "status") == .string("cancelled") })
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, beforeCount)

        let runtime2 = LoomPluginRuntime(registry: registry, backend: { engine }, writeBackend: { engine }, isPeerVisible: { _ in true })
        let sessionNoConfirmer = try runtime2.open(item, context: .settings)
        let viewNoConfirmer = try XCTUnwrap(sessionNoConfirmer.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 260, height: 140)))
        XCTAssertTrue(viewNoConfirmer.handle("sendNow"))
        pump()
        XCTAssertEqual(viewNoConfirmer.runtime.value(of: "errCode"), .string("ERR_CONFIRMATION_UNAVAILABLE"))
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, beforeCount)

        runtime2.confirmWrite = { proposal, authority, completion in
            completion(proposal.approve(hostAuthority: authority))
        }
        XCTAssertTrue(viewNoConfirmer.handle("sendNow"))
        XCTAssertTrue(waitFor { viewNoConfirmer.runtime.value(of: "status") == .string("executed") })
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, beforeCount + 1)
        XCTAssertEqual(engine.messages(in: "peer:0:42").last?.text, "Exact preview body")
        XCTAssertNotEqual(viewNoConfirmer.runtime.value(of: "undoToken"), .string(""))
        XCTAssertTrue(registry.journal(package.manifest.id).contains { $0.allowed && $0.operation == "telegram.write.sendText" })

        let interface2 = LoomPluginInterface(runtime: runtime2, parent: window, placementFile: root.appendingPathComponent("panels2.json"), theme: { .light }, dock: { _, _ in true })
        defer { interface2.dismiss() }
        XCTAssertTrue(viewNoConfirmer.handle("sendNow"))
        XCTAssertTrue(waitFor { confirmSheet() != nil })
        let approveSheet = try XCTUnwrap(confirmSheet())
        approveSheet.onEmit?("confirm", [])
        pump()
        XCTAssertNotNil(confirmSheet())
        XCTAssertEqual(engine.messages(in: "peer:0:42").count, beforeCount + 1)
        approveSheet.onEmit?("cancel", [])
        XCTAssertTrue(waitFor { viewNoConfirmer.runtime.value(of: "status") == .string("cancelled") })
    }

    func testBackgroundEventPointsFilterAndHideHiddenPeers() throws {
        let program = """
        import plugin
        state context = [:]
        on invoke(input) {
            let shown = await plugin.notify(input.point + ":" + input.event.kind)
        }
        Text("BG")
        """
        var mentionEntry = entry(.newMessage, id: "mentions")
        mentionEntry["filter"] = "mentions"
        let reactionEntry = entry(.reaction, id: "reactions")
        let package = try LoomPluginPackage(files: files(source: program, grants: ["notifications", "messages.read"], entries: [mentionEntry, reactionEntry]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let hidden = LoomPluginPeer(namespace: 0, id: 999)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { $0 != hidden })

        var seconds = 100.0
        runtime.nowProvider = { Date(timeIntervalSince1970: seconds) }
        var notices: [String] = []
        runtime.showNotification = { _, text in notices.append(text) }

        let hiddenMsg = Value.record(["id": .string("message:0:999:0:1"), "peerId": .string(hidden.id), "text": .string("@me secret")])
        let hiddenEvent = TelegramEvent(
            kind: .newMessage, timestamp: 100,
            peerId: TelegramReadPeerID(hidden.id),
            messageId: TelegramReadMessageID("message:0:999:0:1"),
            payload: TelegramEventRecords.newMessage(timestamp: 100, peerId: hidden.id, messageId: "message:0:999:0:1", message: hiddenMsg, isMention: true),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: true, text: "@me secret")
        )
        runtime.dispatchEvent(hiddenEvent)
        XCTAssertTrue(notices.isEmpty)

        let plainMsg = Value.record(["id": .string(message.id), "peerId": .string(peer.id), "text": .string("plain")])
        let nonMention = TelegramEvent(
            kind: .newMessage, timestamp: 101,
            peerId: TelegramReadPeerID(peer.id),
            messageId: TelegramReadMessageID(message.id),
            payload: TelegramEventRecords.newMessage(timestamp: 101, peerId: peer.id, messageId: message.id, message: plainMsg),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: false, text: "plain")
        )
        runtime.dispatchEvent(nonMention)
        XCTAssertTrue(notices.isEmpty)

        let mentionMsg = Value.record(["id": .string(message.id), "peerId": .string(peer.id), "text": .string("@me ping")])
        let mention = TelegramEvent(
            kind: .newMessage, timestamp: 102,
            peerId: TelegramReadPeerID(peer.id),
            messageId: TelegramReadMessageID(message.id),
            payload: TelegramEventRecords.newMessage(timestamp: 102, peerId: peer.id, messageId: message.id, message: mentionMsg, isMention: true),
            metadata: TelegramEventMetadata(isIncoming: true, isMention: true, text: "@me ping")
        )
        runtime.dispatchEvent(mention)
        XCTAssertTrue(waitFor { notices == ["newMessage:newMessage"] })
        pump()
        seconds += 31

        let reaction = TelegramEvent(
            kind: .reaction, timestamp: 103,
            peerId: TelegramReadPeerID(peer.id),
            messageId: TelegramReadMessageID(message.id),
            payload: TelegramEventRecords.reaction(timestamp: 103, peerId: peer.id, messageId: message.id, reactions: .list([]), added: .list([.string("🔥")]))
        )
        runtime.dispatchEvent(reaction)
        XCTAssertTrue(waitFor { notices == ["newMessage:newMessage", "reaction:reaction"] })
    }

    func testSharedHubDeduplicatesLiveSubscriptionsAcrossPlugins() throws {
        _ = NSApplication.shared
        let program = """
        import telegram
        state contacts = [] from telegram.contacts.list()
        Text("\\(contacts.count)")
        """
        let p1 = try LoomPluginPackage(files: files(id: "org.example.one", source: program, grants: ["contacts.read"]))
        let p2 = try LoomPluginPackage(files: files(id: "org.example.two", source: program, grants: ["contacts.read"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(p1, into: registry)
        try install(p2, into: registry)
        let mock = ReadBackend()
        mock.reply = .list([.record(["id": .string("peer:0:42"), "title": .string("Ada")])])
        let runtime = LoomPluginRuntime(registry: registry, backend: { mock }, isPeerVisible: { _ in true })
        let items = runtime.contributions(LoomPluginPoint.settings)
        XCTAssertEqual(items.count, 2)
        let s1 = try runtime.open(items[0], context: .settings)
        let s2 = try runtime.open(items[1], context: .settings)
        let v1 = try XCTUnwrap(s1.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 200, height: 100)))
        let v2 = try XCTUnwrap(s2.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 200, height: 100)))
        XCTAssertEqual(mock.reads.count, 1)
        XCTAssertEqual(runtime.sharedHub.metrics.dedupeHits, 1)
        XCTAssertEqual(v1.runtime.value(of: "contacts")?.asList?.count, 1)
        XCTAssertEqual(v2.runtime.value(of: "contacts")?.asList?.count, 1)
        s1.cancel()
        XCTAssertEqual(mock.cancels, 0)
        s2.cancel()
        XCTAssertEqual(mock.cancels, 1)
    }

    func testSmartAssistantExamplePluginValidatesAndRuns() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("tools/loom-plugins/smart-assistant")
        let package = try LoomPluginPackage(folder: folder, development: true)
        XCTAssertEqual(package.manifest.id, "org.example.smart-assistant")
        XCTAssertTrue(package.manifest.requestedGrants.contains("messages.write"))
        XCTAssertTrue(package.manifest.requestedGrants.contains("chats.write"))
    }

    func testPluginChartsSearchFieldTimePickerAndForegroundTimers() throws {
        _ = NSApplication.shared
        let program = """
        import time
        state query = ""
        state clock = ["hours": 9, "minutes": 30, "seconds": nil]
        state now = 0 from time.now(1000, false)
        state debounced = ""
        state range = [0.0, 1.0]
        state visible = ["y0"]
        state days = [1794873600, 1794960000]
        state series = [["id": "y0", "name": "Messages", "color": "#3497ED", "darkColor": "#3E88F7", "values": [4, 7]]]
        on runDebounce(text) {
            debounce("q", 0.02) { debounced = text }
        }
        VStack(spacing: 8) {
            SearchField("Search", text: $query)
            TimePicker(time: clock).frame(width: 120, height: 30)
            ScrollView(.horizontal) { HStack { Text("Chip") } }.frame(height: 24)
            Chart(type: .bars, series: series, x: days, range: $range, visible: $visible).frame(height: 140)
            ChartPreview(type: .bars, series: series, x: days, range: $range, visible: $visible).frame(height: 36)
            ChartLegend(series: series, visible: $visible)
        }
        """
        let package = try LoomPluginPackage(files: files(source: program))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 360, height: 420)))
        XCTAssertGreaterThan(view.runtime.value(of: "now")?.asDouble ?? 0, 0)
        XCTAssertTrue(view.handle("runDebounce", [.string("loom")]))
        XCTAssertTrue(waitFor { view.runtime.value(of: "debounced") == .string("loom") })
        session.cancel()

        let bgTimerProgram = """
        state context = [:]
        on invoke(input) { after(0.05) {} }
        Text("Background")
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: bgTimerProgram, entries: [entry(.timer)])))
    }

    func testPluginConfirmActionAttributionAndBackgroundRejection() throws {
        _ = NSApplication.shared
        let program = """
        import plugin
        state context = [:]
        state confirmed = "idle"
        on act() {
            try {
                let ok = await plugin.confirm("Mark read", "Mark 3 mentions read?", "Mark Read", false)
                confirmed = ok ? "yes" : "no"
            } catch err {
                confirmed = "err:" + err
            }
        }
        on invoke(input) {
            if input.point == "timer" {
                try {
                    let ok = await plugin.confirm("Bad", "Background confirm")
                    confirmed = ok ? "yes" : "no"
                } catch err {
                    confirmed = "err:" + err
                }
            }
        }
        Text(confirmed)
        """
        let package = try LoomPluginPackage(files: files(source: program, entries: [entry(.settings), entry(.timer)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        var seen: [(String, String, String)] = []
        var replyValue = true
        runtime.confirmAction = { record, title, message, button, _, done in
            seen.append((record.manifest.name, title, button))
            done(replyValue)
        }
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 120)))
        XCTAssertTrue(view.handle("act"))
        XCTAssertTrue(waitFor { view.runtime.value(of: "confirmed") == .string("yes") })
        XCTAssertEqual(seen.first?.0, "Example")
        XCTAssertEqual(seen.first?.1, "Mark read")
        XCTAssertEqual(seen.first?.2, "Mark Read")
        replyValue = false
        XCTAssertTrue(view.handle("act"))
        XCTAssertTrue(waitFor { view.runtime.value(of: "confirmed") == .string("no") })
        session.cancel()

        let timer = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first)
        let bgSession = try runtime.open(timer, context: .timer)
        var done = false
        bgSession.run { done = true }
        XCTAssertTrue(waitFor { done })
        XCTAssertEqual(seen.count, 2)
    }

    func testPluginGrantsSourceReactsToRuntimeGrantChanges() throws {
        _ = NSApplication.shared
        let program = """
        import plugin
        state grants = [] from plugin.grants()
        state granted = false
        on ask() { granted = await plugin.request("store") }
        Text(contains(grants, "store") ? "allowed" : "denied")
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["store"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry, grants: [])
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        runtime.requestPermission = { _, _, done in done(true) }
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 100)))
        XCTAssertEqual(view.runtime.value(of: "grants"), .list([]))
        XCTAssertTrue(view.handle("ask"))
        XCTAssertTrue(waitFor { view.runtime.value(of: "grants") == .list([.string("store")]) })
        session.cancel()
    }

    func testDynamicChatListBadgePerPeerAndPrivacyEnforcement() throws {
        _ = NSApplication.shared
        let program = """
        import plugin
        state context = [:]
        on mark(peerId, label) { plugin.setBadge(peerId, label) }
        Text("Badge")
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["chats.read"], entries: [entry(.settings)])))
        let package = try LoomPluginPackage(files: files(source: program, grants: ["chats.read"], entries: [entry(.chatListBadge), entry(.sidePanel)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let hiddenPeer = LoomPluginPeer(namespace: 0, id: 99)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { $0 != hiddenPeer })
        var allow: ((Bool) -> Void)?
        runtime.confirmLocalWrite = { _, _, complete in allow = complete }
        let item = try XCTUnwrap(runtime.contributions(.sidePanel(peer)).first)
        let session = try runtime.open(item, context: .sidePanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 100)))
        XCTAssertEqual(runtime.badgeTitle(for: peer), "Example")
        XCTAssertTrue(view.handle("mark", [.string(peer.id), .string("3 unread")]))
        XCTAssertTrue(waitFor { allow != nil })
        XCTAssertEqual(runtime.badgeTitle(for: peer), "Example")
        allow?(true)
        allow = nil
        XCTAssertEqual(runtime.badgeTitle(for: peer), "3 unread")
        XCTAssertNil(runtime.badgeTitle(for: LoomPluginPeer(namespace: 0, id: 43)))
        XCTAssertTrue(view.handle("mark", [.string(hiddenPeer.id), .string("secret")]))
        pump()
        XCTAssertNil(allow)
        XCTAssertNil(runtime.badgeTitle(for: hiddenPeer))
        XCTAssertTrue(view.handle("mark", [.string(peer.id), .string("")]))
        XCTAssertTrue(waitFor { allow != nil })
        allow?(true)
        XCTAssertNil(runtime.badgeTitle(for: peer))
        session.cancel()
    }

    func testPluginLocalizationPluralRulesAndThemePreservation() throws {
        _ = NSApplication.shared
        let program = """
        state n = 2
        VStack {
            Text(l10n("Title")).id("title")
            Text(l10nPlural("Items", n)).id("plural")
        }
        """
        var members = try files(source: program, entries: [entry(.floatingPanel)])
        members["l10n/en.json"] = Data(#"{"Title":"Reading List","Items_one":"%d item","Items_other":"%d items"}"#.utf8)
        members["l10n/ru.json"] = Data(#"{"Title":"Список чтения","Items_one":"%d запись","Items_few":"%d записи","Items_many":"%d записей","Items_other":"%d записей"}"#.utf8)
        let package = try LoomPluginPackage(files: members)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first)
        let session = try runtime.open(item, context: .floatingPanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "ru"), frame: NSRect(x: 0, y: 0, width: 280, height: 140)))
        XCTAssertEqual(view.element(id: "title")?.style.text, "Список чтения")
        XCTAssertEqual(view.element(id: "plural")?.style.text, "2 записи")
        view.publish("n", .int(5))
        view.updateNow()
        XCTAssertEqual(view.element(id: "plural")?.style.text, "5 записей")
        view.update(theme: session.uiContext(theme: .dark))
        view.updateNow()
        XCTAssertEqual(view.element(id: "title")?.style.text, "Список чтения")
        XCTAssertEqual(view.element(id: "plural")?.style.text, "5 записей")
        session.cancel()

        runtime.appLocale = { Locale(identifier: "ru") }
        let panel = try runtime.open(item, context: .floatingPanel(peer))
        let followed = try XCTUnwrap(panel.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 280, height: 140)))
        XCTAssertEqual(followed.element(id: "title")?.style.text, "Список чтения", "a panel without an explicit locale follows Telegram's language, not the system's")
        panel.cancel()
    }

    func testNavigationAndClipboardBrokersAndSecurity() throws {
        _ = NSApplication.shared
        let program = """
        import plugin
        state context = [:]
        state openedChat = false
        state openedHidden = true
        state openedSecret = true
        state openedHttps = false
        state openedLocal = true
        state openedLoop = true
        on navVisible { openedChat = await plugin.openChat("peer:0:42", "message:0:42:0:7") }
        on navHidden { openedHidden = await plugin.openChat("peer:0:99") }
        on navSecret { openedSecret = await plugin.openChat("peer:3:1") }
        on urlHttps { openedHttps = await plugin.openURL("https://core.telegram.org/loom") }
        on urlLocal { openedLocal = await plugin.openURL("https://localhost/secret") }
        on urlLoop { openedLoop = await plugin.openURL("tg://plugin?id=org.example.demo&route=open") }
        state rawURL = ""
        on selectedURL(url) { rawURL = url }
        on openSelected { openedHttps = await plugin.openURL(rawURL) }
        on copy(s) { plugin.copyText(s) }
        on timeCopy { after(0.01) { plugin.copyText("timer") } }
        VStack {
            Button("Copy") { plugin.copyText("hello") }.id("copy")
            Button("Deferred") { after(0.01) { plugin.copyText("deferred") } }.id("deferred")
            Button("Resume") {
                let opened = await plugin.openChat("peer:0:42")
                plugin.copyText("resumed")
            }.id("resume")
        }
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: [], entries: [entry(.floatingPanel)])))
        let package = try LoomPluginPackage(files: files(source: program, grants: ["messages.read", "links:core.telegram.org", "links:example.com", "clipboard"],
                                                         entries: [entry(.floatingPanel)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let hidden = LoomPluginPeer(namespace: 0, id: 99)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { $0 != hidden })
        var navigated: [(LoomPluginPeer, LoomPluginMessage?)] = []
        runtime.openChatAction = { peer, msg in navigated.append((peer, msg)); return true }
        var promptedURLs: [URL] = []
        var openedURLs: [URL] = []
        var approveURL: ((Bool) -> Void)?
        runtime.openURLAction = { _, url, done in promptedURLs.append(url); approveURL = done }
        runtime.openApprovedURL = { url, call in openedURLs.append(url); call.reply(.bool(true)) }
        var copied: [String] = []
        runtime.copyTextAction = { text in copied.append(text); return true }

        let item = try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first)
        let session = try runtime.open(item, context: .floatingPanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 120)))

        XCTAssertTrue(view.handle("navVisible"))
        XCTAssertTrue(view.handle("navHidden"))
        XCTAssertTrue(view.handle("navSecret"))
        XCTAssertTrue(view.handle("urlHttps"))
        XCTAssertTrue(waitFor { approveURL != nil })
        XCTAssertTrue(openedURLs.isEmpty)
        approveURL?(true)
        approveURL = nil
        XCTAssertTrue(view.handle("urlLocal"))
        XCTAssertTrue(view.handle("urlLoop"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        view.updateNow()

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

        XCTAssertTrue(view.handle("copy", [.string("scripted")]))
        XCTAssertTrue(view.handle("timeCopy"))
        let button = try XCTUnwrap(view.element(id: "copy"))
        XCTAssertTrue(view.automationTap(button))
        for id in ["deferred", "resume"] {
            let deferred = try XCTUnwrap(view.element(id: id))
            view.runtime.perform(action: try XCTUnwrap(deferred.style.onTap), on: deferred, directInput: true)
        }
        pump(0.05)
        XCTAssertTrue(copied.isEmpty)
        let action = try XCTUnwrap(button.style.onTap)
        view.runtime.perform(action: action, on: button, directInput: true)
        view.runtime.perform(action: action, on: button, directInput: true)
        XCTAssertEqual(copied, ["hello"])

        for raw in ["file:///tmp/a", "custom://example.com/foo", "https://name@example.com", "tg://plugin?id=org.example.demo&route=open",
                    "tg:resolve?domain=help", "tg://resolve:80?domain=help", "tg://resolve?domain=help#start", "tg://user:pw@resolve?domain=help",
                    "tg://" + String(repeating: "a", count: 33), "tg://re%20solve?domain=help", "tg://resolve\\x?domain=help"] {
            XCTAssertNil(LoomPluginRuntime.validatedExternalURL(raw), raw)
        }
        for raw in ["http://example.com", "tg://resolve?domain=help", "tg://resolve?domain=help&start=1", "tg://join?invite=AbC_1",
                    "tg://settings/privacy", "tg://msg_url?url=https%3A%2F%2Fexample.com", "tg://addstickers?set=Animals", "https://t.me/durov/1"] {
            XCTAssertNotNil(LoomPluginRuntime.validatedExternalURL(raw), raw)
        }
        XCTAssertTrue(view.handle("selectedURL", [.string("https://other.example.com/denied")]))
        XCTAssertTrue(view.handle("openSelected"))
        pump(0.05)
        XCTAssertNil(approveURL)
        XCTAssertTrue(view.handle("selectedURL", [.string("http://example.com/late")]))
        XCTAssertTrue(view.handle("openSelected"))
        XCTAssertTrue(waitFor { approveURL != nil })
        session.cancel()
        approveURL?(true)
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["https://core.telegram.org/loom"])

        let clipboardRead = "import plugin\nText(plugin.readClipboard())"
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: clipboardRead)))
    }

    func testTelegramLinksPassTheAppPolicyBeforeTheSheet() throws {
        _ = NSApplication.shared
        let program = """
        import plugin
        state context = [:]
        state last = true
        on open(url) { last = await plugin.openURL(url) }
        Text("Links")
        """
        let package = try LoomPluginPackage(files: files(source: program, grants: ["links:telegram"], entries: [entry(.floatingPanel)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        var prompted: [String] = []
        var opened: [String] = []
        var approve: ((Bool) -> Void)?
        runtime.openURLAction = { _, url, done in prompted.append(url.absoluteString); approve = done }
        runtime.openApprovedURL = { url, call in opened.append(url.absoluteString); call.reply(.bool(true)) }
        let item = try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first)
        let session = try runtime.open(item, context: .floatingPanel(peer))
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 120)))

        XCTAssertTrue(view.handle("open", [.string("tg://join?invite=abc")]))
        pump(0.05)
        view.updateNow()
        XCTAssertTrue(prompted.isEmpty)
        XCTAssertEqual(view.runtime.value(of: "last"), .bool(false))

        runtime.telegramLinkAllowed = { !$0.absoluteString.contains("proxy") }
        XCTAssertTrue(view.handle("open", [.string("tg://proxy?server=a.example&port=443&secret=00")]))
        XCTAssertTrue(view.handle("open", [.string("https://example.com/page")]))
        pump(0.05)
        XCTAssertTrue(prompted.isEmpty)

        for link in ["https://t.me/durov", "tg://join?invite=abc", "tg://settings/privacy"] {
            XCTAssertTrue(view.handle("open", [.string(link)]))
            XCTAssertTrue(waitFor { approve != nil })
            approve?(true)
            approve = nil
            pump(0.05)
        }
        view.updateNow()
        XCTAssertEqual(prompted, ["https://t.me/durov", "tg://join?invite=abc", "tg://settings/privacy"])
        XCTAssertEqual(opened, prompted)
        XCTAssertEqual(view.runtime.value(of: "last"), .bool(true))
        session.cancel()
    }

    func testOpenPanelPayloadWidgetSizeAndReinvoke() throws {
        _ = NSApplication.shared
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

        let manifest = LoomPluginManifest(
            format: 1, id: "org.example.payload", name: "Payload Demo", version: .initial, author: "Author",
            minimumEngineVersion: .initial,
            documents: ["widget": "documents/widget.loom", "panel": "documents/panel.loom"],
            permissions: [LoomPluginManifest.Permission(id: "messages.read", required: false, reason: "Read messages.")],
            extensions: [
                LoomPluginManifest.Entry(id: "widget", point: .widget, document: "widget", title: "Widget", size: .compact),
                LoomPluginManifest.Entry(id: "panel", point: .floatingPanel, document: "panel", title: "Panel")
            ]
        )
        let members: [String: Data] = [
            "plugin.json": try JSONEncoder().encode(manifest),
            "documents/widget.loom": Data(widgetDoc.utf8),
            "documents/panel.loom": Data(panelDoc.utf8)
        ]
        let package = try LoomPluginPackage(files: members)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let hidden = LoomPluginPeer(namespace: 0, id: 99)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { $0 != hidden })
        var openedPanels: [(LoomPluginContribution, LoomPluginContext)] = []
        runtime.showPanel = { item, ctx in openedPanels.append((item, ctx)) }

        let widgetItem = try XCTUnwrap(runtime.contributions(.widget(peer, size: .compact)).first)
        XCTAssertEqual(widgetItem.widgetSize, .compact)
        let widgetSession = try runtime.open(widgetItem, context: .widget(peer, size: .compact))
        let widgetView = try XCTUnwrap(widgetSession.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 290, height: 156)))
        XCTAssertEqual(field(widgetView.runtime.value(of: "context") ?? .null, "widgetSize"), .string("compact"))

        XCTAssertTrue(widgetView.handle("drill"))
        XCTAssertTrue(widgetView.handle("drillHidden"))
        XCTAssertTrue(widgetView.handle("drillHuge"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(openedPanels.count, 1)

        let (panelItem, panelCtx) = openedPanels[0]
        let panelSession = try runtime.open(panelItem, context: panelCtx)
        let panelView = try XCTUnwrap(panelSession.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 320, height: 240)))
        XCTAssertEqual(panelView.runtime.value(of: "seen"), .string("r-1"))

        panelSession.reinvoke(.floatingPanel(peer, payload: .record(["itemId": .string("r-2")])))
        XCTAssertEqual(panelView.runtime.value(of: "seen"), .string("r-2"))

        panelSession.cancel()
        widgetSession.cancel()
    }

    func testChatInputAccessoryPointAnd64ElementBudget() throws {
        _ = NSApplication.shared
        let okProgram = """
        state context = [:]
        HStack {
            Text(context.inputPrefix ?? "").id("prefix")
        }
        """
        let heavyProgram = """
        state items = [0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31,32,33,34,35,36,37,38,39,40,41,42,43,44,45,46,47,48,49,50,51,52,53,54,55,56,57,58,59,60,61,62,63,64,65,66,67,68,69]
        HStack {
            for i in items key i {
                Text("\\(i)")
            }
        }
        """
        let okPkg = try LoomPluginPackage(files: files(id: "org.example.acc-ok", source: okProgram, grants: ["chats.read"], entries: [entry(.chatInputAccessory)]))
        let heavyPkg = try LoomPluginPackage(files: files(id: "org.example.acc-heavy", source: heavyProgram, grants: ["chats.read"], entries: [entry(.chatInputAccessory)]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(okPkg, into: registry)
        try install(heavyPkg, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })

        let okItem = try XCTUnwrap(runtime.contributions(.chatInputAccessory(peer: peer, prefix: "/ty")).first { $0.pluginID == "org.example.acc-ok" })
        let okSession = try runtime.open(okItem, context: .chatInputAccessory(peer: peer, prefix: "/ty"))
        let okView = try XCTUnwrap(okSession.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 390, height: 44)))
        XCTAssertEqual(okView.element(id: "prefix")?.style.text, "/ty")
        okSession.cancel()

        let heavyItem = try XCTUnwrap(runtime.contributions(.chatInputAccessory(peer: peer, prefix: "")).first { $0.pluginID == "org.example.acc-heavy" })
        let heavySession = try runtime.open(heavyItem, context: .chatInputAccessory(peer: peer, prefix: ""))
        XCTAssertNil(heavySession.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 390, height: 44)))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertEqual(registry.record("org.example.acc-heavy")?.enabled, false)

        let parent = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 480, height: 420), styleMask: [.titled], backing: .buffered, defer: true)
        let interface = LoomPluginInterface(runtime: runtime, parent: parent, placementFile: try scratch().appendingPathComponent("panels.json"),
                                            theme: { .light }, dock: { _, _ in false })
        let handle = try XCTUnwrap(interface.inputAccessory(for: peer, prefix: "/ty"))
        let hostedView = try XCTUnwrap(handle.view as? LoomView)
        handle.updatePrefix("/type")
        XCTAssertTrue(handle.isActive())
        XCTAssertEqual(hostedView.element(id: "prefix")?.style.text, "/type")
        handle.updatePrefix(String(repeating: "名", count: 100))
        XCTAssertEqual(hostedView.element(id: "prefix")?.style.text.utf8.count, 255)
        handle.close()
        XCTAssertFalse(handle.isActive())
    }

    func testHostImageDelegationDownscaleAndPrivacyGuard() throws {
        let cs = CGColorSpaceCreateDeviceRGB()
        let ctx = try XCTUnwrap(CGContext(data: nil, width: LoomPluginLimits.hostImagePixelDimension * 2, height: LoomPluginLimits.hostImagePixelDimension * 2, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: LoomPluginLimits.hostImagePixelDimension * 2, height: LoomPluginLimits.hostImagePixelDimension * 2))
        let bigImage = try XCTUnwrap(ctx.makeImage())

        final class MockHostImages: LoomPluginHostImageProvider {
            let image: CGImage
            var requested: [String] = []
            var receive: ((CGImage?) -> Void)?
            var deferred = false
            init(_ image: CGImage) { self.image = image }
            func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int, completion: @escaping (CGImage?) -> Void) -> LoomImageRequest? {
                let key = handle.key
                requested.append(key)
                if deferred { receive = completion }
                else { completion(image) }
                return nil
            }
        }
        let provider = MockHostImages(bigImage)
        var visible = true
        let images = LoomPluginImages(
            files: [:],
            hostProvider: provider,
            canSeePeer: { visible && $0 == "peer:2:42" },
            allows: { ["chats.read", "gifts.read", "messages.read"].contains($0) }
        )

        XCTAssertTrue(images.handles("peer:2:42"))
        XCTAssertTrue(images.handles("sticker:gift:1"))
        XCTAssertFalse(images.handles("../etc/passwd"))
        XCTAssertFalse(images.handles("photo:/tmp/secret.png"))
        XCTAssertFalse(images.handles("photo:42"))
        XCTAssertFalse(images.handles("sticker:file:///some.png"))

        var loadedPeer: CGImage?
        _ = images.loadImage("peer:2:42", size: CGSize(width: 40, height: 40), scale: 2) { img, _ in loadedPeer = img }
        XCTAssertNotNil(loadedPeer)
        XCTAssertEqual(loadedPeer?.width, LoomPluginLimits.hostImagePixelDimension)
        XCTAssertEqual(loadedPeer?.height, LoomPluginLimits.hostImagePixelDimension)

        var loadedHidden: CGImage?
        _ = images.loadImage("peer:0:99", size: CGSize(width: 40, height: 40), scale: 2) { img, _ in loadedHidden = img }
        XCTAssertNil(loadedHidden)

        var loadedSecret: CGImage?
        _ = images.loadImage("peer:3:1", size: CGSize(width: 40, height: 40), scale: 2) { img, _ in loadedSecret = img }
        XCTAssertNil(loadedSecret)

        var loadedSticker: CGImage?
        _ = images.loadImage("sticker:gift:1", size: CGSize(width: 64, height: 64), scale: 2) { img, _ in loadedSticker = img }
        XCTAssertNotNil(loadedSticker)
        XCTAssertEqual(provider.requested, ["peer:2:42", "sticker:gift:1"])

        provider.deferred = true
        var photoDelivered: CGImage?
        var photoCompleted = false
        let photo = "photo:message:2:42:0:10"
        _ = images.loadImage(photo, size: CGSize(width: 40, height: 40), scale: 2) { image, _ in
            photoDelivered = image
            photoCompleted = true
        }
        XCTAssertEqual(provider.requested.last, photo)
        visible = false
        provider.receive?(bigImage)
        XCTAssertTrue(photoCompleted)
        XCTAssertNil(photoDelivered)
        _ = images.loadImage("peer:2:42", size: CGSize(width: 40, height: 40), scale: 2) { img, _ in loadedPeer = img }
        XCTAssertNil(loadedPeer)
        _ = images.loadImage("photo:message:0:99:0:10", size: CGSize(width: 40, height: 40), scale: 2) { img, _ in loadedHidden = img }
        XCTAssertNil(loadedHidden)
        XCTAssertEqual(provider.requested, ["peer:2:42", "sticker:gift:1", photo])
    }

    func testMicroBatchedNewMessagesAsyncNotifyAndScheduledNotifications() throws {
        _ = NSApplication.shared
        let bgProgram = """
        import plugin
        state context = [:]
        on invoke(input) {
            let shown = await plugin.notify(str(input.batchCount ?? 0))
        }
        Text("")
        """
        let uiProgram = """
        import plugin
        state scheduled = [] from plugin.scheduledNotifications()
        state firstNotify = false
        state secondNotify = true
        state added = false
        state overflow = true
        on ping {
            firstNotify = await plugin.notify("First")
            secondNotify = await plugin.notify("Throttled")
        }
        on sched(id, at, title) {
            added = await plugin.scheduleNotification(id, at, title, "Detail")
        }
        on cancel(id) {
            plugin.cancelNotification(id)
        }
        Text("\\(scheduled.count)")
        """
        let manifest = LoomPluginManifest(
            format: 1, id: "org.example.batch", name: "Batch", version: .initial, author: "Author",
            minimumEngineVersion: .initial,
            documents: ["bg": "documents/bg.loom", "ui": "documents/ui.loom"],
            permissions: [
                LoomPluginManifest.Permission(id: "messages.read", required: false, reason: "Watch messages."),
                LoomPluginManifest.Permission(id: "notifications", required: false, reason: "Notify user.")
            ],
            extensions: [
                LoomPluginManifest.Entry(id: "bg", point: .newMessage, document: "bg", title: "Watcher"),
                LoomPluginManifest.Entry(id: "ui", point: .floatingPanel, document: "ui", title: "Panel")
            ]
        )
        let members: [String: Data] = [
            "plugin.json": try JSONEncoder().encode(manifest),
            "documents/bg.loom": Data(bgProgram.utf8),
            "documents/ui.loom": Data(uiProgram.utf8)
        ]
        let package = try LoomPluginPackage(files: members)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        var nowEpoch = 1_795_300_000
        runtime.nowProvider = { Date(timeIntervalSince1970: TimeInterval(nowEpoch)) }
        var shown: [(String, String)] = []
        runtime.showNotification = { name, text in shown.append((name, text)) }
        var approve = false
        var notificationPreview: [TelegramWritePreviewField] = []
        runtime.confirmLocalWrite = { _, fields, done in
            notificationPreview = fields
            done(approve)
        }

        for i in 1...4 {
            let msg = LoomPluginMessage(peer: peer, namespace: 0, id: Int32(i))
            runtime.newMessage(msg)
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        nowEpoch += 31
        runtime.flushPendingEventBatches()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))

        XCTAssertEqual(shown.map { $0.0 }, ["Plugin · Batch", "Plugin · Batch"])
        XCTAssertEqual(shown.map { $0.1 }, ["1", "3"])
        nowEpoch += 31

        let uiItem = try XCTUnwrap(runtime.contributions(.floatingPanel(peer)).first)
        let uiSession = try runtime.open(uiItem, context: .floatingPanel(peer))
        let uiView = try XCTUnwrap(uiSession.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 120)))
        XCTAssertTrue(uiView.handle("ping"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        uiView.updateNow()
        XCTAssertEqual(uiView.runtime.value(of: "firstNotify"), .bool(true))
        XCTAssertEqual(uiView.runtime.value(of: "secondNotify"), .bool(false))
        XCTAssertEqual(shown.count, 3)
        XCTAssertEqual(shown.last?.0, "Plugin · Batch")

        XCTAssertTrue(uiView.handle("sched", [.string("declined"), .int(nowEpoch + 60), .string("Exact title")]))
        XCTAssertTrue(waitFor { !notificationPreview.isEmpty })
        XCTAssertTrue(registry.scheduledNotifications(plugin: "org.example.batch").isEmpty)
        XCTAssertEqual(notificationPreview.map(\.value).suffix(2), ["Exact title", "Detail"])
        approve = true
        for i in 0..<32 {
            XCTAssertTrue(uiView.handle("sched", [.string("rem-\(i)"), .int(nowEpoch + 60 + i), .string("Remind \(i)")]))
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(registry.scheduledNotifications(plugin: "org.example.batch").count, 32)
        XCTAssertTrue(uiView.handle("sched", [.string("rem-overflow"), .int(nowEpoch + 200), .string("Overflow")]))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        XCTAssertEqual(uiView.runtime.value(of: "added"), .bool(false))

        XCTAssertTrue(uiView.handle("cancel", [.string("rem-1")]))
        XCTAssertTrue(waitFor { registry.scheduledNotifications(plugin: "org.example.batch").count == 31 })

        runtime.setBackgroundSuspended(true)
        nowEpoch += 61
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.last?.1, "Remind 0 — Detail")
        nowEpoch += 2
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.count, 4)
        XCTAssertEqual(registry.scheduledNotifications(plugin: "org.example.batch").first?.id, "rem-2")
        nowEpoch += 28
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.last?.1, "Remind 2 — Detail")
        XCTAssertEqual(shown.last?.0, "Plugin · Batch")

        runtime.setAvailable(false)
        nowEpoch += 500
        runtime.checkDueScheduledNotifications()
        XCTAssertEqual(shown.count, 5)

        try registry.revoke("notifications", plugin: "org.example.batch")
        XCTAssertTrue(registry.scheduledNotifications(plugin: "org.example.batch").isEmpty)
        uiSession.cancel()
    }

    func testLocalStoreMutationsRequireAnExactBatchConfirmationAndCloudIsUnavailable() throws {
        let program = """
        import store
        on save {
            store.set("note", ["hello", "world"])
            store.remove("stale")
        }
        Text("Storage")
        """
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: "import store\nText(store.sync())", grants: ["store"])))
        XCTAssertThrowsError(try LoomPluginPackage(files: files(source: program, grants: ["store", "store.sync"])))
        let package = try LoomPluginPackage(files: files(source: program, grants: ["store"]))
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let runtime = LoomPluginRuntime(registry: registry, backend: { nil }, isPeerVisible: { _ in true })
        let item = try XCTUnwrap(runtime.contributions(LoomPluginPoint.settings).first)
        let session = try runtime.open(item, context: .settings)
        let view = try XCTUnwrap(session.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 120)))
        let storage = registry.storeSession(package.manifest.id)
        XCTAssertTrue(view.handle("save"))
        pump()
        XCTAssertNil(storage.get("note"))
        var decisions: [(Bool) -> Void] = []
        var displayed: [TelegramWritePreviewField] = []
        runtime.confirmLocalWrite = { _, fields, done in displayed = fields; decisions.append(done) }
        XCTAssertTrue(view.handle("save"))
        XCTAssertTrue(waitFor { decisions.count == 1 })
        XCTAssertEqual(displayed.count, 2)
        XCTAssertEqual(displayed[0].value, #"["hello","world"]"#)
        XCTAssertEqual(displayed[1].value, #""stale""#)
        XCTAssertNil(storage.get("note"))
        decisions[0](false)
        XCTAssertNil(storage.get("note"))
        XCTAssertTrue(view.handle("save"))
        XCTAssertTrue(waitFor { decisions.count == 2 })
        decisions[1](true)
        XCTAssertEqual(storage.get("note"), .list([.string("hello"), .string("world")]))
        session.cancel()
    }

    func testScheduledMutePolicyAndPluginCap32() throws {
        _ = NSApplication.shared
        XCTAssertEqual(LoomPluginRegistry.maxPlugins, 32)
        let targetPeer = LoomPluginPeer(namespace: 2, id: 42)
        let uiProgram = """
        import plugin
        import telegram
        state writeResult = ""
        state approved = false
        on approve {
            approved = await plugin.authorizeMuteSchedule(["peer:2:42"], 540, 1080)
        }
        on writeMute {
            try {
                let reply = await telegram.write.mute("peer:2:42", 3600)
                writeResult = reply.status
            } catch err { writeResult = err.code }
        }
        Text("Focus")
        """
        let timerProgram = """
        import telegram
        state context = [:]
        on invoke(input) {
            try {
                let res = await telegram.write.mute("peer:2:42", 3600)
                emit("writeResult", res.status)
            } catch err {
                emit("writeResult", err.code)
            }
        }
        Text("")
        """
        let manifest = LoomPluginManifest(
            format: 1, id: "org.example.focus-sched", name: "Focus", version: .initial, author: "Author",
            minimumEngineVersion: .initial,
            documents: ["ui": "documents/ui.loom", "timer": "documents/timer.loom"],
            permissions: [
                LoomPluginManifest.Permission(id: "chats.mute.scheduled", required: false, reason: "Quiet hours schedule.")
            ],
            extensions: [
                LoomPluginManifest.Entry(id: "ui", point: .floatingPanel, document: "ui", title: "Focus"),
                LoomPluginManifest.Entry(id: "tick", point: .timer, document: "timer", title: "Tick", interval: 60)
            ]
        )
        let members: [String: Data] = [
            "plugin.json": try JSONEncoder().encode(manifest),
            "documents/ui.loom": Data(uiProgram.utf8),
            "documents/timer.loom": Data(timerProgram.utf8)
        ]
        let package = try LoomPluginPackage(files: members)
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: scratch(), store: { store })
        try install(package, into: registry)
        let engine = TelegramMockFixtures.standard()
        let runtime = LoomPluginRuntime(registry: registry, backend: { engine }, writeBackend: { engine }, isPeerVisible: { _ in true })
        let components = DateComponents(year: 2026, month: 11, day: 24, hour: 12, minute: 0)
        runtime.nowProvider = { Calendar.current.date(from: components) ?? Date() }
        var askedPeers: [LoomPluginPeer] = []
        runtime.authorizeMuteScheduleAction = { _, peers, _, _, done in
            askedPeers = peers
            done(true)
        }

        let uiItem = try XCTUnwrap(runtime.contributions(.floatingPanel(targetPeer)).first)
        let uiSession = try runtime.open(uiItem, context: .floatingPanel(targetPeer))
        let uiView = try XCTUnwrap(uiSession.makeView(theme: .light, frame: NSRect(x: 0, y: 0, width: 240, height: 120)))
        XCTAssertTrue(uiView.handle("approve"))
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        uiView.updateNow()
        XCTAssertEqual(uiView.runtime.value(of: "approved"), .bool(true))
        XCTAssertEqual(askedPeers, [targetPeer])
        XCTAssertNotNil(registry.record("org.example.focus-sched")?.scheduledMutePolicy)
        XCTAssertNil(engine.mutedUntil[targetPeer.id] ?? nil)
        var proposals: [TelegramWriteProposal] = []
        var approveWrite: ((Bool) -> Void)?
        runtime.confirmWrite = { proposal, authority, done in
            proposals.append(proposal)
            approveWrite = { done($0 ? proposal.approve(hostAuthority: authority) : nil) }
        }

        let timerItem = try XCTUnwrap(runtime.contributions(LoomPluginPoint.timer).first)
        let timerSession = try runtime.open(timerItem, context: .timer)
        let doneInWindow = expectation(description: "in-window")
        timerSession.run { doneInWindow.fulfill() }
        wait(for: [doneInWindow], timeout: 3)

        XCTAssertEqual(timerSession.recentEvents.first(where: { $0.name == "writeResult" })?.args, [.string("ERR_CONFIRMATION_UNAVAILABLE")])
        XCTAssertTrue(proposals.isEmpty)
        XCTAssertNil(engine.mutedUntil[targetPeer.id] ?? nil)

        XCTAssertTrue(uiView.handle("writeMute"))
        XCTAssertTrue(waitFor { approveWrite != nil })
        XCTAssertEqual(proposals.first?.targetPeerId, targetPeer.id)
        XCTAssertTrue(proposals.first?.fields.contains(.init(label: "Duration", value: "3600 seconds")) == true)
        XCTAssertTrue(proposals.first?.fields.contains(.init(label: "Policy", value: "Saved quiet hours")) == true)
        XCTAssertNil(engine.mutedUntil[targetPeer.id] ?? nil)
        let approve = try XCTUnwrap(approveWrite)
        approve(true)
        XCTAssertTrue(waitFor { uiView.runtime.value(of: "writeResult") == .string("executed") })
        XCTAssertNotNil(engine.mutedUntil[targetPeer.id] ?? nil)

        try registry.revoke("chats.mute.scheduled", plugin: "org.example.focus-sched")
        XCTAssertNil(registry.record("org.example.focus-sched")?.scheduledMutePolicy)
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

private final class DeferredContactRead: TelegramReadBackend {
    var reply: ((Value) -> Void)?

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        reply = emit
        return { [weak self] in self?.reply = nil }
    }
}

private func descendantLoomViews(_ windows: [NSWindow]) -> [LoomView] {
    func collect(_ view: NSView) -> [LoomView] {
        ((view as? LoomView).map { [$0] } ?? []) + view.subviews.flatMap(collect)
    }
    return windows.flatMap { $0.contentView.map(collect) ?? [] }
}
