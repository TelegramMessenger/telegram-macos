import ChatModeTypes
import PlatformServices
import Foundation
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

    private func request<Result>(_ completion: @escaping (Result?) -> Void, start: @escaping (AccountContext, String) -> Disposable) -> () -> Void {
        let disposable = MetaDisposable()
        DispatchQueue.main.async { [username] in
            guard let context = appDelegate?.activeContext(for: nil) else { return completion(nil) }
            disposable.set(start(context, username))
        }
        return { disposable.dispose() }
    }

    func documents(matching query: String, limit: Int, _ completion: @escaping ([LoomChannelDocument]?) -> Void) -> () -> Void {
        request(completion) { context, username in
            let engine = context.engine
            let documents = namedPeer(username, context: context) |> take(1)
                |> mapToSignal { peer -> Signal<[LoomChannelDocument]?, NoError> in
                    guard let peer, case .channel = peer else { return .single(nil) }
                    let location: SearchMessagesLocation = .peer(peerId: peer.id, fromId: nil, tags: .file, reactions: nil, threadId: nil, minDate: nil, maxDate: nil)
                    return engine.messages.searchMessages(location: location, query: query, state: nil, limit: Int32(limit))
                        |> take(1)
                        |> map { loomChannelDocuments($0.0.messages, channel: peer.id) }
                }
                |> timeout(60.0, queue: Queue.concurrentDefaultQueue(), alternate: .single(nil))
            return documents.start(next: completion)
        }
    }

    func fetchArchive(message: Int32, _ completion: @escaping (URL?) -> Void) -> () -> Void {
        request(completion) { context, username in
            let signal = downloadAppUpdate(account: context.account, source: username, messageId: message)
                |> timeout(600.0, queue: Queue.concurrentDefaultQueue(), alternate: .fail(.archiveLoad))
            return signal.start(next: { result in
                if case let .finished(path) = result { completion(URL(fileURLWithPath: path)) }
            }, error: { _ in completion(nil) })
        }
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
          let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
          let configuration = LoomUpdateStore.Configuration(flavour: flavour, appBuild: build, abi: abi, publicKey: key, directory: support.appendingPathComponent(folder, isDirectory: true), bundles: Bundle.main.resourceURL) else {
        return nil
    }
    return (configuration, channel, support.appendingPathComponent(sourcesFolder, isDirectory: true))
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
    TelegramSkins.verify = { bytes, signature in
        guard let encoded = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              let key = Data(base64Encoded: encoded), key.count == 32, signature.count == 64 else { return false }
        return loomUpdatesVerify(Data("Telegram macOS Official Skin v1\0".utf8) + bytes, signature, key)
    }
    #if !APP_STORE
    TelegramSkins.snapshotContext = { (telegramLoomUI.context, LoomEditorTools.themes) }
    #endif
    TelegramSkins.launchStamp = { LoomUserPreludeScreens.abi }
    TelegramSkins.shared.install(telegramLoomUI.resolver, makeImage: PlatformImage.straightRGBA)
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
            LoomDownloadedScreens.didChange(ids)
            LoomScreenVersions.reconcile(ids)
            LoomUserPreludeScreens.revisionChanged()
        }
    }
    store.onStrings = {
        DispatchQueue.main.async { LoomDownloadedScreens.didChangeStrings() }
    }
    LoomDownloadedScreens.provider = { store.binary(id: $0) }
    LoomDownloadedScreens.report = { store.report(id: $0, problem: $1) }
    LoomDownloadedScreens.added = { store.isAdded(id: $0) }
    store.validateSkin = { TelegramSkins.shared.validateDownloadedOfficial($0, data: $1, signature: $2) }
    store.onSkins = { TelegramSkins.shared.officialSkinsChanged() }
    TelegramSkins.downloaded = { store.skin(id: $0) }
    TelegramSkins.downloadedIDs = { store.skinIDs }
    TelegramSkins.downloadedProblem = { store.reportSkin(id: $0, problem: $1) }
    DeveloperLoomUpdates.status = { store.status }
    store.activate()
    LoomUpdater.install(LoomUpdater(store: store, channel: TelegramLoomUpdateChannel(username: channel)))
}

func loomDownloadedString(_ key: String) -> String? {
    guard let downloaded = LoomUpdater.shared?.store.string(key), _NSLocalizedString(key) == NativeLocalization(key) else { return nil }
    return downloaded
}

func loomLocalized(_ key: String) -> String {
    loomDownloadedString(key) ?? _NSLocalizedString(key)
}

func loomLaunchSkin() {
    TelegramSkins.shared.launch()
    LoomUserPreludeScreens.launch()
}

private final class LoomUpdatesWatch {
    static let shared = LoomUpdatesWatch()
    static let settle: TimeInterval = 10

    private let polling = MetaDisposable()
    private let posts = MetaDisposable()
    private var pending: DispatchWorkItem?
    private var top: Int32?
    private var primed = false

    func start(channel: String) {
        guard LoomUpdater.shared != nil, let context = appDelegate?.activeContext(for: nil) else { return }
        primed = false
        let account = context.account
        let engine = context.engine
        let peer = namedPeer(channel, context: context) |> take(1)
        posts.set((peer |> mapToSignal { peer -> Signal<Int32?, NoError> in
            guard let peer, case .channel = peer else { return .complete() }
            self.polling.set(account.viewTracker.polledChannel(peerId: peer.id).start())
            return engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TopMessage(id: peer.id)) |> map { $0?.id.id }
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] id in
            self?.observed(id)
        }))
    }

    private func observed(_ id: Int32?) {
        defer {
            top = id
            primed = true
        }
        guard primed, id != top else { return }
        posted()
    }

    private func posted() {
        pending?.cancel()
        let check = DispatchWorkItem { [weak self] in
            LoomUpdater.shared?.check { outcome in
                guard outcome == .busy else { return }
                DispatchQueue.main.async { self?.posted() }
            }
        }
        pending = check
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomUpdatesWatch.settle, execute: check)
    }
}

func loomUpdatesAccountReady() {
    if let (_, channel, _) = loomUpdatesConfiguration() {
        LoomUpdatesWatch.shared.start(channel: channel)
    }
    LoomUpdater.shared?.accountReady()
    LoomScreenVersions.reconcile()
    LoomUserPreludeScreens.accountReady()
}

enum LoomScreenVersions {
    private struct Inputs {
        let sources: [String: URL]
        let binaries: [String: URL]
        let served: [String: String]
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
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: flavour, build: build, abi: abi, revision: {
            store?.activeRevision ?? 0
        }, screen: { id in
            store?.servedHash(id: id) ?? ""
        })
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
        var sources: [String: URL] = [:]
        var binaries: [String: URL] = [:]
        var bundledSources = false
        for screen in LoomScreenCatalog.bundledScreens() {
            binaries[screen.id] = screen.url.deletingPathExtension().appendingPathExtension("loomb")
            guard screen.url.pathExtension == "loom" else { continue }
            bundledSources = true
            if served[screen.id] == nil { sources[screen.id] = screen.url }
        }
        guard !bundledSources, let baseline = loomBaselineSources() else {
            completion(Inputs(sources: sources, binaries: binaries, served: served))
            return
        }
        _ = baseline.sources(served: served) { result in
            guard case let .success(catalog) = result else {
                completion(Inputs(sources: [:], binaries: binaries, served: served))
                return
            }
            completion(Inputs(sources: catalog.sources(served: served), binaries: binaries, served: served))
        }
    }

    private static func run(_ resolver: LoomScreenResolver, stale: [String], inputs: Inputs) {
        let versioning = LoomScreenResolver.versioning
        let reconciler = LoomOverrideReconciler(resolver: resolver, baseSource: { id in
            let served = versioning?.screen(id) ?? ""
            guard served == (inputs.served[id] ?? ""), let url = inputs.sources[id] else { return nil }
            return try? String(contentsOf: url, encoding: .utf8)
        }, bundledDocument: { id in
            if let downloaded = LoomDownloadedScreens.provider?(id), let document = try? Document(data: downloaded, limits: .bundled) {
                return document
            }
            guard let url = inputs.binaries[id], let data = try? Data(contentsOf: url) else { return nil }
            return try? Document(data: data, limits: .bundled)
        })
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
    private static var warming = false

    static func launch() {
        guard !installed, let userPrelude = telegramLoomUI.resolver.userPrelude else { return }
        install(userPrelude, warm: false)
    }

    static func accountReady() {
        guard let userPrelude = telegramLoomUI.resolver.userPrelude else { return }
        guard installed else {
            install(userPrelude, warm: true)
            return
        }
        warming = true
        userPrelude.refresh()
    }

    private static func install(_ userPrelude: LoomUserPrelude, warm: Bool) {
        installed = true
        warming = warm
        userPrelude.restoresStaleLaunchIndex = TelegramSkins.restoresStaleLaunchPackage
        userPrelude.onWarm = { summary in
            NSLog("Loom user prelude: %d screens in %.2f s (%d compiled, %d cached, %d failed, %d skipped, %d unaffected)", summary.screens, summary.seconds, summary.compiled, summary.cached, summary.failed, summary.skipped, summary.unaffected)
        }
        userPrelude.install(resolver: telegramLoomUI.resolver, abi: abi, cacheDirectory: cacheDirectory, servedKey: { id in
            LoomScreenResolver.versioning?.screen(id) ?? ""
        }, screens: { completion in
            DispatchQueue.main.async { screens(completion) }
        }, warm: warm)
    }

    static func revisionChanged() {
        guard installed, warming else { return }
        telegramLoomUI.resolver.userPrelude?.refresh()
    }

    static var abi: String {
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

    private typealias Listed = (id: String, folder: String)
    private static let listed: [Listed] = {
        guard let resources = Bundle.main.resourcePath else { return [] }
        var out: [Listed] = []
        for bundle in (try? FileManager.default.contentsOfDirectory(atPath: resources)) ?? [] where bundle.hasSuffix(".bundle") {
            let folder = resources + "/" + bundle + "/Contents/Resources/Loom"
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where file.hasSuffix(".loomb") {
                out.append(Listed(id: String(file.dropLast(".loomb".count)), folder: folder))
            }
        }
        return out
    }()

    private static func screens(_ completion: @escaping ([LoomUserPrelude.Screen]?) -> Void) {
        let served = LoomUpdater.shared?.store.servedHashes ?? [:]
        let queue = DispatchQueue.global(qos: .utility)
        queue.async {
            if let first = listed.first, FileManager.default.fileExists(atPath: first.folder + "/" + first.id + ".loom") {
                return completion(make(listed, served: served, sources: { id, folder in
                    served[id] == nil ? folder + "/" + id + ".loom" : nil
                }, catalog: nil))
            }
            DispatchQueue.main.async {
                guard let baseline = loomBaselineSources() else {
                    return queue.async { completion(make(listed, served: served, sources: { _, _ in nil }, catalog: nil)) }
                }
                _ = baseline.sources(served: served) { result in
                    guard case let .success(catalog) = result else { return completion(nil) }
                    queue.async {
                        let sources = catalog.sources(served: served).mapValues { $0.path }
                        completion(make(listed, served: served, sources: { id, _ in sources[id] }, catalog: catalog))
                    }
                }
            }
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
