import AppKit
import Foundation
import LoomCompiler
import LoomCompilerXPC
import LoomCore
import LoomStore
import LoomTelegramAPI
import LoomUI

public struct LoomPluginGalleryPage {
    public let id: String
    public let slug: String
    public let entryID: String
    public let section: String
    public let title: String
    public let summary: String
    public let packageURL: URL
    public let documentPath: String
    public let source: String
    public let manifest: LoomPluginManifest
    public let files: [String: Data]
    public let localizations: [String: [String: String]]
}

public struct LoomPluginGalleryPreview {
    public let context: LoomUIContext
    public let images: LoomImageSource
    public let initialState: [String: Value]
    public let moduleResolver: LoomModuleResolver
    public let sourceID: String
}

public enum LoomPluginGallery {
    private struct Descriptor {
        let slug: String
        let entry: String
        let summary: String
    }

    private static let descriptors: [Descriptor] = [
        Descriptor(slug: "inbox-zero", entry: "panel", summary: "Floating panel of unread mentions & replies across work folders with confirmed mark-read triage."),
        Descriptor(slug: "chat-insights", entry: "panel", summary: "Activity charts per day & hour, top senders, and media breakdown with selectable date ranges."),
        Descriptor(slug: "smart-search", entry: "panel", summary: "Saved searches with media/scope filters, debounced input, and live result counts."),
        Descriptor(slug: "translate-summarize", entry: "menu", summary: "Message context-menu & side panel translator/summarizer with engine capability checks."),
        Descriptor(slug: "quick-replies", entry: "panel", summary: "Variable reply templates with live preview and confirmed draft insertion."),
        Descriptor(slug: "focus-mode", entry: "panel", summary: "Scheduled quiet hours with chat selector, confirmed activation, timers, and background message guard."),
        Descriptor(slug: "reminders", entry: "panel", summary: "Remind-me-about-this-message workflow with timer checks and upcoming reminders widget."),
        Descriptor(slug: "link-collector", entry: "panel", summary: "Searchable link archive gathered from chosen chats with domain filters and previews."),
        Descriptor(slug: "gift-stars-tracker", entry: "panel", summary: "Live Stars balance chart, widget card, gift history, and Star Gift catalog."),
        Descriptor(slug: "read-later", entry: "panel", summary: "Tagged reading queue synced via store with dynamic per-chat unread badges.")
    ]

    public static func pluginsDirectory() -> URL? {
        if let override = ProcessInfo.processInfo.environment["LOOM_PLUGINS_DIR"], !override.isEmpty {
            let url = URL(fileURLWithPath: override, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("inbox-zero/plugin.json").path) {
                return url
            }
        }
        let starts = [
            URL(fileURLWithPath: #filePath).deletingLastPathComponent(),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        ]
        for start in starts {
            var candidate = start
            while candidate.path != "/" {
                let dir = candidate.appendingPathComponent("tools/loom-plugins", isDirectory: true)
                if FileManager.default.fileExists(atPath: dir.appendingPathComponent("inbox-zero/plugin.json").path) {
                    return dir
                }
                candidate.deleteLastPathComponent()
            }
        }
        return nil
    }

    private static let pagesLock = NSLock()
    private static var loadedPages: [LoomPluginGalleryPage]?
    private static var loadingPages = false
    private static let pagesQueue = DispatchQueue(label: "LoomPlugins.galleryPages", qos: .utility)

    public static var pages: [LoomPluginGalleryPage] {
        pagesLock.lock()
        if let loadedPages {
            pagesLock.unlock()
            return loadedPages
        }
        guard Thread.isMainThread, LoomPluginMetadata.usesService else {
            pagesLock.unlock()
            let pages = loadPages()
            pagesLock.lock()
            let result = loadedPages ?? pages
            loadedPages = result
            pagesLock.unlock()
            return result
        }
        let start = !loadingPages
        loadingPages = true
        pagesLock.unlock()
        if start {
            pagesQueue.async { _ = pages }
        }
        return []
    }

    public static func page(_ id: String) -> LoomPluginGalleryPage? {
        pages.first { $0.id == id || $0.slug == id }
    }

    public static func preview(for page: LoomPluginGalleryPage, theme: LoomTheme, locale: Locale = Locale(identifier: "en"),
                               backend: TelegramReadBackend? = nil) -> LoomPluginGalleryPreview {
        let base = preview(manifest: page.manifest, files: page.files, localizations: page.localizations, entryID: page.entryID,
                           documentPath: page.documentPath, storeID: "gallery-plugin-" + page.slug, theme: theme, locale: locale,
                           backend: backend, payload: "demo", arguments: "status")
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        let msg = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        var state = base.initialState
        switch page.slug {
        case "inbox-zero":
            state["selectedPeer"] = .string(peer.id)
        case "chat-insights":
            state["selectedPeer"] = .string(peer.id)
        case "smart-search", "quick-replies", "link-collector", "gift-stars-tracker", "read-later":
            state["activePeer"] = .string(peer.id)
        case "translate-summarize":
            state["activePeer"] = .string(peer.id)
            state["activeMsgId"] = .string(msg.id)
        case "reminders":
            state["targetMsgId"] = .string(msg.id)
        default:
            break
        }
        return LoomPluginGalleryPreview(context: base.context, images: base.images, initialState: state, moduleResolver: base.moduleResolver, sourceID: base.sourceID)
    }

    public static func preview(manifest: LoomPluginManifest, files: [String: Data], localizations: [String: [String: String]]? = nil,
                               entryID: String?, documentPath: String, storeID: String,
                               theme: LoomTheme, locale: Locale = Locale(identifier: "en"), backend: TelegramReadBackend? = nil,
                               payload: String = "", arguments: String = "", simulatesApproval: Bool = true) -> LoomPluginGalleryPreview {
        let store = LoomStore(backend: LoomStoreMemoryBackend())
        let ns = LoomStoreNamespace.document(id: storeID, publisher: .content(hash: "demo", scope: "gallery"))
        let ready = DispatchSemaphore(value: 0)
        store.prepare(ns) { ready.signal() }
        _ = ready.wait(timeout: .now() + 2)
        let storeSession = store.session(ns)

        let grants = manifest.requestedGrants.sorted()
        let activeBackend = backend ?? TelegramReadMockBackend(mode: .populated)
        let readPerms = Set(grants.map(TelegramReadPermission.init(rawValue:)))
        let libraries = LoomLibraries([LoomPluginLibraries.plugin, LoomPluginLibraries.network, LoomPluginLibraries.bot, LoomPluginLibraries.socket])
            .merged(with: .standard)
            .merged(with: LoomStoreLibrary.make(storeSession))
            .merged(with: TelegramReadLibrary.make(backend: activeBackend, grants: readPerms,
                                                   limits: TelegramReadLimits(concurrent: 4, burst: 8, startsPerSecond: 3)))

        libraries.implementSource("plugin.grants") { _, _, emit in
            emit(.list(grants.map(Value.string)))
            return {}
        }
        libraries.implementAsync("plugin.request") { _, call in
            call.reply(.bool(simulatesApproval))
        }
        libraries.implementAsync("plugin.confirm") { _, call in
            call.reply(.bool(simulatesApproval))
        }
        libraries.implementAction("plugin.openPanel") { _, _ in }
        libraries.implementAction("plugin.openPage") { _, _ in }
        libraries.implementAction("plugin.openModal") { _, _ in }
        libraries.implementAsync("plugin.openChat") { _, call in call.reply(.bool(simulatesApproval)) }
        libraries.implementAsync("plugin.openURL") { _, call in call.reply(.bool(simulatesApproval)) }
        libraries.implementAction("plugin.copyText") { _, _ in }
        libraries.implementAsync("plugin.snapshot") { _, call in call.reply(simulatesApproval ? .string("snapshot-preview") : .null) }
        libraries.implementAsync("plugin.share") { _, call in call.reply(.bool(simulatesApproval)) }
        libraries.implementAsync("plugin.pay") { _, call in
            call.reply(.string((simulatesApproval ? LoomPluginPaymentStatus.paid : .cancelled).rawValue))
        }
        libraries.implementAction("plugin.notify") { _, _ in }
        libraries.implementAsync("plugin.notify") { _, call in call.reply(.bool(simulatesApproval)) }
        libraries.implementAsync("plugin.scheduleNotification") { _, call in call.reply(.bool(simulatesApproval)) }
        libraries.implementAction("plugin.cancelNotification") { _, _ in }
        libraries.implementSource("plugin.scheduledNotifications") { _, _, emit in
            emit(.list([]))
            return {}
        }
        libraries.implementAsync("plugin.authorizeMuteSchedule") { _, call in call.reply(.bool(simulatesApproval)) }
        libraries.implementAction("plugin.setBadge") { _, _ in }
        libraries.implementAsync("network.get") { _, call in
            call.fail(.string("networkDenied"))
        }

        let table = localizations.map { LoomPluginPackage.localizedTable($0, locale: locale) }
            ?? LoomPluginPackage.localizedTable(files: files, locale: locale)
        var context = LoomUIContext(theme: theme, localize: { table[$0] ?? $0 })
        context.locale = locale
        context.format = LoomPluginSession.pluralFormatter(table: table, locale: locale)
        context.libraries = libraries
        LoomSandboxNatives.installed.apply(to: &context)

        let entry = manifest.extensions.first { $0.id == entryID } ?? manifest.extensions[0]
        let peer = LoomPluginPeer(namespace: 2, id: 42)
        let msg = LoomPluginMessage(peer: peer, namespace: 0, id: 7)
        let pluginContext: LoomPluginContext
        switch entry.point {
        case .messageMenu: pluginContext = .messageMenu(msg)
        case .message: pluginContext = .message
        case .chatMenu: pluginContext = .chatMenu(peer)
        case .chatHeader: pluginContext = .chatHeader(peer)
        case .chatInputAccessory: pluginContext = .chatInputAccessory(peer: peer, prefix: "")
        case .sidePanel: pluginContext = .sidePanel(peer)
        case .floatingPanel: pluginContext = .floatingPanel(peer)
        case .settings: pluginContext = .settings
        case .tab: pluginContext = .tab
        case .chatListMenu: pluginContext = .chatListMenu
        case .emptyChat: pluginContext = .emptyChat
        case .chatListBadge: pluginContext = .chatListBadge(peer)
        case .link: pluginContext = .link(route: entry.trigger ?? "", payload: payload)
        case .command: pluginContext = .command(name: entry.trigger ?? "", arguments: arguments, peer: peer)
        case .widget: pluginContext = .widget(peer, size: entry.size ?? .medium)
        case .page: pluginContext = .page(peer)
        case .modal: pluginContext = .modal(peer)
        case .overlay: pluginContext = .overlay(entry.overlayTarget ?? .window, peer: peer)
        case .newMessage: pluginContext = .newMessage(msg)
        case .messageEdit, .messageDelete, .reaction, .readState, .typing, .chatListChange, .call, .storyPosted:
            pluginContext = .event(entry.point, TelegramEvent(kind: entry.point.eventKind ?? .newMessage, timestamp: 1_795_000_000, payload: .record([:])))
        case .timer: pluginContext = .timer
        }

        let resolver: LoomModuleResolver = { path, importer in
            guard !path.hasPrefix("/"), path.utf8.count <= 200, !path.contains("\\") else {
                throw LoomCompilation.Failure(message: "Invalid plugin module path")
            }
            let base = (importer ?? documentPath).split(separator: "/").dropLast().joined(separator: "/")
            let resolved = (("/" + base + "/" + path) as NSString).standardizingPath
            let member = String(resolved.dropFirst())
            guard member.hasPrefix("documents/"), member.hasSuffix(".loom"),
                  let data = files[member], let text = String(data: data, encoding: .utf8) else {
                throw LoomCompilation.Failure(message: "Missing plugin module \(path)")
            }
            return LoomModuleSource(id: member, text: text)
        }

        let requested = manifest.requestedGrants
        return LoomPluginGalleryPreview(
            context: context,
            images: LoomPluginImages(
                files: files,
                hostProvider: GalleryHostImages.shared,
                canSeePeer: { _ in true },
                allows: { requested.contains($0) }
            ),
            initialState: ["context": pluginContext.value { requested.contains($0) }],
            moduleResolver: resolver,
            sourceID: documentPath
        )
    }

    public static func compilePreview(_ source: String, page: LoomPluginGalleryPage,
                                      preview: LoomPluginGalleryPreview) throws -> Document {
        let document = try LoomPluginPackage.compileIsolated(source, preview.sourceID, preview.moduleResolver)
        try LoomPluginRuntime.validate(document, manifest: page.manifest)
        return document
    }

    private final class GalleryHostImages: LoomPluginHostImageProvider {
        static let shared = GalleryHostImages()
        private static let palette: [(CGFloat, CGFloat, CGFloat)] = [
            (0.20, 0.56, 0.96), (0.31, 0.72, 0.45), (0.93, 0.52, 0.22),
            (0.60, 0.38, 0.90), (0.88, 0.34, 0.44), (0.18, 0.68, 0.76)
        ]

        func loadHostImage(_ handle: LoomPluginImageHandle, maxPixelSize: Int, completion: @escaping (CGImage?) -> Void) -> LoomImageRequest? {
            let key = handle.key
            let side = min(128, max(32, maxPixelSize))
            var hash = 5381
            for byte in key.utf8 { hash = ((hash << 5) &+ hash) &+ Int(byte) }
            let color = Self.palette[Int(UInt(bitPattern: hash) % UInt(Self.palette.count))]
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                completion(nil)
                return nil
            }
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
            ctx.setFillColor(CGColor(red: color.0, green: color.1, blue: color.2, alpha: 1))
            if key.hasPrefix("peer:") { ctx.fillEllipse(in: rect) }
            else { ctx.fill(rect) }
            completion(ctx.makeImage())
            return nil
        }
    }

    private static func loadPages() -> [LoomPluginGalleryPage] {
        guard let root = pluginsDirectory() else { return [] }
        return descriptors.compactMap { descriptor in
            let folder = root.appendingPathComponent(descriptor.slug, isDirectory: true)
            guard let files = try? LoomPluginPackage.readFiles(folder),
                  let manifestData = files["plugin.json"],
                  manifestData.count <= LoomPluginPackage.maxSource,
                  let manifest = try? LoomPluginMetadata.decode(LoomPluginManifest.self, from: manifestData),
                  (try? manifest.validate()) != nil,
                  let entry = manifest.extensions.first(where: { $0.id == descriptor.entry }),
                  let docPath = manifest.documents[entry.document],
                  let data = files[docPath],
                  let source = String(data: data, encoding: .utf8) else {
                return nil
            }
            return LoomPluginGalleryPage(
                id: "plugin-" + descriptor.slug,
                slug: descriptor.slug,
                entryID: entry.id,
                section: "Plugins",
                title: manifest.name,
                summary: descriptor.summary,
                packageURL: folder,
                documentPath: docPath,
                source: source,
                manifest: manifest,
                files: files,
                localizations: files.filter { $0.key.hasPrefix("l10n/") }.compactMapValues(LoomPluginPackage.localization(from:))
            )
        }
    }

}
