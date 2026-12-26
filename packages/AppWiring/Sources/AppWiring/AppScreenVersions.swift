import Foundation
import InputDataUI
import LoomCore
import LoomUI
import LoomUpdates

public final class AppScreenVersions {
    private typealias Inputs = (sources: [String: URL], binaries: [String: URL], served: [String: String])

    public var onPending: (([LoomOverrideRecord]) -> Void)?
    private let queue = DispatchQueue(label: "org.telegram.loom-versions", qos: .utility)
    private let resolver: LoomScreenResolver, stamp: AppStamp, store: LoomUpdateStore?, bundles: URL?
    private let baseline: () -> LoomBaselineSources?

    init(resolver: LoomScreenResolver, stamp: AppStamp, store: LoomUpdateStore?, bundles: URL?, baseline: @escaping () -> LoomBaselineSources?) {
        (self.resolver, self.stamp, self.store, self.bundles, self.baseline) = (resolver, stamp, store, bundles, baseline)
    }

    func install() {
        let flavour = store?.configuration.flavour ?? stamp.flavour.flatMap { $0.isEmpty ? nil : $0 } ?? "app"
        let build = store?.configuration.appBuild ?? stamp.build ?? "0"
        let abi = store?.configuration.abi ?? stamp.abi ?? "unstamped"
        LoomScreenResolver.versioning = LoomOverrideVersioning(flavour: flavour, build: build, abi: abi, revision: { [store] in store?.activeRevision ?? 0 }, screen: { [store] in store?.servedHash(id: $0) ?? "" })
    }

    public func reconcile(_ ids: Set<String>? = nil) {
        guard resolver.tracksVersions, resolver.directory != nil else { return }
        queue.async { [self] in
            let probe = LoomOverrideReconciler(resolver: resolver, baseSource: { _ in nil }, bundledDocument: { _ in nil })
            let stale = probe.staleIDs(ids)
            guard !stale.isEmpty else { return }
            DispatchQueue.main.async { [self] in
                inputs { [self] inputs in queue.async { [self] in run(stale: stale, inputs: inputs) } }
            }
        }
    }

    public func noteRedoRequested(_ ids: [String]) {
        queue.async { [resolver] in
            let reconciler = LoomOverrideReconciler(resolver: resolver, baseSource: { _ in nil }, bundledDocument: { _ in nil })
            for id in ids { reconciler.markRedoRequested(id: id) }
        }
    }

    private func inputs(_ completion: @escaping (Inputs) -> Void) {
        let served = store?.servedHashes ?? [:]
        var sources: [String: URL] = [:], binaries: [String: URL] = [:], bundledSources = false
        for screen in LoomScreenCatalog.bundledScreens(in: bundles) {
            binaries[screen.id] = screen.url.deletingPathExtension().appendingPathExtension("loomb")
            guard screen.url.pathExtension == "loom" else { continue }
            bundledSources = true
            if served[screen.id] == nil { sources[screen.id] = screen.url }
        }
        guard !bundledSources, let baseline = baseline() else { return completion((sources, binaries, served)) }
        _ = baseline.sources(served: served) { completion(((try? $0.get())?.sources(served: served) ?? [:], binaries, served)) }
    }

    private func run(stale: [String], inputs: Inputs) {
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
        DispatchQueue.main.async { [self] in onPending?(due) }
    }
}
