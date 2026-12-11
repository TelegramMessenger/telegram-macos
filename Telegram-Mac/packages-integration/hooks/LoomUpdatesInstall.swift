import Cocoa
import CryptoKit
import InputDataUI
import LoomCore
import LoomUI
import LoomUpdates
#if DEBUG
import LoomTools
#endif
import Postbox
import SettingsUI
import SwiftSignalKit
import TelegramCore

private let loomUpdatesChannel = "loom_macos"

private final class TelegramLoomUpdateChannel: LoomUpdateChannel {
    private let username: String

    init(username: String) {
        self.username = username
    }

    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void {
        let disposable = MetaDisposable()
        let username = self.username
        DispatchQueue.main.async {
            guard let account = appDelegate?.activeContext(for: nil)?.account else {
                completion(nil)
                return
            }
            let engine = TelegramEngine(account: account)
            let peer: Signal<EnginePeer?, NoError> = engine.peers.resolvePeerByName(name: username, referrer: nil)
                |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                    if case let .result(peer) = result {
                        return .single(peer)
                    }
                    return .complete()
                }
                |> take(1)
            let documents: Signal<[LoomChannelDocument]?, NoError> = peer
                |> mapToSignal { peer -> Signal<[LoomChannelDocument]?, NoError> in
                    guard let peer, case .channel = peer else {
                        return .single(nil)
                    }
                    let location: SearchMessagesLocation = .peer(peerId: peer.id, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                    return engine.messages.searchMessages(location: location, query: query, state: nil, limit: Int32(limit))
                        |> take(1)
                        |> map { found -> [LoomChannelDocument]? in
                            loomChannelDocuments(found.0.messages, channel: peer.id)
                        }
                }
            let signal = documents
                |> timeout(60.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
            disposable.set(signal.start(next: { documents in
                completion(documents)
            }))
        }
        return { disposable.dispose() }
    }

    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void {
        let disposable = MetaDisposable()
        let username = self.username
        DispatchQueue.main.async {
            guard let account = appDelegate?.activeContext(for: nil)?.account else {
                completion(nil)
                return
            }
            let signal = downloadAppUpdate(account: account, source: username, messageId: message)
                |> timeout(600.0, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.archiveLoad))
            disposable.set(signal.start(next: { result in
                if case let .finished(path) = result {
                    completion(URL(fileURLWithPath: path))
                }
            }, error: { _ in
                completion(nil)
            }))
        }
        return { disposable.dispose() }
    }
}

private func loomChannelDocuments(_ messages: [Message], channel: PeerId) -> [LoomChannelDocument] {
    var documents: [LoomChannelDocument] = []
    for message in messages where message.id.peerId == channel {
        guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile,
              let name = file.fileName, let size = file.size, size > 0 else {
            continue
        }
        documents.append(LoomChannelDocument(message: message.id.id, name: name, size: Int(clamping: size)))
    }
    return documents
}

private func loomUpdatesVerify(_ content: Data, _ signature: Data, _ key: Data) -> Bool {
    #if APP_STORE
    if #available(macOS 10.15, *) {
        return (try? Curve25519.Signing.PublicKey(rawRepresentation: key))?.isValidSignature(signature, for: content) == true
    }
    return false
    #else
    return SignedUpdateFeed.verify(content, signature: signature.base64EncodedString(), publicKey: key.base64EncodedString())
    #endif
}

private func loomUpdatesConfiguration() -> (configuration: LoomUpdateStore.Configuration, channel: String, sources: URL)? {
    let info = Bundle.main.infoDictionary ?? [:]
    var flavour = info["TGLoomFlavour"] as? String
    var abi = info["TGLoomABI"] as? String
    var build = info["CFBundleVersion"] as? String
    var key = info["SUPublicEDKey"] as? String
    var channel = loomUpdatesChannel
    var folder = "Telegram Loom Updates"
    var sourcesFolder = "Telegram Loom Sources"
    #if DEBUG
    let environment = ProcessInfo.processInfo.environment
    guard environment["TG_LOOM_UPDATES"] == "1" else { return nil }
    flavour = environment["TG_LOOM_UPDATES_FLAVOUR"] ?? flavour ?? "beta"
    abi = environment["TG_LOOM_UPDATES_ABI"] ?? abi
    build = environment["TG_LOOM_UPDATES_BUILD"] ?? build
    key = environment["TG_LOOM_UPDATES_KEY"] ?? key
    channel = environment["TG_LOOM_UPDATES_CHANNEL"] ?? channel
    if let profile = environment["TG_ISOLATED_PROFILE"], !profile.isEmpty {
        folder += " \(profile)"
        sourcesFolder += " \(profile)"
    }
    #endif
    guard let flavour, let abi, let build, let key,
          let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
    let root = support.appendingPathComponent("Telegram Loom", isDirectory: true)
    guard let configuration = LoomUpdateStore.Configuration(flavour: flavour, appBuild: build, abi: abi, publicKey: key, directory: root.appendingPathComponent(folder, isDirectory: true), bundles: Bundle.main.resourceURL, legacyCacheRoot: support) else {
        return nil
    }
    return (configuration, channel, root.appendingPathComponent(sourcesFolder, isDirectory: true))
}

private var loomBaselineSourcesInstance: LoomBaselineSources?

func loomBaselineSources() -> LoomBaselineSources? {
    if let loomBaselineSourcesInstance { return loomBaselineSourcesInstance }
    guard let (configuration, channel, directory) = loomUpdatesConfiguration() else { return nil }
    let sources = LoomBaselineSources(configuration: configuration, directory: directory, channel: TelegramLoomUpdateChannel(username: channel), verify: loomUpdatesVerify)
    loomBaselineSourcesInstance = sources
    return sources
}

func installLoomUpdates() {
    defer {
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { LoomScreenVersions.reconcile() }
    }
    guard let (configuration, channel, _) = loomUpdatesConfiguration() else {
        LoomScreenVersions.install(store: nil)
        return
    }
    let store = LoomUpdateStore(configuration: configuration, verify: loomUpdatesVerify)
    LoomScreenVersions.install(store: store)
    store.onProblem = { NSLog("%@", $0) }
    store.onChange = { ids in
        DispatchQueue.main.async {
            LoomScreenVersions.refreshModuleSources()
            LoomDownloadedScreens.didChange(ids)
            LoomScreenVersions.reconcile(ids)
            LoomUserPreludeScreens.revisionChanged()
        }
    }
    LoomDownloadedScreens.provider = { store.binary(id: $0) }
    LoomDownloadedScreens.report = { store.report(id: $0, problem: $1) }
    DeveloperLoomUpdates.status = { store.status }
    store.activate()
    LoomUpdater.install(LoomUpdater(store: store, channel: TelegramLoomUpdateChannel(username: channel)))
}

func loomUpdatesAccountReady() {
    LoomUpdater.shared?.accountReady()
    LoomScreenVersions.reconcile()
    LoomUserPreludeScreens.accountReady()
}

enum LoomScreenVersions {
    private struct Inputs {
        let sources: [String: URL]
        let served: [String: String]
    }

    static var catalog: LoomBaselineSources.Catalog? {
        didSet { refreshModuleSources() }
    }
    private static let bundledScreens = LoomScreenCatalog.bundledScreens()
    private static let binaries = Dictionary(bundledScreens.map { ($0.id, $0.url.deletingPathExtension().appendingPathExtension("loomb")) }, uniquingKeysWith: { first, _ in first })
    static let bundledSources = Dictionary(bundledScreens.filter { $0.url.pathExtension == "loom" }.map { ($0.id, $0.url) }, uniquingKeysWith: { first, _ in first })

    static func isBundledScreen(_ id: String) -> Bool {
        binaries[id] != nil
    }

    private static func bundledSource(_ url: URL, id: String) -> URL {
        #if DEBUG
        if let checkout = LoomLiveRegistry.shared?.sourceURL(for: id) { return checkout }
        #endif
        return url
    }

    static func sources(_ catalog: LoomBaselineSources.Catalog?, served: [String: String]) -> [String: URL] {
        var sources = catalog?.sources(served: served) ?? [:]
        for (id, url) in bundledSources where served[id] == nil {
            sources[id] = bundledSource(url, id: id)
        }
        return sources
    }

    static func activeSources() -> [String: URL] {
        sources(catalog, served: store?.servedHashes ?? [:])
    }

    static func refreshModuleSources() {
        guard let modules = LoomScreenResolver.sources else { return }
        let catalog = self.catalog
        let served = store?.servedHashes ?? [:]
        let active = sources(catalog, served: served)
        let trustedFolders = Set(bundledSources.keys.compactMap { id -> String? in
            guard served[id] == nil, let url = active[id] else { return nil }
            return url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        })
        modules.update(screens: active) { url, data in
            let file = url.resolvingSymlinksInPath().standardizedFileURL
            guard !trustedFolders.contains(file.deletingLastPathComponent().path) else { return }
            guard catalog?.digest(of: file) == LoomUpdateFormat.sha256(data) else {
                throw LoomOverrideError("\(url.lastPathComponent) is not the signed source of this build")
            }
        }
    }

    private static func document(_ id: String) -> Document? {
        if let downloaded = LoomDownloadedScreens.provider?(id) {
            if let document = try? Document(data: downloaded, limits: .bundled) { return document }
            LoomDownloadedScreens.report?(id, "the downloaded screen could not be decoded")
        }
        #if DEBUG
        if let document = LoomScreenSource.liveDocuments?.revisions.snapshot(for: id)?.document { return document }
        #endif
        return binaries[id].flatMap { try? Document(data: Data(contentsOf: $0), limits: .bundled) }
    }

    private static let queue = DispatchQueue(label: "org.telegram.loom-versions", qos: .utility)
    private static var store: LoomUpdateStore?
    static var onPending: (([LoomOverrideRecord]) -> Void)?

    static func install(store: LoomUpdateStore?) {
        self.store = store
        let info = Bundle.main.infoDictionary ?? [:]
        let stampedFlavour = (info["TGLoomFlavour"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let stampedBuild = info["CFBundleVersion"] as? String
        let stampedABI = info["TGLoomABI"] as? String
        let flavour = store?.configuration.flavour ?? stampedFlavour ?? "app"
        let build = store?.configuration.appBuild ?? stampedBuild ?? "0"
        let abi = store?.configuration.abi ?? stampedABI ?? "unstamped"
        var versioning = LoomOverrideVersioning(flavour: flavour, build: build, abi: abi, revision: {
            store?.activeRevision ?? 0
        }, screen: { id in
            store?.servedHash(id: id) ?? ""
        })
        let baseline = loomBaselineSources()
        versioning.baselineDocument = document
        versioning.baselineModules = { id in
            let served = store?.servedHash(id: id)
            if served == nil, let url = bundledSources[id] {
                return LoomModules.fileResolver(root: bundledSource(url, id: id).deletingLastPathComponent())
            }
            if !isBundledScreen(id), let modules = LoomScreenResolver.sources, let url = modules.url(of: id) {
                return LoomModules.fileResolver(root: url.deletingLastPathComponent(), validate: modules.validate)
            }
            guard let source = baseline?.verifiedSource(id: id, servedHash: served) else { return nil }
            return LoomModules.fileResolver(root: source.url.deletingLastPathComponent(), validate: source.validate)
        }
        LoomScreenResolver.versioning = versioning
    }

    static func reconcile(_ ids: Set<String>? = nil) {
        let resolver = telegramLoomUI.resolver
        guard resolver.tracksVersions, resolver.directory != nil else { return }
        queue.async {
            let probe = LoomOverrideReconciler(resolver: resolver, baseSource: { _ in nil }, bundledDocument: { _ in nil })
            let stale = probe.staleIDs(ids)
            guard !stale.isEmpty else { return }
            DispatchQueue.main.async {
                inputs { inputs in
                    queue.async { run(resolver, stale: stale, inputs: inputs) }
                }
            }
        }
    }

    static func noteRedoRequested(_ ids: [String]) {
        let resolver = telegramLoomUI.resolver
        queue.async {
            let reconciler = LoomOverrideReconciler(resolver: resolver, baseSource: { _ in nil }, bundledDocument: { _ in nil })
            for id in ids { reconciler.markRedoRequested(id: id) }
        }
    }

    private static func inputs(_ completion: @escaping (Inputs) -> Void) {
        let served = store?.servedHashes ?? [:]
        let finish: (LoomBaselineSources.Catalog?) -> Void = { catalog in
            completion(Inputs(sources: sources(catalog, served: served), served: served))
        }
        guard bundledSources.isEmpty || !served.isEmpty, let baseline = loomBaselineSources() else {
            finish(nil)
            return
        }
        _ = baseline.sources(served: served) { result in
            if case let .success(loaded) = result { catalog = loaded }
            finish(catalog)
        }
    }

    private static func run(_ resolver: LoomScreenResolver, stale: [String], inputs: Inputs) {
        let versioning = LoomScreenResolver.versioning
        let reconciler = LoomOverrideReconciler(resolver: resolver, baseSource: { id in
            let served = versioning?.screen(id) ?? ""
            guard served == (inputs.served[id] ?? "") else { return nil }
            if let url = inputs.sources[id] { return try? resolver.baselineText(for: id, bundledURL: url) }
            return isBundledScreen(id) ? nil : LoomScreenResolver.sources?.source(of: id)?.text
        }, bundledDocument: document)
        let outcomes = reconciler.reconcile(ids: Set(stale))
        for (id, outcome) in outcomes.sorted(by: { $0.key < $1.key }) {
            NSLog("Loom screen %@ keeps the user's change: %@", id, "\(outcome)")
        }
        let due = reconciler.pending().filter { $0.redoRequested == nil && $0.reason != LoomOverrideReconciler.sourceUnavailable }
        guard !due.isEmpty else { return }
        DispatchQueue.main.async { onPending?(due) }
    }
}

enum LoomUserPreludeScreens {
    private static var installed = false

    static func accountReady() {
        guard let userPrelude = telegramLoomUI.resolver.userPrelude else { return }
        guard !installed else {
            userPrelude.refresh()
            return
        }
        installed = true
        userPrelude.onWarm = { summary in
            NSLog("Loom user prelude: %d screens in %.2f s (%d compiled, %d cached, %d failed, %d skipped)", summary.screens, summary.seconds, summary.compiled, summary.cached, summary.failed, summary.skipped)
        }
        userPrelude.install(resolver: telegramLoomUI.resolver, abi: abi, cacheDirectory: cacheDirectory, servedKey: { id in
            LoomScreenResolver.versioning?.screen(id) ?? ""
        }, screens: { completion in
            DispatchQueue.main.async { screens(completion) }
        })
    }

    static func revisionChanged() {
        guard installed else { return }
        telegramLoomUI.resolver.userPrelude?.refresh()
    }

    private static var abi: String {
        if let stamped = Bundle.main.infoDictionary?["TGLoomABI"] as? String, !stamped.isEmpty {
            return stamped
        }
        let contents = Bundle.main.bundlePath + "/Contents"
        let binaries = ((try? FileManager.default.contentsOfDirectory(atPath: contents + "/MacOS")) ?? []).map { contents + "/MacOS/" + $0 }
            + [contents + "/Frameworks/SharedCore.framework/Versions/Current/SharedCore"]
        let stamps = binaries.sorted().compactMap { path -> String? in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
            let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
            return "\((path as NSString).lastPathComponent):\(Int64(modified)):\(size)"
        }
        return "unstamped-\(Document.formatVersion)-" + LoomOverrideRecord.sha256(stamps.joined(separator: ","))
    }

    private static var cacheDirectory: URL? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first, let overrides = telegramLoomUI.resolver.directory else {
            return nil
        }
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("Loom Prelude", isDirectory: true)
            .appendingPathComponent(overrides.lastPathComponent, isDirectory: true)
    }

    private struct Listed {
        let id: String
        let folder: String
    }

    private static func listed() -> [Listed] {
        guard let resources = Bundle.main.resourcePath else { return [] }
        var out: [Listed] = []
        for bundle in (try? FileManager.default.contentsOfDirectory(atPath: resources)) ?? [] where bundle.hasSuffix(".bundle") {
            let folder = resources + "/" + bundle + "/Contents/Resources/Loom"
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".loomb") {
                out.append(Listed(id: String(file.dropLast(".loomb".count)), folder: folder))
            }
        }
        return out
    }

    private static func screens(_ completion: @escaping ([LoomUserPrelude.Screen]?) -> Void) {
        let listed = listed()
        let served = LoomUpdater.shared?.store.servedHashes ?? [:]
        let bundledSources = listed.first.map { FileManager.default.fileExists(atPath: $0.folder + "/" + $0.id + ".loom") } ?? false
        guard !bundledSources, let baseline = loomBaselineSources() else {
            let sources: (String, String) -> String?
            if bundledSources {
                sources = { id, folder in
                    served[id] == nil ? folder + "/" + id + ".loom" : nil
                }
            } else {
                sources = { _, _ in nil }
            }
            completion(make(listed, served: served, sources: sources, catalog: nil))
            return
        }
        _ = baseline.sources(served: served) { result in
            guard case let .success(catalog) = result else {
                completion(nil)
                return
            }
            let sources = catalog.sources(served: served).mapValues { $0.path }
            completion(make(listed, served: served, sources: { id, _ in sources[id] }, catalog: catalog))
        }
    }

    private static func make(_ listed: [Listed], served: [String: String], sources: (String, String) -> String?, catalog: LoomBaselineSources.Catalog?) -> [LoomUserPrelude.Screen] {
        var folders: [String: (path: String, modules: LoomModuleResolver)] = [:]
        return listed.map { screen in
            var path = sources(screen.id, screen.folder)
            #if DEBUG
            if LoomScreenSource.liveDocuments?.revisions.snapshot(for: screen.id) != nil, let checkout = LoomLiveRegistry.shared?.sourceURL(for: screen.id) {
                path = checkout.path
            }
            #endif
            let folder = path.map { ($0 as NSString).deletingLastPathComponent }
            if let folder, folders[folder] == nil {
                folders[folder] = (URL(fileURLWithPath: folder).resolvingSymlinksInPath().path, modules(root: folder, catalog: catalog))
            }
            let resolved = folder.flatMap { folders[$0] }
            let id = screen.id
            return LoomUserPrelude.Screen(id: id, servedKey: served[id] ?? "", sourceID: resolved.map { $0.path + "/" + id + ".loom" }, modules: resolved?.modules) {
                path.flatMap { read($0, catalog: catalog) }
            }
        }
    }

    private static func read(_ path: String, catalog: LoomBaselineSources.Catalog?) -> Data? {
        if let catalog {
            return catalog.verifiedData(URL(fileURLWithPath: path))
        }
        return FileManager.default.contents(atPath: path)
    }

    private static func modules(root: String, catalog: LoomBaselineSources.Catalog?) -> LoomModuleResolver {
        LoomModules.fileResolver(root: URL(fileURLWithPath: root)) { url, data in
            if let catalog, catalog.digest(of: url) != LoomUpdateFormat.sha256(data) {
                throw LoomOverrideError("\(url.lastPathComponent) is not the signed source of this build")
            }
        }
    }
}
