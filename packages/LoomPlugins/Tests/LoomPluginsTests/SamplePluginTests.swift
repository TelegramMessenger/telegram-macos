import AppKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
import LoomAssetServer
@_spi(LoomPluginTools) @testable import LoomPlugins

final class SamplePluginTests: XCTestCase {
    override func setUp() {
        super.setUp()
        LoomPluginArchive.installLocalParser(archive: LoomAssetArchiveParser.files, installed: LoomAssetArchiveParser.installedFiles)
    }

    private let slugs = [
        "inbox-zero",
        "chat-insights",
        "smart-search",
        "translate-summarize",
        "quick-replies",
        "focus-mode",
        "reminders",
        "link-collector",
        "gift-stars-tracker",
        "read-later"
    ]

    private let peer = LoomPluginPeer(namespace: 2, id: 42)
    private var message: LoomPluginMessage { LoomPluginMessage(peer: peer, namespace: 0, id: 7) }

    private func pluginsRoot() throws -> URL {
        guard let dir = LoomPluginGallery.pluginsDirectory() else {
            throw NSError(domain: "SamplePluginTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing tools/loom-plugins"])
        }
        return dir
    }

    private func package(for slug: String) throws -> LoomPluginPackage {
        let folder = try pluginsRoot().appendingPathComponent(slug, isDirectory: true)
        return try LoomPluginPackage(folder: folder)
    }

    private func scratch() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("loom-sample-plugin-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: seconds))
    }

    private func waitFor(_ condition: () -> Bool, timeout: TimeInterval = 4) -> Bool {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { pump(0.03) }
        return condition()
    }

    private func makeHarness(
        slug: String,
        mode: TelegramReadMockBackend.Mode = .populated,
        grants: Set<String>? = nil,
        backend customBackend: TelegramReadBackend? = nil,
        isPeerVisible: @escaping (LoomPluginPeer) -> Bool = { _ in true }
    ) throws -> (package: LoomPluginPackage, store: LoomStore, registry: LoomPluginRegistry, runtime: LoomPluginRuntime, mock: TelegramReadMockBackend?) {
        var pkg = try package(for: slug)
        if let grants, !pkg.manifest.requiredGrants.isSubset(of: grants) {
            var files = pkg.files
            var manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(files["plugin.json"])) as? [String: Any])
            manifest["permissions"] = pkg.manifest.permissions.map { ["id": $0.id, "required": false, "reason": $0.reason] }
            files["plugin.json"] = try JSONSerialization.data(withJSONObject: manifest)
            pkg = try LoomPluginPackage(files: files)
        }
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let registry = try LoomPluginRegistry(root: try scratch(), store: { store })
        let plan = try registry.prepare(pkg)
        try registry.install(plan, consent: grants ?? plan.added)
        let mock = customBackend == nil ? TelegramReadMockBackend(mode: mode) : nil
        let activeBackend: TelegramReadBackend = customBackend ?? mock!
        let runtime = LoomPluginRuntime(registry: registry, backend: { activeBackend }, isPeerVisible: isPeerVisible)
        runtime.confirmLocalWrite = { _, _, done in done(true) }
        return (pkg, store, registry, runtime, mock)
    }

    private func context(for entry: LoomPluginManifest.Entry, arguments: String = "status") -> LoomPluginContext {
        switch entry.point {
        case .messageMenu: return .messageMenu(message)
        case .message: return .message
        case .chatMenu: return .chatMenu(peer)
        case .chatHeader: return .chatHeader(peer)
        case .chatInputAccessory: return .chatInputAccessory(peer: peer, prefix: "")
        case .sidePanel: return .sidePanel(peer)
        case .floatingPanel: return .floatingPanel(peer)
        case .settings: return .settings
        case .tab: return .tab
        case .chatListMenu: return .chatListMenu
        case .emptyChat: return .emptyChat
        case .chatListBadge: return .chatListBadge(peer)
        case .link: return .link(route: entry.trigger ?? "", payload: "test")
        case .command: return .command(name: entry.trigger ?? "", arguments: arguments, peer: peer)
        case .widget: return .widget(peer, size: entry.size ?? .medium)
        case .page: return .page(peer)
        case .modal: return .modal(peer)
        case .overlay: return .overlay(entry.overlayTarget ?? .window, peer: peer)
        case .newMessage: return .newMessage(message)
        case .messageEdit, .messageDelete, .reaction, .readState, .typing, .chatListChange, .call, .storyPosted:
            return .event(entry.point, TelegramEvent(kind: entry.point.eventKind ?? .newMessage, timestamp: 1_795_000_000, payload: .record([:])))
        case .timer: return .timer
        }
    }

    private func openView(
        runtime: LoomPluginRuntime,
        package: LoomPluginPackage,
        entryID: String,
        context customContext: LoomPluginContext? = nil,
        locale: Locale = Locale(identifier: "en"),
        dark: Bool = false
    ) throws -> (LoomPluginSession, LoomView) {
        guard let entry = package.manifest.extensions.first(where: { $0.id == entryID }) else {
            throw NSError(domain: "SamplePluginTests", code: 2, userInfo: [NSLocalizedDescriptionKey: "Missing entry \(entryID)"])
        }
        let ctx = customContext ?? context(for: entry)
        guard let item = runtime.contributions(ctx).first(where: { $0.entryID == entryID }) else {
            throw NSError(domain: "SamplePluginTests", code: 3, userInfo: [NSLocalizedDescriptionKey: "Missing contribution \(entryID)"])
        }
        let session = try runtime.open(item, context: ctx)
        guard let view = session.makeView(theme: dark ? .dark : .light, locale: locale, frame: CGRect(x: 0, y: 0, width: 390, height: 560)) else {
            throw NSError(domain: "SamplePluginTests", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to make view for \(entryID)"])
        }
        pump(0.12)
        view.updateNow()
        return (session, view)
    }

    private func setStore(_ session: LoomStoreSession, _ key: String, _ value: Value) {
        let error = session.store.apply(session.namespace, [.set(key, value)], generation: session.generation)
        XCTAssertNil(error)
    }

    private func field(_ value: Value?, _ key: String) -> Value? {
        guard case let .record(r)? = value else { return nil }
        return r[key]
    }

    private func allText(in view: LoomView) -> [String] {
        view.elements(where: { !$0.style.text.isEmpty }).map(\.style.text)
    }

    private func packArchive(folder: URL) throws -> Data {
        let root = try scratch()
        let pkg = try LoomPluginPackage(folder: folder, development: true)
        var files = pkg.files
        files["integrity.sha256"] = Data((LoomPluginPackage.hash(files) + "\n").utf8)
        for (path, data) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-q", "-X", "plugin.loomplugin"] + files.keys.sorted()
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        return try Data(contentsOf: root.appendingPathComponent("plugin.loomplugin"))
    }

    func testAllTenSamplePluginsValidatePackReloadAndStayWithinBudgets() throws {
        let root = try pluginsRoot()
        for slug in slugs {
            let folder = root.appendingPathComponent(slug, isDirectory: true)
            let pkg = try LoomPluginPackage(folder: folder)
            XCTAssertEqual(pkg.manifest.format, 1, slug)
            XCTAssertFalse(pkg.manifest.permissions.isEmpty, slug)
            for perm in pkg.manifest.permissions {
                XCTAssertFalse(perm.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(slug):\(perm.id)")
            }
            XCTAssertNil(pkg.files.keys.first { $0.hasSuffix(".loomb") }, "\(slug) must be source-only")
            XCTAssertNotNil(pkg.files["l10n/en.json"], "\(slug) missing l10n/en.json")
            XCTAssertNotNil(pkg.files["l10n/ru.json"], "\(slug) missing l10n/ru.json")
            XCTAssertNotNil(pkg.files["assets/icon.png"], "\(slug) missing assets/icon.png")

            let en = try JSONDecoder().decode([String: String].self, from: pkg.files["l10n/en.json"]!)
            let ru = try JSONDecoder().decode([String: String].self, from: pkg.files["l10n/ru.json"]!)
            XCTAssertGreaterThan(en.count, 10, slug)
            XCTAssertGreaterThan(ru.count, 10, slug)
            for permission in pkg.manifest.permissions {
                XCTAssertEqual(en["Permission." + permission.id], permission.reason, slug)
                XCTAssertNotNil(ru["Permission." + permission.id], slug)
            }

            for docID in pkg.manifest.documents.keys {
                let doc = try XCTUnwrap(pkg.document(docID))
                XCTAssertLessThanOrEqual(doc.nodes.count, 256, "\(slug):\(docID) nodes")
                XCTAssertLessThanOrEqual(doc.exprs.count, 1024, "\(slug):\(docID) exprs")
                XCTAssertLessThanOrEqual(doc.actions.count, 128, "\(slug):\(docID) actions")
                XCTAssertLessThanOrEqual(doc.sources.count, 12, "\(slug):\(docID) sources")
                XCTAssertLessThanOrEqual(doc.state.count, 64, "\(slug):\(docID) state")
                XCTAssertLessThanOrEqual(doc.encoded().count, 256 * 1024, "\(slug):\(docID) bytes")
            }

            let archive = try packArchive(folder: folder)
            let reloaded = try LoomPluginPackage(archive: archive)
            XCTAssertEqual(reloaded.digest, pkg.digest, slug)
            XCTAssertEqual(reloaded.manifest.id, pkg.manifest.id, slug)
        }
    }

    func testAllTenSamplePluginsHandlePopulatedEmptyLoadingErrorAndPermissionDenied() throws {
        for slug in slugs {
            for mode in [TelegramReadMockBackend.Mode.populated, .empty, .loading, .error] {
                let h = try makeHarness(slug: slug, mode: mode)
                let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
                defer { session.cancel() }
                XCTAssertTrue(session.active, "\(slug) faulted in mode \(mode)")
                XCTAssertGreaterThan(view.runtime.liveElements, 5, "\(slug) rendered empty in mode \(mode)")
                XCTAssertLessThanOrEqual(view.runtime.liveElements, 1024, "\(slug) element budget in mode \(mode)")
            }

            let denied = try makeHarness(slug: slug, mode: .populated, grants: [])
            var prompted: [String] = []
            denied.runtime.requestPermission = { _, grant, done in
                prompted.append(grant)
                done(true)
            }
            let (session, view) = try openView(runtime: denied.runtime, package: denied.package, entryID: "panel")
            defer { session.cancel() }
            XCTAssertTrue(session.active, "\(slug) faulted when denied")
            XCTAssertNotNil(view.elements(where: { $0.style.id == "permission-denied" }).first, "\(slug) missing permission-denied banner")
            XCTAssertEqual(denied.mock?.requests.count ?? 0, 0, "\(slug) leaked reads while denied")

            let grantButtons = view.elements(where: { $0.style.id.hasPrefix("grant-") })
            XCTAssertFalse(grantButtons.isEmpty, "\(slug) missing grant button in denied state")
            if let first = grantButtons.first {
                XCTAssertTrue(view.automationTap(first), "\(slug) grant button not tappable")
                XCTAssertTrue(waitFor { !prompted.isEmpty }, "\(slug) did not prompt for permission")
                pump(0.08)
                view.updateNow()
                let grantsNow = view.runtime.value(of: "grants")?.asList?.compactMap(\.asString) ?? []
                XCTAssertTrue(grantsNow.contains(prompted[0]), "\(slug) reactive plugin.grants() did not update")
            }
        }
    }

    func testAllTenSamplePluginsLocalizeEnglishAndRussian() throws {
        for slug in slugs {
            let enHarness = try makeHarness(slug: slug)
            let (enSession, enView) = try openView(runtime: enHarness.runtime, package: enHarness.package, entryID: "panel", locale: Locale(identifier: "en"))
            let enStrings = allText(in: enView)
            enSession.cancel()

            let ruHarness = try makeHarness(slug: slug)
            let (ruSession, ruView) = try openView(runtime: ruHarness.runtime, package: ruHarness.package, entryID: "panel", locale: Locale(identifier: "ru"))
            let ruStrings = allText(in: ruView)
            ruSession.cancel()

            XCTAssertNotEqual(enStrings, ruStrings, "\(slug) did not change text under Russian locale")
            XCTAssertTrue(ruStrings.contains { $0.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } },
                          "\(slug) rendered no Cyrillic text under Russian locale")
            XCTAssertFalse(ruStrings.contains("Title"), "\(slug) leaked raw Title l10n key")
        }
    }

    func testInboxZeroTriageConfirmApproveDeclineAndReset() throws {
        let h = try makeHarness(slug: "inbox-zero")
        var confirmShouldApprove = false
        var confirmCount = 0
        h.runtime.confirmAction = { _, _, _, _, _, done in
            confirmCount += 1
            done(confirmShouldApprove)
        }
        var notices: [String] = []
        h.runtime.showNotification = { _, text in notices.append(text) }

        let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        defer { session.cancel() }

        let markAll = try XCTUnwrap(view.elements(where: { $0.style.id == "mark-all-read" }).first)
        XCTAssertTrue(view.automationTap(markAll))
        XCTAssertTrue(waitFor { confirmCount == 1 })
        pump(0.1)
        view.updateNow()
        XCTAssertEqual(h.registry.storeSession(h.package.manifest.id).get("triaged")?.asList?.count ?? 0, 0)

        confirmShouldApprove = true
        let markAllAgain = try XCTUnwrap(view.elements(where: { $0.style.id == "mark-all-read" }).first)
        XCTAssertTrue(view.automationTap(markAllAgain))
        XCTAssertTrue(waitFor { confirmCount == 2 && !(h.registry.storeSession(h.package.manifest.id).get("triaged")?.asList?.isEmpty ?? true) })
        pump(0.1)
        view.updateNow()
        XCTAssertNotNil(view.elements(where: { $0.style.id == "inbox-empty" }).first)
        XCTAssertEqual(notices.count, 1)

        let resetBtn = try XCTUnwrap(view.elements(where: { $0.style.id == "reset-triaged" }).first)
        XCTAssertTrue(view.automationTap(resetBtn))
        pump(0.1)
        view.updateNow()
        XCTAssertEqual(h.registry.storeSession(h.package.manifest.id).get("triaged")?.asList?.count ?? -1, 0)
    }

    func testChatInsightsRangesAndTabs() throws {
        let h = try makeHarness(slug: "chat-insights")
        let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        defer { session.cancel() }

        XCTAssertNotNil(view.elements(where: { $0.style.id == "daily-chart" }).first)
        XCTAssertNotNil(view.elements(where: { $0.style.id == "hourly-chart" }).first)

        let threeDays = try XCTUnwrap(view.elements(where: { $0.style.id == "range-threeDays" }).first)
        XCTAssertTrue(view.automationTap(threeDays))
        pump(0.1)
        view.updateNow()
        XCTAssertEqual(view.runtime.value(of: "windowMode")?.asString, "threeDays")

        let tabs = try XCTUnwrap(view.elements(where: { $0.style.id == "insight-tabs" }).first)
        if let action = tabs.style.onChange {
            view.runtime.perform(action: action, on: tabs, arguments: [.int(2)])
        }
        pump(0.1)
        view.updateNow()
        XCTAssertNotNil(view.elements(where: { $0.style.id == "media-pie" }).first)
    }

    func testSmartSearchLiveCountCommandSaveAndConfirmDelete() throws {
        let h = try makeHarness(slug: "smart-search")
        h.runtime.confirmAction = { _, _, _, _, _, done in done(true) }

        let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        XCTAssertNotNil(view.elements(where: { $0.style.id == "live-count-pill" }).first)
        view.publish("draftQuery", .string("release"))
        pump(0.05)
        view.updateNow()
        let saveBtn = try XCTUnwrap(view.elements(where: { $0.style.id == "save-search" }).first)
        XCTAssertTrue(view.automationTap(saveBtn))
        pump(0.1)
        view.updateNow()
        let savedCount = h.registry.storeSession(h.package.manifest.id).get("savedSearches")?.asList?.count ?? 0
        XCTAssertGreaterThanOrEqual(savedCount, 4)
        session.cancel()

        let (cmdSession, cmdView) = try openView(
            runtime: h.runtime, package: h.package, entryID: "cmd",
            context: .command(name: "smartfind", arguments: "piechart", peer: peer)
        )
        defer { cmdSession.cancel() }
        XCTAssertEqual(cmdView.runtime.value(of: "liveQuery")?.asString, "piechart")
    }

    func testTranslateSummarizeChainedSidePanelEngineAndFallback() throws {
        let h = try makeHarness(slug: "translate-summarize")
        var copied: [String] = []
        h.runtime.copyTextAction = { copied.append($0); return true }
        let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        defer { session.cancel() }

        XCTAssertEqual(view.runtime.value(of: "activeMsgId")?.asString, "message:2:42:0:7")
        let translatedEn = try XCTUnwrap(view.elements(where: { $0.style.id == "translated-text" }).first)
        XCTAssertEqual(translatedEn.style.text, "183 bindings live and verified.")

        let ruChip = try XCTUnwrap(view.elements(where: { $0.style.id == "lang-ru" }).first)
        XCTAssertTrue(view.automationTap(ruChip))
        XCTAssertTrue(waitFor { (view.elements(where: { $0.style.id == "translated-text" }).first?.style.text ?? "").contains("[ru/neutral]") })

        let copyBtn = try XCTUnwrap(view.elements(where: { $0.style.id == "copy-result" }).first)
        XCTAssertTrue(view.automationTap(copyBtn))
        XCTAssertTrue(copied.isEmpty)
        view.runtime.perform(action: try XCTUnwrap(copyBtn.style.onTap), on: copyBtn, directInput: true)
        XCTAssertEqual(copied.count, 1)

        let segments = try XCTUnwrap(view.elements(where: { $0.style.id == "mode-segments" }).first)
        if let action = segments.style.onChange {
            view.runtime.perform(action: action, on: segments, arguments: [.int(1)])
        }
        pump(0.1)
        view.updateNow()
        let summaryEl = try XCTUnwrap(view.elements(where: { $0.style.id == "summary-text" }).first)
        XCTAssertTrue(summaryEl.style.text.contains("183"))
    }

    func testQuickRepliesVariablesCommandAndConfirmedDraft() throws {
        let h = try makeHarness(slug: "quick-replies")
        var confirmed = false
        h.runtime.confirmAction = { _, _, _, _, _, done in done(confirmed) }
        var notices: [String] = []
        h.runtime.showNotification = { _, text in notices.append(text) }

        let (accSession, accView) = try openView(
            runtime: h.runtime, package: h.package, entryID: "accessory",
            context: .chatInputAccessory(peer: peer, prefix: "/cal")
        )
        XCTAssertTrue(accSession.active)
        XCTAssertLessThanOrEqual(accView.runtime.liveElements, 64)
        XCTAssertNotNil(accView.elements(where: { $0.style.id == "chip-call" }).first)
        accSession.cancel()

        let (session, view) = try openView(
            runtime: h.runtime, package: h.package, entryID: "cmd",
            context: .command(name: "qr", arguments: "call", peer: peer)
        )
        defer { session.cancel() }

        XCTAssertEqual(view.runtime.value(of: "selectedId")?.asString, "tpl-call")
        let preview = try XCTUnwrap(view.elements(where: { $0.style.id == "draft-preview" }).first)
        XCTAssertFalse(preview.style.text.contains("{{"))

        let insertBtn = try XCTUnwrap(view.elements(where: { $0.style.id == "insert-draft" }).first)
        XCTAssertTrue(view.automationTap(insertBtn))
        pump(0.1)
        XCTAssertEqual(h.registry.storeSession(h.package.manifest.id).get("draftLog")?.asList?.count ?? 0, 0)

        confirmed = true
        XCTAssertTrue(view.automationTap(insertBtn))
        XCTAssertTrue(waitFor { (h.registry.storeSession(h.package.manifest.id).get("draftLog")?.asList?.count ?? 0) == 1 })
        XCTAssertEqual(notices.count, 1)
    }

    func testFocusModeConfirmAndBackgroundTimerAndNewMessage() throws {
        let h = try makeHarness(slug: "focus-mode")
        h.runtime.confirmAction = { _, _, _, _, _, done in done(true) }
        var notices: [String] = []
        h.runtime.showNotification = { _, text in notices.append(text) }

        let storeSession = h.registry.storeSession(h.package.manifest.id)
        let ready = DispatchSemaphore(value: 0)
        storeSession.prepare { ready.signal() }
        _ = ready.wait(timeout: .now() + 2)
        setStore(storeSession, "config", .record([
            "enabled": .bool(true),
            "startHour": .int(0),
            "startMin": .int(0),
            "endHour": .int(23),
            "endMin": .int(59),
            "mutedPeers": .list([.string(peer.id)])
        ]))
        let timerItem = try XCTUnwrap(h.runtime.contributions(LoomPluginPoint.timer).first { $0.entryID == "schedule" })
        let timerSession = try h.runtime.open(timerItem, context: .timer)
        var timerDone = false
        timerSession.run { timerDone = true }
        XCTAssertTrue(waitFor { timerDone })
        XCTAssertEqual(timerSession.recentEvents.first(where: { $0.name == "quietHours" })?.args, [.bool(true)])
        XCTAssertNil(storeSession.get("windowActive"))
        XCTAssertTrue(notices.isEmpty)

        let msgItem = try XCTUnwrap(h.runtime.contributions(.newMessage(message)).first { $0.entryID == "guard" })
        let msgSession = try h.runtime.open(msgItem, context: .newMessage(message))
        var msgDone = false
        msgSession.run { msgDone = true }
        XCTAssertTrue(waitFor { msgDone })
        XCTAssertEqual(msgSession.recentEvents.first(where: { $0.name == "quietHoursMessage" })?.args, [.int(1)])
        XCTAssertNil(storeSession.get("suppressedCount"))

        let (panelSession, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        defer { panelSession.cancel() }
        let toggleBtn = try XCTUnwrap(view.elements(where: { $0.style.id == "toggle-focus" }).first)
        XCTAssertTrue(view.automationTap(toggleBtn))
        XCTAssertTrue(waitFor { self.field(storeSession.get("config"), "enabled") == .bool(false) })
    }

    func testRemindersMessageMenuWidgetAndDueTimer() throws {
        let h = try makeHarness(slug: "reminders")
        var notices: [String] = []
        h.runtime.showNotification = { _, text in notices.append(text) }

        let (menuSession, menuView) = try openView(runtime: h.runtime, package: h.package, entryID: "remind")
        XCTAssertTrue((menuView.runtime.value(of: "noteDraft")?.asString ?? "").contains("TelegramEngine"))
        let preset = try XCTUnwrap(menuView.elements(where: { $0.style.id == "preset-15m" }).first)
        XCTAssertTrue(menuView.automationTap(preset))
        pump(0.1)
        menuSession.cancel()

        let storeSession = h.registry.storeSession(h.package.manifest.id)
        XCTAssertEqual(storeSession.get("reminders")?.asList?.count, 3)

        let (widgetSession, widgetView) = try openView(runtime: h.runtime, package: h.package, entryID: "widget")
        XCTAssertEqual(widgetView.elements(where: { $0.style.id == "widget-count" }).first?.style.text, "3")
        let firstDone = try XCTUnwrap(widgetView.elements(where: { $0.style.id.hasPrefix("wdone-") }).first)
        XCTAssertTrue(widgetView.automationTap(firstDone))
        pump(0.1)
        widgetView.updateNow()
        XCTAssertEqual(widgetView.elements(where: { $0.style.id == "widget-count" }).first?.style.text, "2")
        widgetSession.cancel()

        setStore(storeSession, "reminders", .list([
            .record([
                "id": .string("due-1"),
                "messageId": .string(message.id),
                "peerId": .string(peer.id),
                "title": .string("Ship sample plugins"),
                "dueAt": .int(100),
                "done": .bool(false),
                "notified": .bool(false)
            ])
        ]))
        let timerItem = try XCTUnwrap(h.runtime.contributions(LoomPluginPoint.timer).first { $0.entryID == "check" })
        let timerSession = try h.runtime.open(timerItem, context: .timer)
        var finished = false
        timerSession.run { finished = true }
        XCTAssertTrue(waitFor { finished })
        XCTAssertEqual(timerSession.recentEvents.first(where: { $0.name == "dueReminders" })?.args, [.int(1)])
        XCTAssertNil(storeSession.get("lastFiredCount"))
        XCTAssertTrue(notices.isEmpty)
    }

    func testLinkCollectorMediaReadStarAndBackgroundCapture() throws {
        let customBackend = UrlMessageBackend()
        let h = try makeHarness(slug: "link-collector", backend: customBackend)

        let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        XCTAssertNotNil(view.elements(where: { $0.style.id == "link-preview-card" }).first)
        let starBtn = try XCTUnwrap(view.elements(where: { $0.style.id.hasPrefix("star-") }).first)
        XCTAssertTrue(view.automationTap(starBtn))
        pump(0.1)
        let storeSession = h.registry.storeSession(h.package.manifest.id)
        XCTAssertEqual(storeSession.get("starred")?.asList?.count, 1)
        session.cancel()

        let bgItem = try XCTUnwrap(h.runtime.contributions(.newMessage(message)).first { $0.entryID == "capture" })
        let bgSession = try h.runtime.open(bgItem, context: .newMessage(message))
        var done = false
        bgSession.run { done = true }
        XCTAssertTrue(waitFor { done })
        let found = bgSession.recentEvents.first(where: { $0.name == "linkFound" })?.args.first
        XCTAssertEqual(found.flatMap { field($0, "url")?.asString }, "https://loom.dev/spec")
        XCTAssertNil(storeSession.get("collected"))
    }

    func testGiftStarsTrackerPanelWidgetCatalogAndBackgroundSnapshot() throws {
        let h = try makeHarness(slug: "gift-stars-tracker")

        let (panelSession, panelView) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        XCTAssertNotNil(panelView.elements(where: { $0.style.id == "stars-balance" }).first)
        XCTAssertNotNil(panelView.elements(where: { $0.style.id == "stars-chart" }).first)
        let tabs = try XCTUnwrap(panelView.elements(where: { $0.style.id == "tracker-tabs" }).first)
        if let action = tabs.style.onChange {
            panelView.runtime.perform(action: action, on: tabs, arguments: [.int(1)])
        }
        pump(0.1)
        panelView.updateNow()
        XCTAssertTrue(panelView.elements(where: { $0.style.id.hasPrefix("tx-") }).count >= 1)
        if let action = tabs.style.onChange {
            panelView.runtime.perform(action: action, on: tabs, arguments: [.int(2)])
        }
        pump(0.1)
        panelView.updateNow()
        XCTAssertTrue(allText(in: panelView).contains("Blue Star"))
        panelSession.cancel()

        let (widgetSession, widgetView) = try openView(runtime: h.runtime, package: h.package, entryID: "widget")
        XCTAssertNotNil(widgetView.elements(where: { $0.style.id == "widget-stars" }).first)
        widgetSession.cancel()

        let timerItem = try XCTUnwrap(h.runtime.contributions(LoomPluginPoint.timer).first { $0.entryID == "snapshot" })
        let timerSession = try h.runtime.open(timerItem, context: .timer)
        var done = false
        timerSession.run { done = true }
        XCTAssertTrue(waitFor { done })
        let snapshot = timerSession.recentEvents.first(where: { $0.name == "balanceSnapshot" })?.args.first
        XCTAssertEqual(snapshot.flatMap { field($0, "amount") }, .int(12850))
        XCTAssertNil(h.registry.storeSession(h.package.manifest.id).get("lastAmount"))
    }

    func testReadLaterSaveAndDynamicChatListBadgeWithHiddenChatGuard() throws {
        var hiddenPeers: Set<String> = []
        let h = try makeHarness(slug: "read-later", isPeerVisible: { !hiddenPeers.contains($0.id) })

        let (session, view) = try openView(runtime: h.runtime, package: h.package, entryID: "panel")
        defer { session.cancel() }

        XCTAssertEqual(h.runtime.badgeTitle(for: peer), "Read")

        hiddenPeers.insert(peer.id)
        XCTAssertNil(h.runtime.badgeTitle(for: peer))
        hiddenPeers.remove(peer.id)
        XCTAssertEqual(h.runtime.badgeTitle(for: peer), "Read")

        let toggles = view.elements(where: { $0.style.id.hasPrefix("toggle-") })
        XCTAssertEqual(toggles.count, 2)
        for btn in toggles {
            if let fresh = view.elements(where: { $0.style.id == btn.style.id }).first {
                XCTAssertTrue(view.automationTap(fresh))
                pump(0.08)
                view.updateNow()
            }
        }
        XCTAssertNil(h.runtime.badgeTitle(for: peer))
    }

    func testPluginGalleryLoadsAndRendersAllTenPluginsAtUserTrust() throws {
        let pages = LoomPluginGallery.pages
        XCTAssertEqual(pages.count, 10)
        XCTAssertEqual(Set(pages.map(\.slug)), Set(slugs))
        for page in pages {
            let preview = LoomPluginGallery.preview(for: page, theme: .dark)
            let doc = try LoomCompiler.compile(
                page.source,
                libraries: LoomPluginLibraries.declarations(),
                trust: .user,
                modules: preview.moduleResolver,
                sourceID: preview.sourceID
            )
            let view = LoomView(document: doc, context: preview.context, initialState: preview.initialState, trust: .user)
            view.images = preview.images
            view.frame = CGRect(x: 0, y: 0, width: 390, height: 560)
            view.startSources()
            view.updateNow()
            pump(0.08)
            view.updateNow()
            XCTAssertGreaterThan(view.runtime.liveElements, 5, page.slug)
            view.runtime.stopSources()
        }
    }
}

private final class UrlMessageBackend: TelegramReadBackend {
    private let mock = TelegramReadMockBackend(mode: .populated)

    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments, emit: @escaping (Value) -> Void,
               complete: @escaping () -> Void) -> () -> Void {
        if source == .messagesGet {
            emit(TelegramReadRecords.message(
                id: "message:2:42:0:99",
                peerId: "peer:2:42",
                text: "Check the new design spec at https://loom.dev/spec for details.",
                timestamp: 1_795_349_000,
                isIncoming: true,
                isRead: false
            ))
            complete()
            return {}
        }
        return mock.start(source, arguments: arguments, emit: emit, complete: complete)
    }
}
