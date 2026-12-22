import AppKit
import Foundation
import LoomCore
import LoomStore
import LoomTelegramAPI
@_spi(LoomTools) import LoomUI
import XCTest
@_spi(LoomPluginTools) @testable import LoomPlugins

final class SamplePluginTests: PluginArchiveTestCase {
    private let slugs = [
        "inbox-zero", "chat-insights", "smart-search", "translate-summarize", "quick-replies",
        "focus-mode", "reminders", "link-collector", "gift-stars-tracker", "read-later"
    ]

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

    private func waitFor(_ condition: () -> Bool) -> Bool {
        let deadline = Date(timeIntervalSinceNow: 5)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        return condition()
    }
}
