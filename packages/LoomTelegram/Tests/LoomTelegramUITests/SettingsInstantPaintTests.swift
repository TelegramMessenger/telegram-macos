import AppKit
import XCTest
@testable import LoomCore
@testable import LoomTelegram
@testable import LoomUI
import LoomCompiler

final class SettingsInstantPaintTests: XCTestCase {
    private var windows: [NSWindow] = []

    override func tearDown() {
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
        super.tearDown()
    }

    private func packagesRoot() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root
    }

    private func loadDocument(_ relativePath: String) throws -> Document {
        let url = packagesRoot().appendingPathComponent(relativePath)
        return try Document(data: LoomScreenBuild.binary(at: url, profile: .telegram))
    }

    private func mount(_ document: Document, libraries: LoomLibraries, size: NSSize = NSSize(width: 600, height: 900)) -> LoomView {
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: document, context: context, frame: NSRect(origin: .zero, size: size), trust: .app)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        windows.append(window)
        view.updateNow()
        return view
    }

    private func collectElements(_ root: Element, _ match: (Element) -> Bool) -> [Element] {
        var out: [Element] = []
        func visit(_ e: Element) {
            if match(e) { out.append(e) }
            e.children.forEach(visit)
        }
        visit(root)
        return out
    }

    private func shimmerLayerCount(in root: CALayer?) -> Int {
        guard let root else { return 0 }
        var total = 0
        func visit(_ layer: CALayer) {
            if layer is LoomShimmerBandLayer || layer is LoomShimmerLayer {
                total += 1
            }
            layer.sublayers?.forEach(visit)
        }
        visit(root)
        return total
    }

    private func maxRenderedY(in view: LoomView) -> CGFloat {
        var maxY: CGFloat = 0
        func visit(_ e: Element) {
            if e.frame.height > 0 {
                maxY = max(maxY, view.rect(of: e).maxY)
            }
            e.children.forEach(visit)
        }
        visit(view.runtime.root)
        return maxY
    }

    private struct ScreenFixture {
        let name: String
        let loomb: String
        let source: String
        let initialRowId: String
        let loadedRowId: String
        let payload: Value
    }

    private func fixtures() -> [ScreenFixture] {
        let privacyKinds = ["phoneNumber", "presence", "groupInvitations", "voiceCalls", "profilePhoto", "bio", "gifts", "birthday", "savedMusic", "forwards", "voiceMessages", "messages"]
        let privacyRecord = Value.record(Dictionary(uniqueKeysWithValues: privacyKinds.map { ($0, Value.string("Contacts")) }))
        return [
            ScreenFixture(
                name: "stickers.installed",
                loomb: "StickerSettingsUI/Sources/StickerSettingsUI/Loom/stickers.installed.loomb",
                source: "installedStickers.state",
                initialRowId: "pack-skeleton-0",
                loadedRowId: "pack-1",
                payload: .record([
                    "ready": .bool(true), "suggest": .string("all"), "loop": .bool(true), "dynamicOrder": .bool(true),
                    "featuredCount": .int(10), "featuredUnread": .int(43), "hasEmoji": .bool(true),
                    "quick": .string("emoji:1"), "quickLoading": .bool(false), "quickLabel": .string("👍"),
                    "packs": .list((1...5).map { i in .record(["id": .string("\(i)"), "title": .string("Pack \(i)"), "shortName": .string("p\(i)"), "count": .int(20 + i), "thumbnail": .string("")]) }),
                ])
            ),
            ScreenFixture(
                name: "settings.privacy",
                loomb: "SettingsUI/Sources/SettingsUI/Loom/settings.privacy.loomb",
                source: "privacySecurity.state",
                initialRowId: "twoStep",
                loadedRowId: "messages",
                payload: .record([
                    "loaded": .bool(true), "twoStep": .string("on"), "passkeys": .bool(false), "passkeysOn": .bool(false),
                    "passcode": .bool(true), "blocked": .int(2), "globalTimer": .string("1 week"),
                    "loginEmail": .bool(false), "hasEmail": .bool(false), "emailPattern": .string(""),
                    "privacyLoaded": .bool(true), "privacy": privacyRecord, "accountTimeout": .string("6 months"),
                    "sensitive": .bool(false), "sensitiveOn": .bool(false), "suggestions": .bool(true),
                    "webSessions": .bool(false), "secretPreview": .bool(false), "secretPreviewOn": .bool(false),
                ])
            ),
            ScreenFixture(
                name: "settings.appearance",
                loomb: "SettingsUI/Sources/SettingsUI/Loom/settings.appearance.loomb",
                source: "appearance.state",
                initialRowId: "theme_preview",
                loadedRowId: "theme.dayClassic",
                payload: .record([
                    "ready": .bool(true), "preview": .string("1"), "bubbled": .bool(false), "backdrop": .string("#ffffffff"), "previewBorder": .bool(true),
                    "themes": .list([.record(["id": .string("dayClassic"), "title": .string("Day Classic"), "image": .string("theme:dayClassic")])]),
                    "selectedTheme": .string("dayClassic"), "themeInfo": .record([:]),
                    "accents": .list([.record(["id": .string("a0"), "color": .string("#3e88f7ff"), "inner": .list([]), "selected": .bool(true), "cloud": .bool(false), "label": .string("Blue")])]),
                    "currentAccent": .bool(false), "currentAccentLabel": .string(""), "ring": .string("#ffffffff"), "dark": .bool(false),
                    "nameColor": .string("appearance.nameColor:1"), "nameColorWidth": .int(24), "monochrome": .bool(false), "monochromeContent": .bool(false),
                    "sizes": .list([11, 12, 13, 14, 15, 16, 17, 18].map { .int($0) }), "sizeIndex": .int(2),
                    "fonts": .list([.record(["title": .string("System"), "id": .string("system")])]), "font": .string("System"),
                    "autoNight": .string("disabled"), "autoNightActive": .bool(false), "dock": .list([]), "dockHeight": .int(0),
                    "isSystem": .bool(false), "hasCloud": .bool(false), "canReset": .bool(false),
                ])
            ),
            ScreenFixture(
                name: "settings.folders",
                loomb: "SidebarUI/Sources/SidebarUI/Loom/settings.folders.loomb",
                source: "folders.list",
                initialRowId: "folder-skeleton-0",
                loadedRowId: "2",
                payload: .record([
                    "ready": .bool(true), "premium": .bool(true), "limit": .int(10), "maxLimit": .int(20), "sidebar": .bool(false), "showTags": .bool(false),
                    "filters": .list([.record(["id": .string("2"), "all": .bool(false), "title": .string("Work"), "spans": .list([.record(["text": .string("Work")])]), "icon": .string("folders:icon"), "iconWidth": .int(24), "count": .int(5), "tag": .string(""), "tagWidth": .int(0), "tagHeight": .int(0), "shared": .bool(false)])]),
                    "suggested": .list([]), "thumbTop": .string("folders:top"), "thumbLeft": .string("folders:left"), "thumbWidth": .int(100), "thumbHeight": .int(70),
                ])
            ),
            ScreenFixture(
                name: "settings.sessions",
                loomb: "SessionsUI/Sources/SessionsUI/Loom/settings.sessions.loomb",
                source: "sessions.list",
                initialRowId: "session-skeleton-current",
                loadedRowId: "0",
                payload: .record([
                    "loaded": .bool(true),
                    "current": .record(["id": .string("0"), "icon": .string("sessionIcon:0:c"), "title": .string("MacBook Pro"), "app": .string("Telegram 12.1"), "location": .string("192.0.2.1"), "date": .string("online"), "current": .bool(true)]),
                    "incomplete": .list([]),
                    "others": .list([.record(["id": .string("1"), "icon": .string("sessionIcon:1:c"), "title": .string("iPhone"), "app": .string("Telegram iOS"), "location": .string("192.0.2.2"), "date": .string("Nov 20"), "current": .bool(false)])]),
                    "hasOthers": .bool(true), "ttlText": .string("6 months"), "ttlOptions": .list([]),
                ])
            ),
        ]
    }

    func testSettingsScreensWithPlaceholdersPaintImmediatelyWithDelayedSources() throws {
        for fixture in fixtures() {
            let doc = try loadDocument(fixture.loomb)
            XCTAssertNil(doc.meta["ready"], "\(fixture.name) must not block navigation with meta ready")

            let libraries = LoomTelegramLibraries.registry()
            var subscribed = false
            var delivered = false
            libraries.implementSource(fixture.source) { _, _, update in
                subscribed = true
                var cancelled = false
                DispatchQueue.main.async {
                    guard !cancelled else { return }
                    delivered = true
                    update(fixture.payload)
                }
                return { cancelled = true }
            }

            let view = mount(doc, libraries: libraries)

            XCTAssertTrue(subscribed, "\(fixture.name) did not subscribe to its source while mounting")
            XCTAssertFalse(delivered, "\(fixture.name) first paint waited for a main queue turn, so it would wait for a delayed source")
            XCTAssertNotNil(view.element(id: fixture.initialRowId), "\(fixture.name) missing initial element \(fixture.initialRowId)")
            let initialTexts = collectElements(view.runtime.root) { $0.kind == .text && !$0.style.text.isEmpty }
            XCTAssertFalse(initialTexts.isEmpty, "\(fixture.name) first frame rendered no text")
            XCTAssertGreaterThan(maxRenderedY(in: view), 200, "\(fixture.name) first frame height too small")
            XCTAssertGreaterThan(shimmerLayerCount(in: view.layer), 0, "\(fixture.name) first frame has no active shimmer layers")

            let deadline = Date().addingTimeInterval(10)
            while !delivered && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
            XCTAssertTrue(delivered, "\(fixture.name) delayed source did not fire")
            view.updateNow()
            XCTAssertNotNil(view.element(id: fixture.loadedRowId), "\(fixture.name) missing loaded element \(fixture.loadedRowId)")
            XCTAssertEqual(shimmerLayerCount(in: view.layer), 0, "\(fixture.name) left shimmer layers behind after load")
        }
    }

    func testDataAndStoragePaintsAfterBothSettingsSnapshotsWhileUsageIsPending() throws {
        let document = try loadDocument("DataUsageUI/Sources/DataUsageUI/Loom/settings.data_storage.loomb")
        XCTAssertEqual(document.meta["ready"], .string("loaded"))
        XCTAssertEqual(document.meta["readyWithoutTimeout"], .bool(true))

        let libraries = LoomTelegramLibraries.registry()
        var showPreferences: ((Value) -> Void)?
        var showSpeech: ((Value) -> Void)?
        libraries.implementSource("dataStorage.state") { _, _, update in
            showPreferences = update
            return { showPreferences = nil }
        }
        libraries.implementSource("dataStorage.speech") { _, _, update in
            showSpeech = update
            return { showSpeech = nil }
        }
        let view = mount(document, libraries: libraries)

        var preferences: [String: Value] = [
            "ready": .bool(true), "storage": .string(""), "network": .string(""),
            "autoDownload": .bool(true), "photo": .string("On for all chats"), "video": .string("Up to 10 MB"), "file": .string("Off"),
            "resetEnabled": .bool(false), "folder": .string("~/Downloads"), "autoplayGifs": .bool(true), "autoplayVideos": .bool(true),
            "proxy": .string("Disabled"), "canSensitive": .bool(false), "sensitive": .bool(false),
            "exportTitle": .string("Export Telegram Data"), "exportInfo": .string("Info"),
        ]
        XCTAssertNil(view.element(id: "storage"))
        try XCTUnwrap(showPreferences)(.record(preferences))
        view.updateNow()
        XCTAssertNil(view.element(id: "storage"))

        try XCTUnwrap(showSpeech)(.record(["ready": .bool(true), "available": .bool(false)]))
        view.updateNow()
        XCTAssertNotNil(view.element(id: "proxy"))
        let pending = try XCTUnwrap(view.element(id: "storage"))
        XCTAssertEqual(collectElements(pending) { $0.kind == .text }.map(\.style.text), ["DataAndStorage.StorageUsage"])
        XCTAssertEqual(shimmerLayerCount(in: view.layer), 0)

        preferences["storage"] = .string("2.1 GB")
        try XCTUnwrap(showPreferences)(.record(preferences))
        view.updateNow()
        let loaded = try XCTUnwrap(view.element(id: "storage"))
        XCTAssertEqual(collectElements(loaded) { $0.kind == .text }.map(\.style.text), ["DataAndStorage.StorageUsage", "2.1 GB"])
    }

    func testStickersInstalledSwapsRealRowsWithoutLayoutJump() throws {
        let doc = try loadDocument("StickerSettingsUI/Sources/StickerSettingsUI/Loom/stickers.installed.loomb")
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("installedStickers.state") { _, _, update in
            push = update
            update(.record([
                "ready": .bool(false), "suggest": .string("all"), "loop": .bool(true), "dynamicOrder": .bool(true),
                "featuredCount": .int(0), "featuredUnread": .int(-1), "hasEmoji": .bool(false),
                "quick": .string(""), "quickLoading": .bool(true), "quickLabel": .string(""), "packs": .list([]),
            ]))
            return { push = nil }
        }

        let view = mount(doc, libraries: libraries, size: NSSize(width: 600, height: 1100))
        let staticIds = ["suggest", "loopAnimatedStickers", "trending", "archived", "customEmoji", "quickReaction", "dynamicPackOrder"]
        var beforeFrames: [String: CGRect] = [:]
        for id in staticIds {
            beforeFrames[id] = view.rect(of: try XCTUnwrap(view.element(id: id), id))
        }
        var skeletonFrames: [CGRect] = []
        for i in 0..<5 {
            let rect = view.rect(of: try XCTUnwrap(view.element(id: "pack-skeleton-\(i)"), "pack-skeleton-\(i)"))
            XCTAssertEqual(rect.height, 50, accuracy: 0.5)
            skeletonFrames.append(rect)
        }
        XCTAssertEqual(beforeFrames["quickReaction"]?.height ?? 0, 42, accuracy: 0.5)
        XCTAssertGreaterThan(shimmerLayerCount(in: view.layer), 0)

        try XCTUnwrap(push)(.record([
            "ready": .bool(true), "suggest": .string("all"), "loop": .bool(true), "dynamicOrder": .bool(true),
            "featuredCount": .int(12), "featuredUnread": .int(43), "hasEmoji": .bool(true),
            "quick": .string("emoji:1"), "quickLoading": .bool(false), "quickLabel": .string("👍"),
            "packs": .list((1...5).map { i in
                .record(["id": .string("\(i)"), "title": .string("Pack \(i)"), "shortName": .string("p\(i)"), "count": .int(20 + i), "thumbnail": .string("")])
            }),
        ]))
        view.updateNow()

        for id in staticIds {
            let after = view.rect(of: try XCTUnwrap(view.element(id: id), id))
            let before = try XCTUnwrap(beforeFrames[id])
            XCTAssertEqual(after.minY, before.minY, accuracy: 0.5, "\(id) jumped vertically")
            XCTAssertEqual(after.height, before.height, accuracy: 0.5, "\(id) changed height")
        }
        for i in 0..<5 {
            let after = view.rect(of: try XCTUnwrap(view.element(id: "pack-\(i + 1)"), "pack-\(i + 1)"))
            XCTAssertEqual(after.minY, skeletonFrames[i].minY, accuracy: 0.5, "pack-\(i + 1) jumped vertically")
            XCTAssertEqual(after.height, 50, accuracy: 0.5, "pack-\(i + 1) height mismatch")
        }
        XCTAssertNil(view.element(id: "trendingLoading"))
        XCTAssertNil(view.element(id: "quickReactionLoading"))
        XCTAssertNil(view.element(id: "pack-skeleton-0"))
        XCTAssertEqual(shimmerLayerCount(in: view.layer), 0)
    }
}
