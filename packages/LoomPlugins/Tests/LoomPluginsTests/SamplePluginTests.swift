import AppKit
import Foundation
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

private final class ChatPageBackend: TelegramReadBackend {
    private let mock = TelegramReadMockBackend(mode: .populated)

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        mock.start(source, arguments: arguments, emit: { value in
            guard source == .chatsList || source == .chatsFolderChats,
                  case let .record(page) = value, case let .list(fields)? = page.values.first else { return emit(value) }
            emit(LoomShape.builder(["hasEarlier", "hasLater", "isLoading", "items", "nextCursor"]).make(fields))
        }, complete: complete)
    }
}

final class SamplePluginTests: PluginArchiveTestCase {
    private let slugs = [
        "inbox-zero", "chat-insights", "smart-search", "translate-summarize", "quick-replies",
        "focus-mode", "reminders", "link-collector", "gift-stars-tracker", "read-later"
    ]

    func testSamplesKeepLoadedDataWhenTappingTheSelectedItem() throws {
        let cases: [(slug: String, tab: String?, id: String, slot: String)] = [
            ("smart-search", nil, "filter-files", "searchPage"),
            ("inbox-zero", nil, "folder-2", "folderChats"),
            ("inbox-zero", nil, "chat-peer:2:42", "mentions"),
            ("chat-insights", nil, "peer-peer:2:42", "rangePage"),
            ("chat-insights", nil, "range-week", "rangePage"),
            ("gift-stars-tracker", nil, "gfilter-all", "peerGifts"),
            ("gift-stars-tracker", "ledger", "txdir-all", "transactions"),
            ("link-collector", "chats", "chat-peer:2:42", "linkPage")
        ]
        for (slug, tab, id, slot) in cases {
            let folder = pluginSamplesDirectory().appendingPathComponent(slug, isDirectory: true)
            let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
            let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
            try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
            let backend = ChatPageBackend()
            let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
            let peer = LoomPluginPeer(namespace: 2, id: 42)
            let panel = try XCTUnwrap(package.manifest.extensions.first { $0.id == "panel" })
            let context: LoomPluginContext = panel.point == .floatingPanel ? .floatingPanel(peer) : .sidePanel(peer, message: nil)
            let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "panel" })
            let session = try runtime.open(item, context: context)
            defer { session.cancel() }
            let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 2000)))
            if let tab { view.publish("tab", .string(tab)) }

            XCTAssertTrue(waitFor {
                view.updateNow()
                return view.element(id: id) != nil && view.runtime.value(of: slot) != .string("__loading__")
            }, id)
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id), id)), id)
            XCTAssertNotEqual(view.runtime.value(of: slot), .string("__loading__"), id)
        }
    }

    func testSmartSearchKeepsDeletedSavedSearchesDeleted() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("smart-search", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = TelegramReadMockBackend(mode: .populated)
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        runtime.confirmAction = { _, _, _, _, _, done in done(true) }
        runtime.confirmLocalWrite = { _, _, done in done(true) }
        let context = LoomPluginContext.sidePanel(LoomPluginPeer(namespace: 2, id: 42), message: nil)
        let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "panel" })
        let session = try runtime.open(item, context: context)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))
        view.publish("tab", "saved")
        func element(_ id: String) -> Element? {
            view.updateNow()
            return view.element(id: id)
        }

        for id in ["preset-specs", "preset-links", "preset-release"] {
            XCTAssertTrue(waitFor { element("del-" + id) != nil }, id)
            XCTAssertTrue(view.automationTap(try XCTUnwrap(element("del-" + id), id)), id)
            XCTAssertTrue(waitFor {
                guard case let .list(items)? = view.runtime.value(of: "storedSaved") else { return false }
                return !items.contains { item in
                    guard case let .record(fields) = item else { return false }
                    return fields["id"] == .string(id)
                }
            }, id)
        }
        XCTAssertEqual(view.runtime.value(of: "storedSaved"), .list([]))
        for id in ["preset-specs", "preset-links", "preset-release"] {
            XCTAssertNil(element("saved-" + id), id)
        }
    }

    func testRemindersFillsTheNoteFromTheNewlyChosenMessage() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("reminders", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = MessageTextBackend()
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        func context(_ id: Int32) -> LoomPluginContext {
            .floatingPanel(peer, message: LoomPluginMessage(peer: peer, namespace: 0, id: id))
        }
        let item = try XCTUnwrap(runtime.contributions(context(1)).first { $0.entryID == "panel" })
        let session = try runtime.open(item, context: context(1))
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))

        XCTAssertTrue(waitFor { view.runtime.value(of: "noteDraft") == .string("message:2:42:0:1") })
        session.reinvoke(context(2))
        XCTAssertTrue(waitFor { view.runtime.value(of: "noteDraft") == .string("message:2:42:0:2") })
    }

    func testSamplePluginsValidatePackWithinBudgetsAndRespectDeniedGrants() throws {
        let root = pluginSamplesDirectory()
        for slug in slugs {
            let folder = root.appendingPathComponent(slug, isDirectory: true)
            let pkg = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
            XCTAssertEqual(pkg.manifest.format, 1, slug)
            XCTAssertFalse(pkg.manifest.permissions.isEmpty, slug)
            XCTAssertNil(pkg.files.keys.first { $0.hasSuffix(".loomb") }, slug)
            XCTAssertNotNil(pkg.files["l10n/en.json"], slug)
            XCTAssertNotNil(pkg.files["l10n/ru.json"], slug)
            XCTAssertNotNil(pkg.files["assets/icon.png"], slug)
            for docID in pkg.manifest.documents.keys {
                let doc = try XCTUnwrap(pkg.document(docID))
                XCTAssertLessThanOrEqual(doc.nodes.count, 256, "\(slug):\(docID)")
                XCTAssertLessThanOrEqual(doc.encoded().count, 256 * 1024, "\(slug):\(docID)")
            }
            let archive = try LoomPluginArchive.export(files: pkg.files).archive
            let reloaded = try LoomPluginPackage(archive: archive)
            XCTAssertEqual(reloaded.digest, pkg.digest, slug)

            var files = pkg.files
            var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(files["plugin.json"])) as? [String: Any])
            manifest["permissions"] = pkg.manifest.permissions.map { ["id": $0.id, "required": false, "reason": $0.reason] }
            files["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest)
            let optionalPkg = try LoomPluginPackage(files: files)
            let store = LoomStore(backend: LoomStoreMemoryBackend())
            let registry = try LoomPluginRegistry(root: try pluginTestDirectory(prefix: "loom-sample-"), store: { store })
            try registry.install(try registry.prepare(optionalPkg), consent: [])
            let mock = TelegramReadMockBackend(mode: .populated)
            let runtime = LoomPluginRuntime(registry: registry, backend: { mock }, isPeerVisible: { _ in true })
            let entry = try XCTUnwrap(optionalPkg.manifest.extensions.first { $0.id == "panel" })
            let message = LoomPluginMessage(peer: LoomPluginPeer(namespace: 2, id: 42), namespace: 0, id: 7)
            let ctx = LoomPluginContext.fixture(for: entry, message: message, linkPayload: "test", commandArguments: "status")
            let item = try XCTUnwrap(runtime.contributions(ctx).first { $0.entryID == "panel" })
            let session = try runtime.open(item, context: ctx)
            defer { session.cancel() }
            let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 560)))
            view.updateNow()
            XCTAssertTrue(session.active, slug)
            XCTAssertEqual(mock.requests.count, 0, "\(slug) leaked reads while denied")
        }
    }

    func testQuickRepliesKeepsTheFormUntilTheSaveIsApproved() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("quick-replies", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = TelegramReadMockBackend(mode: .populated)
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        var decisions: [(Bool) -> Void] = []
        runtime.confirmLocalWrite = { _, _, done in decisions.append(done) }
        let context = LoomPluginContext.sidePanel(LoomPluginPeer(namespace: 2, id: 42), message: nil)
        let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "panel" })
        let session = try runtime.open(item, context: context)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))
        view.publish("tab", "create")
        view.publish("newTitle", "Greeting")
        view.publish("newSlug", "hello")
        func save() throws {
            view.updateNow()
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "save-template"))))
        }

        try save()
        XCTAssertTrue(waitFor { decisions.count == 1 })
        decisions[0](false)
        XCTAssertTrue(waitFor { view.runtime.value(of: "errMsg") != .string("") })
        XCTAssertEqual(view.runtime.value(of: "newTitle"), .string("Greeting"))
        XCTAssertEqual(view.runtime.value(of: "newSlug"), .string("hello"))
        XCTAssertEqual(view.runtime.value(of: "notice"), .string(""))

        try save()
        XCTAssertTrue(waitFor { decisions.count == 2 })
        decisions[1](true)
        XCTAssertTrue(waitFor { view.runtime.value(of: "newTitle") == .string("") })
        XCTAssertEqual(view.runtime.value(of: "tab"), .string("browse"))
        XCTAssertEqual(view.runtime.value(of: "notice"), .string("Template saved to your library."))
    }

    func testInboxZeroMarkAllReadReachesAReplyNewerThanTheMention() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("inbox-zero", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = TelegramReadMockBackend(mode: .loading)
        let writes = TelegramMockEngine(preset: .standard)
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, writeBackend: { writes }, isPeerVisible: { _ in true })
        var readUpTo: String?
        runtime.confirmWrite = { proposal, authority, completion in
            readUpTo = proposal.fields.first { $0.label == "Up to" }?.value
            completion(proposal.approve(hostAuthority: authority))
        }
        let context = LoomPluginContext.floatingPanel(LoomPluginPeer(namespace: 2, id: 42))
        let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "panel" })
        let session = try runtime.open(item, context: context)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))
        func page(_ id: Int) -> Value {
            .record(["items": .list([.record(["id": .string("message:2:42:0:\(id)"), "peerId": .string("peer:2:42"),
                "author": .record(["title": .string("Sam")]), "text": .string("Hi"), "timestamp": .int(id)])])])
        }
        view.publish("selectedPeer", "peer:2:42")
        view.updateNow()
        view.publish("mentions", page(100))
        view.publish("replies", page(200))
        XCTAssertTrue(waitFor { view.updateNow(); return view.element(id: "mark-all-read") != nil })
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "mark-all-read"))))
        XCTAssertTrue(waitFor { readUpTo != nil })
        XCTAssertEqual(readUpTo, "message:2:42:0:200")
    }

    func testPagedSamplesKeepEarlierRowsWhenLoadingMore() throws {
        for (slug, row) in [("link-collector", "link-"), ("smart-search", "hit-")] {
            let folder = pluginSamplesDirectory().appendingPathComponent(slug, isDirectory: true)
            let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
            let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
            try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
            let backend = TwoPageBackend()
            let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
            let context = LoomPluginContext.sidePanel(LoomPluginPeer(namespace: 2, id: 42), message: nil)
            let item = try XCTUnwrap(runtime.contributions(context).first)
            let session = try runtime.open(item, context: context)
            defer { session.cancel() }
            let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))
            func shows(_ id: String) -> Bool {
                view.updateNow()
                return view.element(id: id) != nil
            }

            XCTAssertTrue(waitFor { shows("load-more") }, slug)
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "load-more"))), slug)
            XCTAssertTrue(waitFor { shows(row + "message:2:42:0:1") }, slug)
            let earlier = try XCTUnwrap(view.element(id: row + "message:2:42:0:2"), slug)
            let later = try XCTUnwrap(view.element(id: row + "message:2:42:0:1"), slug)
            XCTAssertLessThan(view.absoluteFrame(earlier).minY, view.absoluteFrame(later).minY, slug)
        }
    }

    func testSmartSearchRefreshKeepsAPinMadeWhileCountsArePending() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("smart-search", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = HeldCountBackend()
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        runtime.confirmLocalWrite = { _, _, done in done(true) }
        let context = LoomPluginContext.sidePanel(LoomPluginPeer(namespace: 2, id: 42), message: nil)
        let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "panel" })
        let session = try runtime.open(item, context: context)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))
        view.publish("tab", "saved")
        func tap(_ id: String) throws {
            view.updateNow()
            XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: id))))
        }
        func saved(_ id: String, _ key: String) -> Value? {
            guard case let .list(items)? = view.runtime.value(of: "storedSaved") else { return nil }
            for case let .record(fields) in items where fields["id"] == .string(id) { return fields[key] }
            return nil
        }

        backend.holdsCounts = true
        try tap("refresh-saved-counts")
        XCTAssertTrue(waitFor { !backend.held.isEmpty })
        try tap("pin-preset-links")
        XCTAssertTrue(waitFor { saved("preset-links", "pinned") == .bool(true) })
        XCTAssertTrue(waitFor {
            if !backend.held.isEmpty { backend.held.removeFirst()() }
            return view.runtime.value(of: "refreshingCounts") == .bool(false)
        })
        XCTAssertTrue(waitFor { saved("preset-links", "lastCount") == .int(4) })
        XCTAssertEqual(saved("preset-links", "pinned"), .bool(true))
    }

    func testTerminalKeepsTheOpenedChatWhenTheMenuChatJoinsTheList() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("terminal", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = TelegramReadMockBackend(mode: .loading)
        let composer = FakeComposerBackend()
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        runtime.composerBackend = { composer }
        let (_, page, _) = try openPluginTestPage(runtime, directoryPrefix: "loom-sample-", theme: .dark,
                                                  context: .page(LoomPluginPeer(namespace: 0, id: 8)))
        let view = page.surface.pluginView
        func chats(_ entries: [(id: String, title: String)]) -> Value {
            .record(["items": .list(entries.map { entry in
                .record(["peerId": .string(entry.id), "title": .string(entry.title),
                         "peer": .record(["title": .string(entry.title)]), "unreadCount": .int(0)])
            })])
        }
        view.publish("chats", chats([("peer:0:7", "Alice")]))
        XCTAssertTrue(view.handle("composerCommand", [.string("/open Alice")], directInput: true))
        view.updateNow()
        XCTAssertEqual(page.surface.composer?.target?.id, "peer:0:7")

        view.publish("chats", chats([("peer:0:8", "Bob"), ("peer:0:7", "Alice")]))
        XCTAssertTrue(view.handle("change", [.string("chats")]))
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "active"), .string("peer:0:7"))
        XCTAssertEqual(page.surface.composer?.target?.id, "peer:0:7")
    }

    private func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        return condition()
    }

    func testRemindersWidgetDoneCancelsTheScheduledNotification() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("reminders", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = TelegramReadMockBackend(mode: .populated)
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        let id = package.manifest.id
        let notification = LoomPluginScheduledNotification(id: "rem-1", fireAt: Int(Date().timeIntervalSince1970) + 900, title: "Reply")
        XCTAssertTrue(try registry.scheduleNotification(notification, plugin: id, digest: package.digest))
        var confirmations = 0
        runtime.confirmLocalWrite = { _, _, done in confirmations += 1; done(true) }
        let context = LoomPluginContext.widget(LoomPluginPeer(namespace: 2, id: 42), size: .compact)
        let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "widget" })
        let session = try runtime.open(item, context: context)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 320, height: 320)))

        XCTAssertTrue(waitFor { view.updateNow(); return view.element(id: "wdone-rem-1") != nil })
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "wdone-rem-1"))))
        XCTAssertTrue(waitFor { registry.storeSession(id).get("reminders") != nil })
        XCTAssertTrue(registry.scheduledNotifications(plugin: id).isEmpty)
        XCTAssertEqual(confirmations, 1)
    }

    func testTranslateSummarizeDropsResultsOfThePreviousMessage() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("translate-summarize", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = HeldTranslationBackend()
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        let first = LoomPluginContext.messageMenu(LoomPluginMessage(peer: peer, namespace: 0, id: 7))
        let second = LoomPluginContext.messageMenu(LoomPluginMessage(peer: peer, namespace: 0, id: 8))
        let item = try XCTUnwrap(runtime.contributions(first).first { $0.entryID == "menu" })
        let session = try runtime.open(item, context: first)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))

        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertTrue(view.handle("recheck"))
        XCTAssertTrue(waitFor { backend.held.count == 1 })
        backend.held[0]()
        XCTAssertTrue(waitFor { view.runtime.value(of: "liveTranslation")?.asString?.isEmpty == false })
        XCTAssertTrue(waitFor { view.runtime.value(of: "refreshing") == .bool(false) })
        session.reinvoke(second)
        XCTAssertEqual(view.runtime.value(of: "liveTranslation"), .string(""))

        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
        XCTAssertTrue(view.handle("recheck"))
        XCTAssertTrue(waitFor { backend.held.count == 2 })
        session.reinvoke(first)
        backend.held[1]()
        XCTAssertTrue(waitFor { view.runtime.value(of: "refreshing") == .bool(false) })
        XCTAssertEqual(view.runtime.value(of: "liveTranslation"), .string(""))
    }

    func testChatInsightsRangesEndToday() throws {
        let folder = pluginSamplesDirectory().appendingPathComponent("chat-insights", isDirectory: true)
        let package = try LoomPluginPackage(files: LoomPluginPackage.readFiles(folder))
        let registry = try LoomPluginRegistry(pluginTestRoot: pluginTestDirectory(prefix: "loom-sample-"))
        try registry.install(registry.prepare(package), consent: Set(package.manifest.permissions.map(\.id)))
        let backend = RangeBackend()
        let runtime = LoomPluginRuntime(registry: registry, backend: { backend }, isPeerVisible: { _ in true })
        let context = LoomPluginContext.sidePanel(LoomPluginPeer(namespace: 2, id: 42), message: nil)
        let item = try XCTUnwrap(runtime.contributions(context).first { $0.entryID == "panel" })
        let session = try runtime.open(item, context: context)
        defer { session.cancel() }
        let view = try XCTUnwrap(session.makeView(theme: .light, locale: Locale(identifier: "en"), frame: CGRect(x: 0, y: 0, width: 390, height: 900)))
        func queries(days: Int32) -> Bool {
            view.updateNow()
            let end = Int32(Date().timeIntervalSince1970) / 86400 * 86400 + 86399
            return backend.range == [end + 1 - days * 86400, end]
        }

        XCTAssertTrue(waitFor { queries(days: 7) })
        XCTAssertTrue(waitFor {
            view.updateNow()
            return view.element(id: "daily-chart") != nil
        })
        XCTAssertTrue(view.automationTap(try XCTUnwrap(view.element(id: "range-day"))))
        XCTAssertTrue(waitFor { queries(days: 2) })
    }
}

private final class HeldTranslationBackend: TelegramReadBackend {
    private let mock = TelegramReadMockBackend(mode: .populated)
    private(set) var held: [() -> Void] = []

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        guard source == .messagesTranslate else {
            return mock.start(source, arguments: arguments, emit: emit, complete: complete)
        }
        held.append { [mock] in _ = mock.start(source, arguments: arguments, emit: emit, complete: complete) }
        return {}
    }
}

private final class RangeBackend: TelegramReadBackend {
    private let fallback = TelegramReadMockBackend(mode: .populated)
    private(set) var range: [Int32] = []

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        if case .messagesInRange = source { range = [arguments.int32(1), arguments.int32(2)].compactMap { $0 } }
        return fallback.start(source, arguments: arguments, emit: emit, complete: complete)
    }
}

private final class TwoPageBackend: TelegramReadBackend {
    private let fallback = TelegramReadMockBackend(mode: .populated)

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        let cursor: Int
        switch source {
        case .messagesMedia: cursor = 3
        case .searchMessages: cursor = 4
        default: return fallback.start(source, arguments: arguments, emit: emit, complete: complete)
        }
        let first = arguments.string(cursor) == nil
        let rows = Value.list([TelegramReadRecords.message(
            id: .string(first ? "message:2:42:0:2" : "message:2:42:0:1"), peerId: .string("peer:2:42"),
            text: "spec https://example.org", timestamp: 1795342800, isIncoming: true)])
        emit(.record([
            "items": rows, "messages": rows, "totalCount": .int(2), "isComplete": .bool(!first),
            "hasEarlier": .bool(first), "hasLater": .bool(!first), "nextCursor": first ? .string("m:2:42:0:2:1795342800") : .null,
        ]))
        return {}
    }
}

private final class HeldCountBackend: TelegramReadBackend {
    private let mock = TelegramReadMockBackend(mode: .populated)
    var holdsCounts = false
    var held: [() -> Void] = []

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        guard holdsCounts, source == .searchCount else {
            return mock.start(source, arguments: arguments, emit: emit, complete: complete)
        }
        held.append { [mock] in _ = mock.start(source, arguments: arguments, emit: emit, complete: complete) }
        return {}
    }
}

private final class MessageTextBackend: TelegramReadBackend {
    private let mock = TelegramReadMockBackend(mode: .populated)

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void {
        guard source == .messagesGet, let id = arguments.string(0) else {
            return mock.start(source, arguments: arguments, emit: emit, complete: complete)
        }
        emit(TelegramReadRecords.message(id: .string(id), peerId: .string("peer:2:42"),
                                         text: id, timestamp: 1795342800, isIncoming: true))
        complete()
        return {}
    }
}
