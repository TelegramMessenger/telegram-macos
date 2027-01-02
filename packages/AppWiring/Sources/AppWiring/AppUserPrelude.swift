import Foundation
import InputDataUI
import LoomUI
import LoomUpdates

public final class AppUserPrelude {
    private typealias Listed = (id: String, url: URL)

    public var restoresStaleLaunchIndex = false
    public var checkout: (String) -> URL? = { _ in nil }
    private let resolver: LoomScreenResolver, stamp: AppStamp, bundles: URL?
    private let baseline: () -> LoomBaselineSources?
    private var installed = false, warming = false
    private let queue = DispatchQueue(label: "org.telegram.loom-prelude", qos: .utility)
    private static let slowest: Set = ["chat.screen", "chat.history.list.drawn"]
    private lazy var listed: [Listed] = LoomScreenCatalog.bundledScreens(in: bundles).sorted { Self.slowest.contains($0.id) && !Self.slowest.contains($1.id) }

    init(resolver: LoomScreenResolver, stamp: AppStamp, bundles: URL?, baseline: @escaping () -> LoomBaselineSources?) {
        (self.resolver, self.stamp, self.bundles, self.baseline) = (resolver, stamp, bundles, baseline)
    }

    public func launch() {
        guard !installed, let userPrelude = resolver.userPrelude else { return }
        install(userPrelude, warm: false)
        if !userPrelude.isPrimed { userPrelude.refresh() }
    }

    func accountReady() {
        guard let userPrelude = resolver.userPrelude else { return }
        guard installed else { return install(userPrelude, warm: true) }
        warming = true
        userPrelude.refresh()
    }

    func revisionChanged() {
        guard installed, warming else { return }
        resolver.userPrelude?.refresh()
    }

    private func install(_ userPrelude: LoomUserPrelude, warm: Bool) {
        (installed, warming) = (true, warm)
        userPrelude.restoresStaleLaunchIndex = restoresStaleLaunchIndex
        userPrelude.onWarm = { summary in
            NSLog("Loom user prelude: %d screens in %.2f s (%d compiled, %d cached, %d failed, %d skipped, %d unaffected)", summary.screens, summary.seconds, summary.compiled, summary.cached, summary.failed, summary.skipped, summary.unaffected)
        }
        userPrelude.install(resolver: resolver, abi: self.stamp.launch, cacheDirectory: self.cacheDirectory, servedKey: { LoomScreenResolver.versioning?.screen($0) ?? "" }, screens: { completion in
            DispatchQueue.main.async { [self] in screens(completion) }
        }, warm: warm, bundled: bundles.flatMap { app in stamp.build.map { (app.appendingPathComponent("OfficialPages", isDirectory: true), $0) } })
    }

    var cacheRoot: URL?
    private var cacheDirectory: URL? {
        guard let caches = cacheRoot ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first, let overrides = resolver.directory else { return nil }
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Telegram", isDirectory: true)
            .appendingPathComponent("Loom Prelude", isDirectory: true)
            .appendingPathComponent(overrides.lastPathComponent, isDirectory: true)
    }

    private func screens(_ completion: @escaping ([LoomUserPrelude.Screen]?) -> Void) {
        let served = LoomUpdater.shared?.store.servedHashes ?? [:]
        queue.async { [self] in
            if listed.first?.url.pathExtension == "loom" {
                return completion(make(served, sources: { served[$0] == nil ? $1.deletingPathExtension().path + ".loom" : nil }, catalog: nil))
            }
            DispatchQueue.main.async { [self] in
                guard let baseline = baseline() else {
                    return queue.async { [self] in completion(make(served, sources: { _, _ in nil }, catalog: nil)) }
                }
                _ = baseline.sources(served: served) { [self] result in
                    guard case let .success(catalog) = result else { return completion(nil) }
                    queue.async { [self] in
                        let sources = catalog.sources(served: served).mapValues { $0.path }
                        completion(make(served, sources: { id, _ in sources[id] }, catalog: catalog))
                    }
                }
            }
        }
    }

    private func make(_ served: [String: String], sources: (String, URL) -> String?, catalog: LoomBaselineSources.Catalog?) -> [LoomUserPrelude.Screen] {
        let paths = listed.map { ($0.id, checkout($0.id)?.path ?? sources($0.id, $0.url), $0.url) }
        let folders = Dictionary(uniqueKeysWithValues: Set(paths.compactMap { $0.1.map { ($0 as NSString).deletingLastPathComponent } }).map { folder in
            (folder, (path: URL(fileURLWithPath: folder).resolvingSymlinksInPath().path, modules: LoomModules.fileResolver(root: URL(fileURLWithPath: folder)) { url, data in
                if let catalog, catalog.digest(of: url) != LoomUpdateFormat.sha256(data) {
                    throw LoomOverrideError("\(url.lastPathComponent) is not the signed source of this build")
                }
            }))
        })
        return paths.map { id, path, url in
            let resolved = path.flatMap { folders[($0 as NSString).deletingLastPathComponent] }
            return LoomUserPrelude.Screen(id: id, servedKey: served[id] ?? "", sourceID: resolved.map { $0.path + "/" + id + ".loom" }, modules: resolved?.modules, page: { served[id] == nil ? FileManager.default.contents(atPath: url.deletingPathExtension().path + ".loomb") : nil }) {
                path.flatMap { file in catalog != nil ? catalog?.verifiedData(URL(fileURLWithPath: file)) : FileManager.default.contents(atPath: file) }
            }
        }
    }
}
