import AppAnalytics; import PlatformServices
import Foundation
import ColorPalette
import InAppSettings
import class LoomApp.Page
import LoomCore
import LoomTelegram
import LoomUI
@_exported import class LoomUI.LoomDocumentModal
@_exported import class LoomUI.LoomHostText
@_exported import class LoomUI.LoomHostView
@_exported import protocol LoomUI.LoomHostedLayer
@_exported import typealias LoomUI.LoomHostedLayerFactory
@_exported import struct LoomUI.LoomImage
@_exported import protocol LoomUI.LoomMediaSlot
@_exported import protocol LoomUI.LoomNativeControl
@_exported import typealias LoomUI.LoomNativeControlFactory
@_exported import enum LoomUI.LoomModalMorphContext
@_exported import class LoomUI.LoomNavigationHost
@_exported import protocol LoomUI.LoomPageView
@_exported import class LoomUI.LoomPresentationHost
@_exported import class LoomUI.LoomScreenHost
@_exported import class LoomUI.LoomSections
@_exported import struct LoomUI.LoomTheme
@_exported import struct LoomUI.LoomUIContext
@_exported import enum LoomUI.NavigationBarStyle
@_exported import enum LoomUI.ViewControllerStyle
import FoundationUtils; import Colors
import SwiftSignalKit
import TelegramTheme
public final class LoomUIEnvironment {
    private let make: () -> LoomUIContext
    private let themeKey: (() -> AnyHashable)?
    private let retheme: ((inout LoomUIContext) -> Void)?
    private var appliedThemeKey: AnyHashable?
    private var storedContext: LoomUIContext
    public var context: LoomUIContext { currentContext }
    public private(set) var contextBuilds = 1
    public private(set) var themeBuilds = 0
    public let resolver: LoomScreenResolver
    private static let overrideLibraries = LoomTelegramLibraries.registry()
    private static let watchesOverrides: Void = {
        LoomOverrideWatcher.observeDirectory = { path, queue, changed in
            let files = Platform.current.regularFiles
            guard !files.isLink(path) else { return nil }
            let number = { (try? FileManager.default.attributesOfItem(atPath: path))?[.systemFileNumber] as? NSNumber }
            guard let first = number() else { return nil }
            return files.observeDirectory(path, includingItself: true, includingFileWrites: true, queue: queue) { isGone in
                changed(isGone || number() != first)
            }?.cancel
        }
    }()
    public init(overrides: URL? = nil, signer: LoomOverrideSigner? = nil, requireSignatures: Bool = false, overrideTrust: LoomTrust = .user, themeKey: (() -> AnyHashable)? = nil, retheme: ((inout LoomUIContext) -> Void)? = nil, _ make: @escaping () -> LoomUIContext) {
        self.make = make
        self.themeKey = themeKey
        self.retheme = retheme
        self.storedContext = make()
        self.appliedThemeKey = themeKey?()
        var resolver = LoomScreenResolver(directory: overrides, prelude: LoomPrelude.telegram, signer: signer, requireSignatures: requireSignatures)
        resolver.libraries = LoomUIEnvironment.overrideLibraries
        resolver.overrideTrust = overrideTrust
        resolver.grantsAppAccess = true
        if let overrides {
            let watcher = LoomOverrideWatcher.shared(overrides)
            resolver.cache = watcher.cache
            resolver.userPrelude = watcher.userPrelude
            _ = LoomUIEnvironment.watchesOverrides
            watcher.start { [resolver] in resolver.warm(id: $0) }
        }
        self.resolver = resolver
    }
    @discardableResult
    public func refresh() -> LoomUIContext { storedContext = make(); contextBuilds += 1; appliedThemeKey = themeKey?(); return storedContext }
    @discardableResult
    public func refreshTheme() -> LoomUIContext {
        guard let retheme else { return refresh() }
        let key = themeKey?()
        if let key, key == appliedThemeKey { return storedContext }
        retheme(&storedContext); themeBuilds += 1; appliedThemeKey = key; return storedContext
    }
    public var tracksTheme: Bool { themeKey != nil && retheme != nil }
    var currentContext: LoomUIContext { tracksTheme ? refreshTheme() : storedContext }
    public func derived(_ make: @escaping () -> LoomUIContext) -> LoomUIEnvironment {
        LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust, make)
    }
}
public protocol LoomUIContextProviding: AnyObject {
    var loomUI: LoomUIEnvironment { get }
    var loomMedia: LoomNativeControlFactory? { get }
    var loomImages: LoomImageSource? { get }
}
public extension LoomUIContextProviding {
    var loomMedia: LoomNativeControlFactory? { nil }
    var loomImages: LoomImageSource? { nil }
}
public enum LoomDownloadedScreens {
    public static var provider: ((String) -> Data?)?
    public static var report: ((String, String) -> Void)?
    public static var added: ((String) -> Bool)?
    public static func didChange(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        LoomScreenSource.forgetDecodedScreens(); LoomScreenSource.forgetImageNames(ids)
        LoomScreenController.reloadDownloadedScreens(ids); LoomEmbeddedScreen.reloadDownloadedScreens(ids)
    }
    public static func didChangeStrings() { LoomScreenController.relocalizeLiveScreens() }
    static func addedEntry(_ id: String) -> LoomScreenEntry? {
        added?(id) == true ? LoomScreenEntry(source: .bundled(id: id, bundle: .main), header: LoomScreenHeader(id: id), isDownloaded: true) : nil
    }
    static func addedSource(_ id: String, near source: LoomScreenSource) -> LoomScreenSource? {
        guard added?(id) == true else { return nil }
        if case let .bundled(_, bundle) = source { return .bundled(id: id, bundle: bundle) }
        return .bundled(id: id, bundle: .main)
    }
    public static func refusal(_ id: String, source: LoomScreenSource, libraries: () -> LoomLibraries) -> String? {
        guard added?(id) == true else { return nil }
        guard let document = try? source.bundledDocument() else { return "does not decode" }
        guard let name = missingFunction(document.functions, libraries: libraries()) else { return nil }
        let problem = "calls \(name), which this build can't run; it needs an app build"
        report?(id, problem); return problem
    }
    public static func missingFunction(_ names: [String], libraries: LoomLibraries) -> String? {
        let unimplemented = Set(libraries.unimplemented)
        return names.first { !$0.hasPrefix("store.") && (libraries.functions(named: $0).isEmpty || unimplemented.contains($0)) }
    }
}
public enum LoomScreenSource {
    case source(String), binary(Data), screen(id: String, bundled: String), bundled(id: String, bundle: Bundle)
    public var id: String? { if case let .screen(id, _) = self { return id }; if case let .bundled(id, _) = self { return id }; return nil }
    func trust(for origin: LoomScreenOrigin, resolver: LoomScreenResolver) -> LoomTrust {
        switch origin {
        case .skin: return .user
        case .override, .userPrelude: return resolver.documentTrust
        case .bundled, .rejectedOverride, .userPreludeFallback: return id == nil ? .user : .app
        }
    }
    public var bundledSource: String? {
        switch self {
        case let .screen(_, source): return source
        case let .bundled(id, bundle): return bundle.url(forResource: id, withExtension: "loom", subdirectory: "Loom").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        default: return nil
        }
    }
    private final class CachedDocument<Key> { let document: Document; let version: Key; init(_ document: Document, version: Key) { self.document = document; self.version = version } }
    private static func documentCache<Key>(_ version: Key.Type, limit: Int) -> PlatformCache<NSString, CachedDocument<Key>> {
        let cache = PlatformCache<NSString, CachedDocument<Key>>(); cache.countLimit = 24; cache.totalCostLimit = limit; return cache
    }
    private static let decoded = documentCache(UInt64?.self, limit: 8 << 20), compiledSources = documentCache(Void.self, limit: 1 << 20)
    private static let exportQueue = DispatchQueue(label: "loom.screen.export-default", qos: .utility)
    private static var exportedDefaults: [URL: Set<String>] = [:], imageNames: [String: [String]] = [:]
    static func forgetImageNames(_ ids: Set<String>) { imageNames = imageNames.filter { !ids.contains($0.key) } }
    static func prefetchImages(_ id: String?, _ document: Document, asyncInDebug: Bool, prefetch: @escaping ([String]) -> Void) {
        #if DEBUG
        if asyncInDebug, liveDocuments != nil {
            exportQueue.async { let names = LoomThemeImages.names(in: document); DispatchQueue.main.async { prefetch(names) } }; return
        }
        if liveDocuments != nil { return prefetch(LoomThemeImages.names(in: document)) }
        #endif
        if let id, let names = imageNames[id] { return prefetch(names) }
        let names = LoomThemeImages.names(in: document)
        if let id { imageNames[id] = names }
        prefetch(names)
    }
    func resolveInitial(with resolver: LoomScreenResolver, bundledFallback: Document? = nil, step: (String) -> Void = { _ in }) throws -> (document: Document, origin: LoomScreenOrigin, watched: (id: String, bundled: Document)?) {
        guard let id else { return (try document(), .bundled, nil) }
        let bundled: Document = if let fallback = bundledFallback { (try? bundledDocument()) ?? fallback } else { try bundledDocument() }
        step("decode")
        guard bundled.meta["sensitive"]?.isTruthy != true else { return (bundled, .bundled, nil) }
        if let directory = resolver.directory, Self.exportedDefaults[directory, default: []].insert(id).inserted {
            Self.exportQueue.async { if let text = self.bundledSource { resolver.exportDefault(id: id, source: text) } }
        }
        step("export")
        let (document, origin) = resolver.resolve(id: id, bundled: bundled, opening: true)
        step("resolve")
        if case let .rejectedOverride(url, why) = origin { NSLog("Loom screen %@ ignores %@: %@", id, url.path, why) }
        if case let .userPreludeFallback(url, why) = origin { NSLog("Loom screen %@ shows its served document without %@: %@", id, url.path, why) }
        return (document, origin, (id, bundled))
    }
    func resolveReload(with resolver: LoomScreenResolver, refreshUserPrelude: Bool = false) -> (id: String, document: Document, origin: LoomScreenOrigin)? {
        guard let id, let bundled = try? bundledDocument() else { return nil }
        if refreshUserPrelude, resolver.userPrelude?.isActive == true { resolver.userPrelude?.refresh(ids: [id]) }
        let (document, origin) = bundled.meta["sensitive"]?.isTruthy == true ? (bundled, .bundled) : resolver.resolve(id: id, bundled: bundled)
        return (id, document, origin)
    }
    static func acceptsOverride(_ origin: LoomScreenOrigin, id: String) -> Bool {
        if case let .rejectedOverride(url, why) = origin, !LoomScreenResolver.isOutdated(origin) {
            NSLog("Loom screen %@ keeps its document, ignoring %@: %@", id, url.path, why)
            return false
        }
        return true
    }
    func viewContext(_ base: LoomUIContext, document: Document, origin: LoomScreenOrigin, libraries: LoomLibraries?, store: LoomLibraries? = nil, resolver: LoomScreenResolver) -> LoomUIContext {
        var context = LoomSkinHost.apply(base, id: id, document: document, origin: origin)
        if let libraries { context.libraries = context.libraries.merged(with: libraries) }
        if let store { context.libraries = context.libraries.merged(with: store) }
        if origin == .skin { context.libraries = LoomLibraries([]) }
        if origin.isUserChange, resolver.refusesSensitive, !origin.isOfficialSkin { context.libraries = context.libraries.refusingSensitive() }
        return context
    }
    private static func cache<Key>(_ document: Document, version: Key, in cache: PlatformCache<NSString, CachedDocument<Key>>, key: NSString, bytes: Int, overhead: Int = 0) {
        let cost = bytes * 8 + overhead
        guard cost <= cache.totalCostLimit else { return }
        cache.setObject(CachedDocument(document, version: version), forKey: key, cost: cost)
    }
    private static func bundledBinary(id: String, bundle: Bundle) -> Data? { LoomDownloadedScreens.provider?(id) ?? ownBinary(id: id, bundle: bundle) }
    static func ownBinary(id: String, bundle: Bundle) -> Data? {
        bundle.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Loom/\(id).loomb")) }
            ?? bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom").flatMap { try? Data(contentsOf: $0) }
    }
    private static func decodeBundled(_ data: Data, id: String, bundle: Bundle) throws -> Document {
        do { return try Document(data: data, limits: .bundled) }
        catch {
            guard let own = ownBinary(id: id, bundle: bundle), own != data else { throw error }
            LoomDownloadedScreens.report?(id, "\(error)")
            return try Document(data: own, limits: .bundled)
        }
    }
    static func forgetDecodedScreens() {
        #if DEBUG
        decoded.removeAllObjects()
        baselines.removeAllObjects()
        preparedCheckoutsLock.withLock { preparedCheckouts.removeAll() }
        #else
        preparationLock.lock()
        decoded.removeAllObjects()
        opening = documentCache(UInt64?.self, limit: 8 << 20)
        preparation = nil
        preparationLock.unlock()
        #endif
    }
    #if DEBUG
    private static let baselines = documentCache(Data.self, limit: 8 << 20)
    private typealias CheckoutDocument = (revision: UInt64?, document: Document, encodedBytes: Int)
    private static let checkoutDecoding = DispatchQueue(label: "loom.screen.checkout-decode", qos: .userInitiated)
    private static let preparedCheckoutsLock = NSLock()
    private static var preparedCheckouts: [NSString: CheckoutDocument] = [:]
    private static func bundledBaseline(_ data: Data, id: String, bundle: Bundle, key: NSString) throws -> Document {
        if let hit = baselines.object(forKey: key), hit.version == data { return hit.document }
        let document = try decodeBundled(data, id: id, bundle: bundle)
        cache(document, version: data, in: baselines, key: key, bytes: data.count)
        return document
    }
    private static func takePreparedCheckout(_ key: NSString, revision: UInt64?) -> CheckoutDocument? {
        preparedCheckoutsLock.withLock {
            guard preparedCheckouts[key]?.revision == revision else { return nil }
            return preparedCheckouts.removeValue(forKey: key)
        }
    }
    private static func hasPreparedCheckout(_ key: NSString, revision: UInt64?) -> Bool {
        preparedCheckoutsLock.withLock { preparedCheckouts[key]?.revision == revision }
    }
    private static func checkoutDocument(_ data: Data, snapshot: LoomLiveRevisions.Snapshot?, id: String, bundle: Bundle, key: NSString) throws -> CheckoutDocument {
        if let prepared = takePreparedCheckout(key, revision: snapshot?.revision) { return prepared }
        let bundled = try bundledBaseline(data, id: id, bundle: bundle, key: key)
        if let candidate = snapshot?.document,
           LoomScreenResolver.contractViolation(candidate, against: bundled) == nil,
           bundled.meta["sensitive"]?.isTruthy != true || candidate.meta["sensitive"]?.isTruthy == true {
            return (snapshot?.revision, candidate, snapshot?.encodedByteCount ?? data.count)
        }
        return (snapshot?.revision, bundled, data.count)
    }
    private var checkoutNeedsDecoding: Bool {
        guard case let .bundled(id, bundle) = self else { return false }
        return liveSnapshot(id: id, bundle: bundle)?.encodedByteCount != nil
    }
    private func prepareCheckout(requiresLiveRevision: Bool = true) {
        guard case let .bundled(id, bundle) = self else { return }
        let snapshot = liveSnapshot(id: id, bundle: bundle)
        guard !requiresLiveRevision || snapshot != nil else { return }
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        if Self.decoded.object(forKey: key)?.version == snapshot?.revision || Self.hasPreparedCheckout(key, revision: snapshot?.revision) { return }
        guard let data = Self.bundledBinary(id: id, bundle: bundle),
              let prepared = try? Self.checkoutDocument(data, snapshot: snapshot, id: id, bundle: bundle, key: key) else { return }
        Self.preparedCheckoutsLock.withLock { Self.preparedCheckouts[key] = prepared }
    }
    #else
    private static var preparation: NSString?
    private static var opening = documentCache(UInt64?.self, limit: 8 << 20)
    private static let bundledPreparing = DispatchQueue(label: "loom.screen.bundled-prepare", qos: .userInitiated)
    private static var openingCache: PlatformCache<NSString, CachedDocument<UInt64?>> { preparationLock.withLock { opening } }
    #endif
    private static let preparationLock = NSLock()
    private static var remaining: [(source: Self, pinned: Bool)] = []
    public static func prioritizeOpening(_ ids: String...) {
        preparationLock.withLock {
            for id in ids.reversed() {
                guard let index = remaining.firstIndex(where: { $0.source.id == id }), index > 0 else { continue }
                remaining.insert(remaining.remove(at: index), at: 0)
            }
        }
    }
    static func readOpening(_ sources: [Self], additional: [Self], prepare: (Document) -> Void) {
        preparationLock.withLock { remaining = sources.map { ($0, true) } + additional.map { ($0, false) } }
        while let (source, pinned) = preparationLock.withLock({ remaining.isEmpty ? nil : remaining.removeFirst() }) {
            if let document = pinned ? source.openingDocument() : (try? source.bundledDocument()) { prepare(document) }
        }
    }
    private func openingDocument() -> Document? {
        guard case let .bundled(id, bundle) = self else { return nil }
        #if DEBUG
        return try? bundledDocument()
        #else
        let key = "\(bundle.bundlePath)/\(id)" as NSString, cache = Self.openingCache
        if let cached = cache.object(forKey: key) { return cached.document }
        guard let data = Self.bundledBinary(id: id, bundle: bundle),
              let document = try? Self.decodeBundled(data, id: id, bundle: bundle) else { return nil }
        Self.cache(document, version: nil, in: cache, key: key, bytes: data.count)
        return document
        #endif
    }
    public var isDocumentPrepared: Bool {
        guard case let .bundled(id, bundle) = self else { return true }
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        #if DEBUG
        let revision = liveSnapshot(id: id, bundle: bundle)?.revision
        return Self.decoded.object(forKey: key)?.version == revision || Self.hasPreparedCheckout(key, revision: revision)
        #else
        return Self.decoded.object(forKey: key) != nil || Self.openingCache.object(forKey: key) != nil
        #endif
    }
    public func prepareDocumentOffMain(_ done: (() -> Void)? = nil) {
        let finish = { if let done { DispatchQueue.main.async(execute: done) } }
        guard case let .bundled(id, bundle) = self else { return finish() }
        #if DEBUG
        Self.checkoutDecoding.async { prepareCheckout(requiresLiveRevision: false); finish() }
        #else
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        guard !isDocumentPrepared else { return finish() }
        Self.preparationLock.lock()
        guard Self.preparation == nil else { Self.preparationLock.unlock(); return finish() }
        Self.preparation = key
        Self.preparationLock.unlock()
        Self.bundledPreparing.async {
            autoreleasepool {
                let data = Self.bundledBinary(id: id, bundle: bundle)
                let document = data.flatMap { try? Self.decodeBundled($0, id: id, bundle: bundle) }
                Self.preparationLock.lock()
                defer { Self.preparationLock.unlock() }
                guard Self.preparation === key else { return }
                Self.preparation = nil
                if let document, let data { Self.cache(document, version: nil, in: Self.decoded, key: key, bytes: data.count) }
            }
            finish()
        }
        #endif
    }
    public static func bundledPlan(id: String, bundle: Bundle, input: String) -> LoomValuePlan {
        let document: Document
        do { document = try bundled(id: id, bundle: bundle).bundledDocument() }
        catch { preconditionFailure("Could not load Loom plan \(id): \(error)") }
        guard let plan = LoomValuePlan(document: document, input: input) else { preconditionFailure("Invalid Loom plan \(id) for input \(input)") }
        return plan
    }
    public func bundledDocument() throws -> Document {
        guard case let .bundled(id, bundle) = self else { return try document() }
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        #if DEBUG
        let snapshot = liveSnapshot(id: id, bundle: bundle)
        if let hit = Self.decoded.object(forKey: key), hit.version == snapshot?.revision { return hit.document }
        Self.decoded.removeObject(forKey: key)
        #else
        if let hit = Self.decoded.object(forKey: key) ?? Self.openingCache.object(forKey: key) { return hit.document }
        #endif
        if Thread.isMainThread { Self.prioritizeOpening(id) }
        if let data = Self.bundledBinary(id: id, bundle: bundle) {
            #if DEBUG
            let checkout = try Self.checkoutDocument(data, snapshot: snapshot, id: id, bundle: bundle, key: key)
            Self.cache(checkout.document, version: snapshot?.revision, in: Self.decoded, key: key, bytes: checkout.encodedBytes)
            return checkout.document
            #else
            let bundled = try Self.decodeBundled(data, id: id, bundle: bundle)
            Self.cache(bundled, version: nil, in: Self.decoded, key: key, bytes: data.count)
            return bundled
            #endif
        }
        guard let sourceURL = bundle.url(forResource: id, withExtension: "loom", subdirectory: "Loom"),
              let source = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            throw DecodeError(message: "no screen \(id) in bundle", offset: 0)
        }
        let file = sourceURL.standardizedFileURL.resolvingSymlinksInPath()
        return try LoomCompilation.document(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app,
                                            modules: LoomModules.fileResolver(root: file.deletingLastPathComponent()), sourceID: file.path)
    }
    #if DEBUG
    public static var developmentResolver: (() -> LoomScreenResolver)?
    public static var liveDocuments: (revisions: LoomLiveRevisions, register: (String, URL) -> Void)?
    private func liveSnapshot(id: String, bundle: Bundle) -> LoomLiveRevisions.Snapshot? {
        guard let liveDocuments = Self.liveDocuments else { return nil }
        if let source = bundle.resourceURL?.appendingPathComponent("Loom/\(id).loom") { liveDocuments.register(id, source) }
        return liveDocuments.revisions.snapshot(for: id)
    }
    func observeCheckout(_ onChange: @escaping () -> Void) -> LoomLiveRevisions.Subscription? {
        guard case let .bundled(id, _) = self else { return nil }
        let source = self
        return Self.liveDocuments?.revisions.subscribe(id: id) {
            guard source.checkoutNeedsDecoding else { return onChange() }
            Self.checkoutDecoding.async {
                source.prepareCheckout()
                DispatchQueue.main.async(execute: onChange)
            }
        }
    }
    public func developmentDocument() throws -> Document { try resolveDevelopmentDocument().0 }
    private func resolveDevelopmentDocument() throws -> (Document, LoomScreenOrigin) {
        let bundled = try bundledDocument()
        guard let id, bundled.meta["sensitive"]?.isTruthy != true,
              let resolver = Self.developmentResolver?(), resolver.overrideTrust == .app else { return (bundled, .bundled) }
        return resolver.resolve(id: id, bundled: bundled)
    }
    public final class DevelopmentObservation {
        fileprivate var checkout: LoomLiveRevisions.Subscription?
        fileprivate var override: LoomOverrideWatcher.Subscription?
    }
    public func observeDevelopment(_ apply: @escaping (Document) -> Void) -> DevelopmentObservation {
        let observation = DevelopmentObservation()
        let update = {
            guard let (document, origin) = try? resolveDevelopmentDocument() else { return }
            if case .rejectedOverride = origin { return }
            apply(document)
        }
        observation.checkout = observeCheckout(update)
        if let id, let resolver = Self.developmentResolver?(), resolver.overrideTrust == .app, let directory = resolver.directory,
           (try? bundledDocument().meta["sensitive"]?.isTruthy) != true {
            observation.override = LoomOverrideWatcher.shared(directory).observe(id: id, prepare: {}) { _ in update() }
        }
        return observation
    }
    #endif
    func observeOverrides(id: String, bundled: Document, resolver: LoomScreenResolver, directory: URL, apply: @escaping (Document, LoomScreenOrigin) -> Void) -> LoomOverrideWatcher.Subscription {
        LoomOverrideWatcher.shared(directory).observe(id: id, prepare: {
            #if DEBUG
            let baseline = (try? bundledDocument()) ?? bundled
            guard baseline.meta["sensitive"]?.isTruthy != true else { return (baseline, LoomScreenOrigin.bundled) }
            #else
            let baseline = bundled
            #endif
            return resolver.resolve(id: id, bundled: baseline)
        }) { apply($0.0, $0.1) }
    }
    public func document() throws -> Document {
        switch self {
        case let .binary(data): return try Document(data: data)
        case let .screen(_, bundled): return try LoomScreenSource.source(bundled).document()
        case .bundled: return try bundledDocument()
        case let .source(text):
            let key = text as NSString
            if let hit = Self.compiledSources.object(forKey: key) { return hit.document }
            let doc = try LoomCompilation.document(text, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
            Self.cache(doc, version: (), in: Self.compiledSources, key: key, bytes: doc.encoded().count, overhead: text.utf8.count)
            return doc
        }
    }
}
extension LoomPageView {
    func applyScreenDefaults(from document: Document, defaultFocus: Bool = true, resetBackground: Bool = false) {
        structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        if let background = document.meta["background"]?.asString ?? (resetBackground ? "background" : nil) { backgroundToken = background }
        acceptsFocus = document.meta["acceptsFocus"]?.isTruthy ?? defaultFocus
    }
}
public enum LoomScreenCatalog {
    public static let bundledSources: [String: URL] = Dictionary(
        bundledScreens().filter { $0.url.pathExtension == "loom" }.map { ($0.id, $0.url) },
        uniquingKeysWith: { first, _ in first }
    )

    static func bundles(in root: URL) -> [URL] {
        let root = root.resolvingSymlinksInPath()
        return ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.hasSuffix(".bundle") || $0.hasSuffix(".resources") }.map(root.appendingPathComponent)
    }

    public static func bundledScreens(in root: URL? = Bundle.main.resourceURL) -> [(id: String, url: URL)] {
        var out: [(String, URL)] = []
        for bundle in root.map(bundles(in:)) ?? [] {
            for file in ["Contents/Resources/Loom", "Loom"].flatMap({ (try? FileManager.default.contentsOfDirectory(at: bundle.appendingPathComponent($0), includingPropertiesForKeys: nil)) ?? [] }) where file.pathExtension == "loomb" {
                let source = file.deletingPathExtension().appendingPathExtension("loom")
                out.append((file.deletingPathExtension().lastPathComponent, FileManager.default.fileExists(atPath: source.path) ? source : file))
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }
}
public protocol LoomPageContent: AnyObject {
    func pageLoaded()
}
public protocol LoomPageSession: LoomPageContent, LoomPageFocusing {
    var swipeBackUsesDistanceThreshold: Bool { get }
    var backTitle: String? { get }
    var pageTheme: PresentationTheme? { get }
    func pageThemeChanged()
    func pageLayout(_ frame: NSRect, previous: NSRect?, inset: CGFloat, curve: LoomCurve?)
    func windowKeyChanged(_ active: Bool)
    func readyToDetach()
    func arrowKeyAction(forward: Bool) -> KeyHandlerResult
    func invokeNavigationBack() -> Bool
    func scrollup(force: Bool)
}
open class LoomScreenController: LoomScreenHost, TrailingOverlayAdaptable {
    public var pageSession: LoomPageContent?
    private var navigationSession: LoomPageSession? { pageSession as? LoomPageSession }
    public var isTrailingOverlay: Bool { boundState("trailingOverlayState")?.isTruthy == true }
    public func setTrailingOverlayMode(_ overlay: Bool) { if let slot = meta["trailingOverlayState"]?.asString { set(slot, .bool(overlay)) } }
    public func dismissTrailingOverlay() { handle("dismissOverlay") }
    open override func readyToDetach() { navigationSession?.readyToDetach() }
    open override var navigationBackTitle: String? { navigationSession?.backTitle }
    open override func nextKeyAction() -> KeyHandlerResult { navigationSession?.arrowKeyAction(forward: true) ?? super.nextKeyAction() }
    open override func windowDidBecomeKey() {
        super.windowDidBecomeKey()
        navigationSession?.windowKeyChanged(true)
    }
    open override func windowDidResignKey() {
        super.windowDidResignKey()
        navigationSession?.windowKeyChanged(false)
    }
    open override func updateFrame(_ frame: NSRect, inset: CGFloat, curve: LoomCurve?) {
        let previous = navigationSession == nil ? nil : platformView?.frame
        super.updateFrame(frame, inset: inset, curve: curve)
        navigationSession?.pageLayout(frame, previous: previous, inset: inset, curve: curve)
    }
    static let live = NSHashTable<LoomScreenController>.weakObjects()
    public static var front: LoomScreenController? {
        let visible = LoomScreenController.visible
        return visible.last { $0.platformView?.window?.isKeyWindow == true } ?? visible.last { $0.platformView?.window?.isMainWindow == true } ?? visible.last
    }
    public static var visible: [LoomScreenController] { live.allObjects.filter { $0.noticeLifetime == nil && $0.platformView?.window?.isVisible == true } }
    public var screenId: String? { source.id }
    public private(set) lazy var stickerFiles = LoomStickerFiles()
    private var hostObjects: [String: AnyObject] = [:]
    public var secretChecker: ((String, LoomCall) -> Void)?
    public func checkSecret(_ field: String, call: LoomCall) {
        guard let secretChecker else { return call.fail(.string("unsupported")) }
        secretChecker((call.origin as? LoomView)?.secretField(field).text ?? "", call)
    }
    func checkSecret(_ check: @escaping (String) -> Signal<Never, String>) {
        secretChecker = { password, call in
            call.complete(check(password), error: { ["wrong", "limitExceeded"].contains($0) ? ["kind": .string($0)] : $0.isEmpty ? ["kind": "generic"] : ["kind": "custom", "message": .string($0)] })
        }
        afterDisappear = { [weak self] in
            if let self { loomView?.secretField(screenId ?? "").clear() }
            self?.handle("removed")
            self?.platformView?.stopSources()
        }
    }
    public internal(set) var hosts: [LoomScreenLibrary] = []
    public func host<T>(_: T.Type = T.self) -> T? { hosts.lazy.compactMap { $0 as? T }.first }
    public func hostObject<T: AnyObject>(_ key: String) -> T? { hostObjects[key] as? T ?? (T.self == AnyObject.self ? nil : host()) }
    public func adoptAnalytics(_ context: AnalyticsContext) { analyticsContext = context; hostModal?.analyticsContext = context }
    public func hostObject<T: AnyObject>(_ key: String, make: () -> T) -> T {
        if let current = hostObjects[key] as? T { return current }
        let value = make()
        hostObjects[key] = value
        return value
    }
    public var screenSource: LoomScreenSource { source }
    private var observers: [(slot: String, last: Value?, handler: (Value) -> Void)] = []
    public func observe(_ slot: String, _ handler: @escaping (Value) -> Void) { observers.append((slot, application?.value(of: slot), handler)) }
    private func notifyObservers() {
        guard let application else { return }
        for i in observers.indices {
            guard let value = application.value(of: observers[i].slot), value != observers[i].last else { continue }
            let first = observers[i].last == nil
            observers[i].last = value
            if !first { observers[i].handler(value) }
        }
    }
    public var currentState: [String: Value] {
        guard document.meta["sensitive"]?.isTruthy != true, let application else { return [:] }
        let secrets = loomView?.secretSlotNames ?? []
        return Dictionary(uniqueKeysWithValues: document.state.compactMap { slot -> (String, Value)? in
            guard !secrets.contains(slot.name), let value = application.value(of: slot.name) else { return nil }
            return (slot.name, value)
        })
    }
    public private(set) var document: Document { didSet { meta = openedMeta() } }
    public private(set) var meta: LoomRecord
    private let openingState: [String: Value]
    public let environment: LoomUIEnvironment
    private let titleKey: String
    private let hostTextRegistry: LoomHostText?
    var pending: [String: Value]
    public private(set) var application: LoomApplicationPage?
    public private(set) var loomView: LoomView?
    public var platformView: (any LoomPageView)? { application?.platformView }
    public var appPage: Page? { application?.page }
    private let statePublisher = Atomic<((String, Value) -> Void)?>(value: nil)
    public var onEvent: ((String, [Value]) -> Void)?
    public var images: LoomImageSource? { didSet { application?.platformView?.images = images } }
    public var media: LoomNativeControlFactory? { didSet { application?.platformView?.media = viewMedia } }
    public var sounds: LoomAudioAssetSource? { didSet { application?.platformView?.sounds = sounds } }
    public var mediaMeasure: LoomNativeControlMeasure? { didSet { application?.platformView?.mediaMeasure = mediaMeasure } }
    public var layers: LoomHostedLayerFactory? {
        didSet {
            application?.platformView?.hostedLayers = viewLayers
            loomView?.hostedLayerFilter = viewLayerFilter
        }
    }
    public struct DefaultLayers {
        public let claims: (any LoomMediaSlot) -> Bool
        public let make: (any LoomMediaSlot, LoomScreenController) -> LoomHostedLayer?
        public init(claims: @escaping (any LoomMediaSlot) -> Bool, make: @escaping (any LoomMediaSlot, LoomScreenController) -> LoomHostedLayer?) {
            self.claims = claims
            self.make = make
        }
    }
    public static var defaultLayers: DefaultLayers?
    private var viewLayers: LoomHostedLayerFactory? {
        guard let defaults = Self.defaultLayers else { return layers }
        let own = layers
        return { [weak self] element in
            if let layer = own?(element) { return layer }
            guard let self, defaults.claims(element) else { return nil }
            return defaults.make(element, self)
        }
    }
    private var viewLayerFilter: LoomHostedLayerFilter? { layers == nil ? Self.defaultLayers?.claims : nil }
    private var viewMedia: LoomNativeControlFactory? {
        guard let media, let claims = Self.defaultLayers?.claims else { return media }
        return { element, changed in claims(element) ? nil : media(element, changed) }
    }
    var aboveNativesInScrolls = false
    public var scrollElasticity: LoomScrollElasticity = .automatic { didSet { application?.platformView?.scrollElasticity = scrollElasticity } }
    private let source: LoomScreenSource
    private var overrideSubscription: LoomOverrideWatcher.Subscription?
    #if DEBUG
    private var checkoutSubscription: LoomLiveRevisions.Subscription?
    var liveReopen: LoomLiveReopen?
    #endif
    open override var containerCornerRadius: CGFloat { meta["containerCornerRadius"]?.asDouble ?? super.containerCornerRadius }
    public private(set) var origin: LoomScreenOrigin = .bundled
    public var trust: LoomTrust { source.trust(for: origin, resolver: environment.resolver) }
    public weak var account: AnyObject?
    public weak var hostModal: LoomScreenModal?
    public var onStateUpdate: (() -> Void)?
    public var hostedAgentScreen: (() -> LoomScreenReport?)?
    public var hostedAgentPeerID: Int64?
    open override var agentScreen: LoomScreenReport {
        if let screen = hostedAgentScreen?() { return screen }
        var result = super.agentScreen
        if let kind = meta["agentKind"]?.asString { result.kind = kind }
        if let hostedAgentPeerID { result.subjectId = hostedAgentPeerID }
        return result
    }
    open override var extendsBehindNavigationHeaders: Bool { meta["extendsBehindNavigationHeaders"]?.isTruthy ?? super.extendsBehindNavigationHeaders }
    open override var absorbsNavigationHeaderOverflow: Bool { meta["absorbsNavigationHeaderOverflow"]?.isTruthy ?? super.absorbsNavigationHeaderOverflow }
    open override var prefersImmediateStackReplacement: Bool {
        meta["replaceInSplit"]?.isTruthy == true ? (navigationController?.slotLeadingInset ?? 0) > 0 : super.prefersImmediateStackReplacement
    }
    private weak var observedNavigation: LoomNavigationHost?
    private var navigationObserver: Disposable?
    public func observeNavigation(_ navigation: LoomNavigationHost?, onChange: (() -> Void)? = nil) {
        guard observedNavigation !== navigation else { return }
        observedNavigation = navigation
        navigationObserver?.dispose()
        navigationObserver = navigation?.controllerChanges.start(next: { [weak self, weak navigation] in
            guard let self, let navigation, self.observedNavigation === navigation else { return }
            self.handle("navigationWillChange")
            onChange?()
        })
    }
    public var hostedReturn, hostedEscape: (() -> KeyHandlerResult)?
    public var hostedSwipeAllowed: (() -> Bool)?
    public var hostedTopInset: (() -> CGFloat)?
    public var hostedTextInputResponder: (() -> LoomFocusTarget?)?
    func boundState(_ key: String) -> Value? { meta[key]?.asString.flatMap(slotValue) }
    private var navigationOptions: LoomRecord {
        if case let .record(options)? = boundState("navigationOptionsState") { return options }
        return [:]
    }
    open override var fullSlideAnimation: Bool { navigationOptions["slide"]?.isTruthy ?? super.fullSlideAnimation }
    open override var stake: (keepLeft: CGFloat, keepTop: () -> CGFloat) {
        guard let left = navigationOptions["left"]?.asDouble, left > 0 else { return super.stake }
        return (CGFloat(left), hostedTopInset ?? { 0 })
    }
    public private(set) var appearanceAnimated = false {
        didSet { if let slot = meta["appearanceAnimatedState"]?.asString { set(slot, .bool(appearanceAnimated)) } }
    }
    public var onResult, onPublish: ((Value) -> Void)?
    public var popFromStack: (() -> Void)?
    public internal(set) weak var pageHost: LoomScreenModal?
    @discardableResult
    public func pushPage(_ id: String, state: [String: Value], event: String) -> Bool { LoomScreens.page(id, from: self, state: state).map { pushPage($0, event: event) } ?? false }
    @discardableResult
    public func pushPage(_ page: LoomScreenController, event: String) -> Bool {
        var reply: Value?
        page.onResult = { reply = $0 }
        if !event.isEmpty { page.onPublish = { [weak self] value in _ = self?.handle(event, [value]) } }
        let deliver: () -> Void = { [weak self] in
            guard let value = reply, !event.isEmpty else { return }
            reply = nil
            _ = self?.handle(event, [value])
        }
        if let host = pageHost {
            page.usesDefaultBackModalHeader = true
            page.leftModalHeader = ModalHeaderData(image: theme.icons[.chatNavigationBack], handler: { [weak host, weak page] in
                if let page { host?.popLoomPage(page) }
            }, isCloseButton: false)
            host.push(page, animated: true)
            page.popFromStack = { [weak host, weak page] in
                guard let page else { return }
                host?.popLoomPage(page)
                deliver()
            }
        } else if let navigation = navigationController {
            navigation.push(page)
            page.popFromStack = { [weak navigation, weak page] in
                guard let navigation, let page, navigation.controller === page else { return }
                navigation.back()
                deliver()
            }
        } else {
            return false
        }
        return true
    }
    public private(set) var isFinishing = false
    private var isDispatchingRemoval = false
    var searchBand: LoomSearchBand?
    public var searchIsLoading = false { didSet { if oldValue != searchIsLoading { searchBand?.screen.set("loading", .bool(searchIsLoading)) } } }
    var searchShown = false
    var reportedQuery = ""
    var barButtons: [LoomBarButtonSpec]?
    public var barButtonMenu: ((String) -> Bool)?
    var sections: ScreenSections?
    var sectionsAppearance = LoomSectionsAppearance.hidden
    public var sectionControllers: [LoomScreenHost] = []
    public var sectionControllerProvider: ((String) -> LoomScreenHost?)?
    public var sectionPagingAllowed: Bool { boundState("sectionsPaging")?.isTruthy ?? true }
    public var sectionsBarFactory: ((LoomScreenController) -> LoomSectionsBar)?
    public var trailingBarFactory: ((LoomScreenController) -> LoomNativeControl?)?
    public var centerBarFactory: ((LoomScreenController) -> LoomEmbeddedScreen?)?
    var sectionsBar: LoomSectionsBar?
    weak var pasteWindow, swipeHandlerWindow, keyHandlerWindow: HandlerWindow?
    var pasteNode: LoomPasteHandlerNode?
    public var unsavedInput: () -> Bool = { false }
    public var hasUnsavedInput: Bool { get { unsavedInput() || sectionControllers.contains { ($0 as? LoomScreenController)?.hasUnsavedInput == true } } set { unsavedInput = { newValue }; if !newValue { pendingLeave = nil; restoreOnRefusal = nil; LoomAlertsBackend.question(of: discardOwner)?.closeDirectly() } } }
    public var leavingQuestion: ((_ isReplaced: Bool) -> ((@escaping (Bool) -> Void) -> Void)?)?
    public static var replacesPages: (LoomScreenHost) -> Bool = { _ in false }
    private final class DiscardOwner {}; private lazy var discardOwner = DiscardOwner()
    var restoreOnRefusal: (() -> Void)?
    private var pendingLeave: (() -> Void)?, isDiscarding = false
    public var asksWhenReplaced: Bool { !isFinishing && (leavingQuestion?(true) != nil || hasUnsavedInput) }
    public func asksBeforeLeaving(isReplaced: Bool = true, then leave: @escaping () -> Void) -> Bool {
        guard !isFinishing, !isDiscarding, let window = window ?? navigationController?.window ?? hostModal?.window,
              let ask = leavingQuestion?(isReplaced) ?? (hasUnsavedInput && isReplaced ? { LoomAppUI.askToDiscard(for: window, owner: self.discardOwner, reply: $0) } : nil) else { return false }
        let isAsking = pendingLeave != nil
        pendingLeave = leave
        guard !isAsking else { return true }
        ask { [weak self] discards in
            guard let self, let leave = pendingLeave else { return }
            pendingLeave = nil
            let restore = restoreOnRefusal
            restoreOnRefusal = nil
            guard discards else { restore?(); return }
            isDiscarding = true
            leave()
            isDiscarding = false
        }
        return true
    }
    public func finish(_ result: Value) {
        hasUnsavedInput = false
        onResult?(result)
        if !isDispatchingRemoval { leave() }
    }
    public func leave() {
        isFinishing = true
        if let modal = hostModal { modal.close() }
        else if popover != nil { closePopover() }
        else if let pop = popFromStack { pop() }
        else if let pageHost { pageHost.popLoomPage(self) }
        else { navigationController?.back(animationStyle: meta["backAnimation"] == "push" ? .push : .pop) }
        isFinishing = false
    }
    open override func backKeyAction() -> KeyHandlerResult {
        if let navigationSession { return navigationSession.arrowKeyAction(forward: false) }
        if boundState("backKeyPassThroughState")?.isTruthy == true || meta["backKeyPassThrough"]?.isTruthy == true || Self.editsText(in: window) { return .invokeNext }
        return super.backKeyAction()
    }
    static func editsText(in window: HandlerWindow?) -> Bool { window?.hasEditableTextResponder == true }
    open override func escapeKeyAction() -> KeyHandlerResult {
        if popover != nil || (!isModalScreen && hostModal == nil), runKey("escape") { return .invoked }
        if let result = hostedEscape?(), result != .rejected { return result }
        return meta["escapePassThrough"]?.isTruthy == true ? .invokeNext : super.escapeKeyAction()
    }
    var handlesBack: Bool { document.handlers.contains { $0.name == "back" } }
    open override func invokeNavigationBack() -> Bool {
        if let navigationSession { return navigationSession.invokeNavigationBack() }
        guard !isFinishing, hostModal == nil else { return super.invokeNavigationBack() }
        if asksBeforeLeaving(then: { [weak self] in if let self, invokeNavigationBack() { leave() } }) { return false }
        guard handlesBack else { return super.invokeNavigationBack() }
        handle("back")
        return false
    }
    open override func focusSearch(animated: Bool, text: String? = nil) {
        if !handle("focusSearch", [text.map(Value.string) ?? .null]) { super.focusSearch(animated: animated, text: text) }
    }
    open override func scrollup(force: Bool = false) {
        if let navigationSession { return navigationSession.scrollup(force: force) }
        if !handle("scrollToTop") { super.scrollup(force: force) }
    }
    open override var supportSwipes: Bool {
        if hostedSwipeAllowed?() == false { return false }
        let blocksSwipeBack = hasUnsavedInput || (handlesBack && !committedSwipeBackBypassesBackHandler)
        return blocksSwipeBack || mouseInsideNoSwipe || mouseOverHorizontalStrip || platformView?.pagerBlocksSwipeBack == true ? false : (sections.map { $0.pager.selectedIndex == 0 } ?? true) && super.supportSwipes
    }
    private var mouseOverHorizontalStrip: Bool {
        guard meta["stripsBlockSwipe"]?.isTruthy == true, let view = platformView, let window = view.window else { return false }
        return view.hitsHorizontalScroll(at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }
    private var mouseInsideNoSwipe: Bool {
        guard let ids = meta["noSwipe"]?.asString, let view = platformView, let window = view.window else { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return ids.split(separator: ",").contains { view.pageRect(id: String($0), skipHidden: true)?.contains(point) == true }
    }
    private func openedMeta() -> LoomRecord {
        document.openingMeta(state: openingState, environment: environment.context.makeEnvironment()).reduce(into: document.meta) { $0[$1.key] = $1.value.isNull ? nil : $1.value }
    }
    public static func owner(of view: PlatformHost) -> LoomScreenController? { live.allObjects.first { $0.platformView === view } }
    #if DEBUG
    public static var initTrace: ((String, String, TimeInterval) -> Void)?
    #endif
    public init(_ source: LoomScreenSource, environment: LoomUIEnvironment, titleKey: String = "", state: [String: Value] = [:], hostTextRegistry: LoomHostText? = nil) throws {
        self.source = source
        #if DEBUG
        var traceMark = ProcessInfo.processInfo.systemUptime
        let traceStep: (String) -> Void = { step in
            guard let trace = LoomScreenController.initTrace else { return }
            let now = ProcessInfo.processInfo.systemUptime
            trace(source.id ?? "-", step, now - traceMark)
            traceMark = now
        }
        #else
        let traceStep: (String) -> Void = { _ in }
        #endif
        let resolved = try source.resolveInitial(with: environment.resolver, step: traceStep)
        (self.document, self.meta, self.openingState) = (resolved.document, resolved.document.meta, state)
        self.origin = resolved.origin
        self.environment = environment
        self.titleKey = titleKey
        self.hostTextRegistry = hostTextRegistry
        self.pending = state
        if let prefetch = environment.context.theme.prefetchImages {
            LoomScreenSource.prefetchImages(resolved.origin == .bundled ? source.id : nil, resolved.document, asyncInDebug: true, prefetch: prefetch)
        }
        traceStep("images")
        super.init()
        ableToNextController = { [weak self] next, push in
            let proceed = { push(next, true) }
            if self?.asksBeforeLeaving(isReplaced: false, then: proceed) != true, !Self.replacesPages(next) || self?.navigationController?.asksBeforeReplacing(then: proceed) != true { proceed() }
        }
        meta = openedMeta()
        doneTitleKey = meta["done"]?.asString
        titleText = meta["title"]?.asString
        if let height = meta["barHeight"]?.asDouble { barHeight = CGFloat(height) }
        traceStep("super")
        if let watched = resolved.watched, let dir = environment.resolver.directory {
            overrideSubscription = source.observeOverrides(id: watched.id, bundled: watched.bundled, resolver: environment.resolver, directory: dir) { [weak self] document, origin in
                self?.applyOverride(document, origin, id: watched.id)
            }
        }
        traceStep("watch")
        #if DEBUG
        checkoutSubscription = source.observeCheckout { [weak self] in
            guard let self, let reloaded = source.resolveReload(with: environment.resolver, refreshUserPrelude: true) else { return }
            self.applyOverride(reloaded.document, reloaded.origin, id: reloaded.id)
        }
        traceStep("observe")
        #endif
    }
    public var titleText: String? { didSet { if isLoaded() { barTitle = defaultBarTitle } } }
    private var appliedStateTitle: String?
    public func slotValue(_ slot: String) -> Value? { application?.value(of: slot) ?? pending[slot] ?? document.state.first { $0.name == slot }?.initial }
    private var stateTitle: String? {
        guard let key = boundState("navigationTitleState")?.asString, !key.isEmpty else { return nil }
        return localize(key)
    }
    private func syncStateTitle() {
        if let slot = meta["navigationStatusState"]?.asString { barStatus = slotValue(slot)?.asString.flatMap { $0.isEmpty ? nil : $0 } }
        let title = stateTitle
        guard title != appliedStateTitle else { return }
        appliedStateTitle = title
        barTitle = defaultBarTitle
    }
    open override var defaultBarTitle: String {
        if sectionsSlot != nil && contentSectionsBar == nil { return "" }
        if let key = meta["accountInfoTitle"]?.asString, let id = screenId, LoomSkinHost.token("accountInfoLayout", screen: id) == 1 { return localize(key) }
        return stateTitle ?? titleText ?? environment.context.localize(titleKey.isEmpty ? document.title : titleKey)
    }
    private var hasClearBackground: Bool { document.meta["background"]?.asString == "clear" }
    private var containerBackground: PaletteColor? { meta["containerBackground"]?.asString.flatMap(PaletteColor.init(stringValue:)) }
    open override var backdorColor: LoomColor {
        if let key = containerBackground { return presentation.colors[key].cgColor }
        return hasClearBackground ? .clear : super.backdorColor
    }
    open override var isOpaque: Bool { hasClearBackground ? false : super.isOpaque }
    public var isBarReal = false
    open override var barIsReal: Bool { isBarReal && navigationController?.hidesBarChrome(of: self) != true }
    open override func loadBarSlots() -> NavigationBarSlots {
        loadBarButtons()
        if let sections = makeSectionsBar() { return NavigationBarSlots(center: LoomHostedControl(sections), trailing: trailingBarFactory?(self)) }
        guard let center = centerBarFactory?(self) else { return NavigationBarSlots(trailing: trailingBarFactory?(self)) }
        center.legacyView?.passesThroughUnpainted = true
        var slots = NavigationBarSlots(center: LoomHostedControl(center.platformView), trailing: trailingBarFactory?(self))
        slots.updateCenter = { center.set("navigation", $0) }
        return slots
    }
    static let pagesOnLoomView: Set<String> = [
        "alerts.lockdown_confirm", "audio.playerbar", "call.peer", "calls.navigationbar",
        "channel.eventlog", "chat.dice.stake", "chat.input.actionchips", "chat.input.recording.overlay", "chat.inputcontext", "chat.media.preview",
        "chat.richtext.mediacontrols", "chat.screen", "chat.settings.preview", "chat.view_once", "chat.wallet.transfer.presentation",
        "chatlist.folders", "chatlist.list", "chatlist.search", "compose.createbot", "entertainment.emojies",
        "entertainment.gifs", "entertainment.panel", "entertainment.sidebar", "entertainment.stickers", "forum.topic", "gallery.caption", "gallery.video", "instantPage.article",
        "media.preview_album", "news.home", "news.reader",
        "peermedia.polls", "peermedia.savedmessages",
        "plugin.details", "plugin.settings",
        "sidebar.folders", "stars.auctionbid", "stars.gift.craft", "stars.gift.nft",
        "stars.gift_model_builder", "stars.marketplace", "stars.peer_gifts", "stars.reaction", "stars.select_gifts", "stats.sections",
        "stories.viewer.chrome", "stories.viewers", "wallet.giftReview",
        "wallet.home", "wallet.peerBalance", "wallet.send", "webapp.browser", "webapp.webpage", "calls.groupcall", "poll.new", "poll.newtodo", "peer.info.page", "chat.instant_video_pip", "stars.marketplace.picker", "stars.onchain_offer", "stickers.set",
        "chat.history.unsupported-warning", "chat.history.content-fallback", "chat.history.list.drawn", "chat.agent-glow", "chat.input.rich-draft", "chat.input.rich-draft.readonly", "chat.input.accessory", "chat.input.chips",
        "chat.input.dictation.enhance", "chat.input.iconbutton", "chat.input.keyboard", "chat.input.news", "chat.input.selection", "chat.input.sendas", "chat.input.staged", "chat.input.state", "chat.input.transcription.aura",
        "chat.article.preview", "chat.article.slides", "chat.reactions.bar", "chat.html.bubble", "chat.html.passive-preview", "model.preview.bubble", "hosted.row", "ai.design.card", "ai.failure.card", "ai.floating.bubble",
        "ai.floating.panel", "chatlist.header", "chatlist.stories-strip", "forum.sidebar.rows", "hiddenchats.revealcover", "media.preview_effect", "avatar.editimage.crop", "peerinfo.backdrop", "gallery.recognition",
        "gallery.image.progress", "gallery.morph", "stories.viewer.recording", "stories.viewer.stage", "stories.stream.messages", "scene.reaction.effect", "scene.premium.diamond", "scene.premium.particles", "scene.premium.star",
        "auth.loading", "auth.phone", "auth.qr", "auth.code", "auth.email", "auth.password", "auth.awaitingreset", "auth.signup", "auth.emailsetup", "auth.word", "settings.network_usage", "media.emoji", "peer.status.badge",
    ]
    open override func viewDidLoad() {
        super.viewDidLoad()
        if images == nil { images = (account as? LoomUIContextProviding)?.loomImages }
        if let slot = widthSlot { pending[slot] = .int(Int(self.view.bounds.width)) }
        if let slot = heightSlot { pending[slot] = .int(Int(self.view.bounds.height)) }
        guard showPage(in: self.view.bounds) else { return }
        if hostsSections { installSections() }
        if sections == nil, readySlot == nil { readyOnce() } else { readyIfLoaded() }
        if sections == nil, readySlot != nil, meta["readyWithoutTimeout"]?.isTruthy != true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                if let self, self.sections == nil { self.readyOnce() }
            }
        }
        application?.handle("appear")
        applyDoneState()
        pageSession?.pageLoaded()
    }
    private func showPage(in frame: NSRect) -> Bool {
        guard let hosted = source.openPage(document, context: viewContext(environment.currentContext), state: pending, frame: frame, images: images, media: viewMedia, mediaMeasure: mediaMeasure, layers: viewLayers, trust: trust, hostText: hostTextRegistry), let mount = hosted.platformView else { return false }
        let previous = platformView
        (application, loomView) = (hosted, hosted.view)
        self.view.assistantContextProvider = self
        LoomScreenController.live.add(self)
        (appliedAppearance, appliedTheme, appliedLanguage, appliedTimeZone) = (appAppearance, appAppearance.presentation, appAppearance.language, appAppearance.timeZone)
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
            guard let self, !self.isModalScreen, self.hostModal == nil, self.appliedAppearance != appearance else { return }
            self.appliedAppearance = appearance
            self.applyAppearance(appearance.presentation)
        }))
        hosted.onEvent = { [weak self] in self?.onEvent?($0, $1) }
        mount.sounds = sounds
        if let view = loomView {
            view.adoptBacking(of: (hostModal?.modal?.window ?? navigationController?.window)?.native())
            view.hostedLayerFilter = viewLayerFilter
            view.assistantContextProvider = self
            _ = statePublisher.swap(view.statePublisher)
        }
        mount.onUpdate = { [weak self] metrics in
            guard let self else { return }
            self.syncDoneEnabled()
            self.syncStateTitle()
            self.syncChrome(animated: true)
            self.applyDoneState()
            self.notifyObservers()
            self.onStateUpdate?()
            self.syncScrollElasticity()
            self.syncInsetsState()
            self.pageHost?.screenChromeDidUpdate(self)
            self.readyIfLoaded()
            self.syncScrollAfterUpdate()
            self.onContentHeight?(self.listHeight)
            self.guardLimits(metrics)
        }
        mount.passScroll { [weak self] in self?.pageExternalScroll?($0) }
        if document.handlers.contains(where: { $0.name == "hostResized" }) { mount.onFrameSizeChange = { [weak self] _, _ in self?.handle("hostResized") } }
        hosted.startSources()
        pending = [:]
        mount.autoresizingMask = [.width, .height]
        if hasClearBackground { self.backgroundColor = .clear }
        mount.applyScreenDefaults(from: document, defaultFocus: !isPopoverScreen)
        syncScrollElasticity()
        mount.scrollElasticity = scrollElasticity
        mount.liftsContentOverMedia = meta["liftsContentOverMedia"]?.isTruthy == true
        mount.aboveNativesInScrolls = aboveNativesInScrolls || meta["aboveNativesInScrolls"]?.isTruthy == true
        if let view = loomView {
            view.nativesFollowPaintOrder = meta["nativesFollowPaintOrder"]?.isTruthy == true
            view.mediaFollowsScroll = meta["liftsContentOverMedia"]?.isTruthy == true
        }
        mount.followPageScroll { [weak self] scroll in
            guard let self else { return }
            if (scroll as? Element).map({ $0 === self.loomView?.firstScroll() }) != false { self.pageHost?.screenDidScroll(self) }
            self.onScroll?(scroll.scrollOffset.y, scroll.frame.height)
            self.syncScrollState(scroll)
            self.checkScrollEnd(scroll)
            if self.loomView == nil { self.notifyPageScrolled() }
        }
        self.view.addSubview(mount, positioned: .above, relativeTo: previous)
        previous?.removeFromSuperview()
        applyInsets()
        mount.updateNow()
        syncDoneEnabled()
        syncChrome(animated: false)
        return true
    }
    private var appearedOnce = false, hiddenSinceAppear = false
    open override func viewWillAppear(_ animated: Bool) {
        appearanceAnimated = animated
        super.viewWillAppear(animated)
        sectionsWillAppear(animated)
        application?.handle("willAppear")
        followOpening()
    }
    open override func viewDidAppear(_ animated: Bool) {
        appearanceAnimated = animated
        if hostModal != nil { ViewControllerLifecycleHooks.didAppear?(self) } else { super.viewDidAppear(animated) }
        sectionsDidAppear(animated)
        let first = !appearedOnce
        if appearedOnce, hiddenSinceAppear {
            hiddenSinceAppear = false
            application?.handle("reappear")
        }
        appearedOnce = true
        installKeyHandlers()
        installSwipeHandler()
        installPasteHandler()
        followFocus()
        shortenOpening()
        LoomScreenOverlayHooks.didAppear?(self)
        if first { application?.handle("appeared") }
    }
    open override func viewWillDisappear(_ animated: Bool) {
        appearanceAnimated = animated
        super.viewWillDisappear(animated)
        removeKeyHandlers()
        removeSwipeHandler()
        removePasteHandler()
        stopFollowingFocus()
        shortenOpening(closing: true)
        sectionsWillDisappear(animated)
        application?.handle("willDisappear")
        if secretChecker != nil, hostModal?.modal?.isClosing == true { platformView?.cancelPendingAwaits() }
    }
    open override func viewDidDisappear(_ animated: Bool) {
        appearanceAnimated = animated
        super.viewDidDisappear(animated)
        sections?.send("hidden", nil, animated)
        hiddenSinceAppear = appearedOnce
        application?.handle("disappear")
        LoomScreenOverlayHooks.didDisappear?(self)
    }
    private var widthSlot: String? { meta["widthState"]?.asString }
    private var heightSlot: String? { meta["heightState"]?.asString }
    var popoverHeightSlot: String? { isPopoverScreen ? meta["popoverHeightState"]?.asString : nil }
    private var readySlot: StateSlot? { (popoverHeightSlot ?? meta["ready"]?.asString).flatMap { name in document.state.first { $0.name == name } } }
    private(set) lazy var hostState = LoomHostState()
    var noticeLifetime: LoomScreenController?
    var holdsReady = false
    func readyIfLoaded() {
        guard !holdsReady, !didSetReady, sections == nil, let slot = readySlot, let value = application?.value(of: slot.name), value != slot.initial else { return }
        readyOnce()
    }
    static func relocalizeLiveScreens() {
        for screen in live.allObjects {
            screen.application?.update(context: screen.viewContext(screen.environment.context))
            screen.barTitle = screen.defaultBarTitle
        }
    }
    static func reloadDownloadedScreens(_ ids: Set<String>) {
        for screen in live.allObjects {
            guard let id = screen.source.id, ids.contains(id), case .bundled = screen.source,
                  let reloaded = screen.source.resolveReload(with: screen.environment.resolver) else { continue }
            screen.applyOverride(reloaded.document, reloaded.origin, id: reloaded.id)
        }
    }
    #if DEBUG
    public func replaceDocument(_ document: Document) { applyOverride(document, origin, id: source.id ?? "") }
    #endif
    private var skinGeneration = LoomSkinHost.generation
    private func applyOverride(_ doc: Document, _ origin: LoomScreenOrigin, id: String) {
        guard LoomScreenSource.acceptsOverride(origin, id: id) else { return }
        if let url = origin.userChangeURL, let dropped, dropped.url == url, (try? Data(contentsOf: url)) == dropped.data { return }
        guard doc != document || self.origin != origin || skinGeneration != LoomSkinHost.generation else { return }
        skinGeneration = LoomSkinHost.generation
        #if DEBUG
        if !LoomView.isReplacingAppearance, reopenForLiveMeta(doc) { return }
        let previousMeta = document.meta
        if doneTitleKey == previousMeta["done"]?.asString { doneTitleKey = doc.meta["done"]?.asString }
        #endif
        let replaced = document
        document = doc
        self.origin = origin
        #if DEBUG
        defer { applyLiveMeta(from: previousMeta) }
        #endif
        guard let loomView else { return replacePage(of: replaced) }
        #if DEBUG
        loomView.applyScreenDefaults(from: doc, defaultFocus: !isPopoverScreen, resetBackground: true)
        barTitle = defaultBarTitle
        #endif
        loomView.trust = trust
        application?.reload(context: viewContext(environment.currentContext), document: doc)
        _ = statePublisher.swap(loomView.statePublisher)
    }
    private func replacePage(of replaced: Document) {
        guard let application, let mount = platformView, replaced != document else {
            application?.update(context: viewContext(environment.currentContext), themeOnly: true)
            return
        }
        let (place, field) = (pageOffset.y, mount.focusedFieldId)
        pending = replaced.state.reduce(into: [:]) { kept, slot in
            if let value = application.value(of: slot.name), value != slot.initial { kept[slot.name] = value }
        }
        mount.cancelPendingAwaits()
        guard showPage(in: mount.frame) else { return }
        barTitle = defaultBarTitle
        pageScroll(toY: place)
        if let field { platformView?.focusField(id: field, selectAll: false) }
    }
    private let appearanceDisposable = MetaDisposable()
    private var appliedAppearance: Appearance?
    private weak var appliedTheme: PresentationTheme?
    private weak var appliedLanguage: AnyObject?
    private var appliedTimeZone: String?
    deinit {
        platformView?.cancelPendingAwaits()
        navigationObserver?.dispose()
        appearanceDisposable.dispose()
        if let node = pasteNode {
            node.isActive = false
            let window = pasteWindow
            if Thread.isMainThread { LoomPasteHandlerNode.unwindIfTop(node, on: window) }
            else { DispatchQueue.main.async { LoomPasteHandlerNode.unwindIfTop(node, on: window) } }
        }
    }
    private var longFrames = 0
    private var dropped: (url: URL, data: Data?, reason: String)?
    private func guardLimits(_ metrics: LoomMetrics) {
        guard let url = origin.userChangeURL, let view = loomView else { return }
        longFrames = metrics.lastFlush + metrics.lastLayout + metrics.lastRender > LoomRuntimeLimits.longFrameMilliseconds ? longFrames + 1 : 0
        guard let reason = view.limitExceeded ?? (longFrames >= LoomRuntimeLimits.longFramesInARow ? "\(longFrames) frames over \(Int(LoomRuntimeLimits.longFrameMilliseconds)) ms" : nil) else { return }
        longFrames = 0
        dropped = (url, try? Data(contentsOf: url), reason)
        DispatchQueue.main.async { [weak self] in self?.dropOverride(url, reason) }
    }
    private func dropOverride(_ url: URL, _ reason: String) {
        guard origin.userChangeURL == url, let bundled = try? source.bundledDocument() else { return }
        NSLog("Loom screen %@ drops %@: %@", source.id ?? "", url.path, reason)
        document = bundled
        if case .userPrelude = origin { origin = .userPreludeFallback(url, reason) }
        else { origin = .rejectedOverride(url, reason) }
        loomView?.trust = trust
        application?.reload(context: viewContext(environment.context), document: bundled, preservingInteraction: false)
        _ = statePublisher.swap(loomView?.statePublisher)
        loomView?.updateNow()
    }
    private var bottomInset: CGFloat = 0
    public var isModalScreen = false, closesWithBack = false
    open override var enableBack: Bool { navigationOptions["back"]?.isTruthy ?? !isModalScreen }
    open override var removeAfterDisapper: Bool {
        if let slot = meta["removeAfterDisappearState"]?.asString { return slotValue(slot)?.isTruthy == true }
        return meta["removeAfterDisappear"]?.isTruthy == true
    }
    open override var abolishWhenNavigationSame: Bool { document.meta["abolishWhenNavigationSame"]?.isTruthy == true }
    open override var navigationIdentity: String { "\(super.navigationIdentity):\(screenId ?? "")" }
    open override var navigationBackKind: String { closesWithBack ? "close" : (slotValue("sidePanel")?.isTruthy == true ? "sidebar" : "back") }
    open override var commandBackKeyPassThrough: Bool { meta["commandBackKeyPassThrough"]?.isTruthy == true }
    open override var swipeBackUsesDistanceThreshold: Bool { navigationSession?.swipeBackUsesDistanceThreshold ?? (meta["swipeBackUsesDistanceThreshold"]?.isTruthy == true) }
    open override var committedSwipeBackBypassesBackHandler: Bool { meta["committedSwipeBackBypassesBackHandler"]?.isTruthy == true }
    open override var navigationBarActions: [Value]? { barButtonActions ?? doneAction ?? super.navigationBarActions }
    open override func performNavigationBarAction(_ id: String) {
        if performBarButton(id) { return }
        if id == "done", doneTitleKey != nil { pressDone() }
        else { super.performNavigationBarAction(id) }
    }
    open override var showsNavigationBack: Bool {
        guard let navigation = navigationController, navigation.empty !== self else { return false }
        return super.showsNavigationBack
    }
    public var leftModalHeader: ModalHeaderData?
    var usesDefaultBackModalHeader = false
    public var modalTopInset: CGFloat = 0 { didSet { applyInsets() } }
    public var modalBottomInset: CGFloat = 0 { didSet { applyInsets() } }
    public weak var sizingSection: LoomScreenController? { didSet { sizingSection?.onContentHeight = { [weak self] height in self?.onContentHeight?(height) } } }
    public var listHeight: CGFloat {
        if let height = (sizingSection ?? sizingTab)?.listHeight { return height > 0 ? height + max(0, (contentBarFrame(.zero)?.maxY ?? 0) - LoomModals.metric("headerHeight", screen: screenId)) : 0 }
        let measure = meta["measureOutsideScrollState"]?.asString.flatMap { application?.value(of: $0) }
        guard let loomView, let scroll = measure?.asString.flatMap({ loomView.element(id: $0) }).flatMap({ $0.kind == .scroll ? $0 : nil }) ?? loomView.firstScroll() else { return application?.listHeight(measureOutside: measure) ?? 0 }
        return (measure?.isTruthy == true ? loomView.heightOutside(scroll) : 0) + scroll.contentSize.height - scroll.contentInsetTop - scroll.contentInsetBottom
    }
    open override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        if let slot = widthSlot { loomView?.set(slot, .int(Int(size.width))) ?? application?.set([slot: .int(Int(size.width))]) }
        if let slot = heightSlot { loomView?.set(slot, .int(Int(size.height))) ?? application?.set([slot: .int(Int(size.height))]) }
        platformView?.frame = NSRect(origin: .zero, size: size)
        layoutSections(size)
        layoutSearchBand()
        applyPageClip()
    }
    public var onContentHeight: ((CGFloat) -> Void)?
    public var onScroll: ((CGFloat, CGFloat) -> Void)?
    var boxHeaderHeight: CGFloat? {
        guard let height = meta["boxHeaderHeight"]?.asDouble, height.isFinite, height > 0, navigationController?.hidesBarChrome(of: self) == true else { return nil }
        return CGFloat(height)
    }
    var contentTopInset: CGFloat { isModalScreen ? modalTopInset : boxHeaderHeight ?? (modal == nil && barHeight > 0 ? ContainerLayout.metric("top") : 0) }
    private func applyInsets() {
        platformView?.setScrollInsets(top: embeddedInsets?.top ?? contentTopInset, bottom: embeddedInsets?.bottom ?? (isModalScreen ? modalBottomInset : bottomInset))
        if embeddedInsets == nil { layoutSearchBand() }
    }
    private var embeddedInsets: NSEdgeInsets?
    private var lastScrollY: CGFloat = 0
    private var scrollSlot: String? { meta["scrollState"]?.asString }
    private var scrollEndDistance: CGFloat? { meta["scrollEndDistance"]?.asDouble.map { CGFloat($0) } }
    private func syncScrollState(_ scroll: any LoomScrollMetrics) {
        if let slot = scrollSlot { writeHostState(slot, .double(Double(scroll.scrollOffset.y - scroll.contentInsetTop))) }
    }
    private func syncScrollAfterUpdate() {
        guard scrollSlot != nil || scrollEndDistance != nil || pagesAtScrollEnd, let scroll = platformView?.pageScroll else { return }
        syncScrollState(scroll)
        guard scroll.contentSize.height != endCheckedHeight else { return }
        endCheckedHeight = scroll.contentSize.height
        guard scroll.contentSize.height > scroll.contentInsetTop + scroll.contentInsetBottom else { return }
        if reachesEnd(scroll, distance: scrollEndDistance ?? 1) { _ = handle("scrollEnd") }
    }
    private var endCheckedHeight: CGFloat = -1
    private var pagesAtScrollEnd: Bool { document.handlers.contains { $0.name == "scrollEnd" } }
    private func reachesEnd(_ scroll: any LoomScrollMetrics, distance: CGFloat) -> Bool { scroll.scrollOffset.y + scroll.frame.height > scroll.contentSize.height - scroll.contentInsetBottom - distance }
    private func checkScrollEnd(_ scroll: any LoomScrollMetrics) {
        let y = scroll.scrollOffset.y
        defer { lastScrollY = y }
        let atEnd = scrollEndDistance.map { reachesEnd(scroll, distance: $0) }
            ?? (y > lastScrollY && scroll.contentSize.height - y - scroll.frame.height <= scroll.frame.height)
        if atEnd { _ = handle("scrollEnd") }
    }
    public var pageExternalScroll: ((PlatformInputEvent) -> Bool)?
    public var pageClip: LoomPageClip? { didSet { if pageClip != oldValue { applyPageClip() } } }
    private var pageWheeling = false
    private var pageScrollObservers: [Int: () -> Void] = [:]
    private var nextPageScrollObserver = 0
    public func observePageScroll(_ observer: @escaping () -> Void) -> (() -> Void)? {
        guard platformView != nil else { return nil }
        if nextPageScrollObserver == 0, let view = loomView {
            view.addScrollObserver { [weak self, weak view] element in
                if let self, !self.pageScrollObservers.isEmpty, element === view?.firstScroll() { self.notifyPageScrolled() }
            }
        }
        nextPageScrollObserver += 1
        let id = nextPageScrollObserver
        pageScrollObservers[id] = observer
        return { [weak self] in self?.pageScrollObservers[id] = nil }
    }
    public func notifyPageScrolled() { pageScrollObservers.values.forEach { $0() } }
    public var isEmbeddedPage = false { didSet { if isEmbeddedPage { barHeight = 0 } } }
    open override func updateContainerContentInsets(_ insets: NSEdgeInsets) {
        super.updateContainerContentInsets(insets)
        sections?.updateInsets(sectionsContainerInsets)
        if contentSectionsBar != nil, isLoaded() { layoutSections(view.bounds.size) }
        bottomInset = insets.bottom
        if let slot = meta["containerBottomState"]?.asString {
            set(slot, .double(insets.bottom))
            handle("hostInsetsChanged")
        }
        applyInsets()
    }
    public var doneTitleKey: String?
    public var doneModalHeader: ModalHeaderData? {
        guard let key = doneTitleKey, !doneHidden else { return nil }
        var button = ModalHeaderData(title: localize(doneStateTitle ?? key), handler: { [weak self] in self?.pressDone() }, isCloseButton: false)
        button.actionState = ["enabled": .bool(doneEnabled), "loading": .bool(doneLoading)]
        return button
    }
    private func pressDone() { if doneEnabled, !doneLoading { done() } }
    public var doneEnabled = true { didSet { if doneEnabled != oldValue { navigationBarContentDidChange() } } }
    private var doneHidden = false, doneLoading = false, doneStateTitle: String?
    private var doneAction: [Value]? {
        guard let key = doneTitleKey else { return nil }
        let title = localize(doneStateTitle ?? key)
        return [.record(["id": .string("done"), "title": .string(title), "image": .string(""), "label": .string(title), "enabled": .bool(doneEnabled),
                         "hidden": .bool(doneHidden), "loading": .bool(doneLoading), "menu": .bool(false)])]
    }
    private func syncDoneEnabled() {
        if let name = meta["doneEnabled"]?.asString, let value = application?.value(of: name), value.isTruthy != doneEnabled { doneEnabled = value.isTruthy }
    }
    private func applyDoneState() {
        guard case let .record(state)? = boundState(usesPageButton ? "buttonState" : "doneState") else { return }
        let hidden = state["hidden"]?.isTruthy == true
        let loading = !hidden && state["loading"]?.isTruthy == true
        var changed = hidden != doneHidden || loading != doneLoading
        (doneHidden, doneLoading) = (hidden, loading)
        if !hidden, !loading {
            doneEnabled = state["enabled"]?.isTruthy != false
            if let key = state["title"]?.asString, key != doneStateTitle { doneStateTitle = key; changed = true }
        }
        if changed { navigationBarContentDidChange() }
    }
    private var usesPageButton: Bool { !isModalScreen && doneTitleKey != nil && meta["done"] == nil && meta["presentation"]?.asString == "modal" }
    private func done() { if !handle(usesPageButton ? "primary" : "done", directInput: usesPageButton && Platform.current.input.currentEvent?.kind == .mouseUp) { onEvent?("done", []) } }
    private var sendKeyPressed: Bool {
        guard let event = Platform.current.input.currentEvent, event.kind == .keyDown else { return true }
        return InterfaceRules.checkSendingAbility(for: event)
    }
    open override func returnKeyAction() -> KeyHandlerResult {
        if let hostedReturn { return hostedReturn() }
        let send = sendKeyPressed
        if runKey("return", send: send) { return .invoked }
        let sendable = send || platformView?.hasEnteredText != true
        if doneTitleKey != nil, sendable {
            done()
            return .invoked
        }
        if let platformView, window?.hasTextResponder == true, window?.hasFocus(in: platformView) == true { return .invokeNext }
        if loomView?.focusesCodeField == true { return .invokeNext }
        if sendable, let name = meta["returnKey"]?.asString, handle(name) { return .invoked }
        return isModalScreen || hostModal != nil ? .invoked : super.returnKeyAction()
    }
    public var afterDisappear, onClose: (() -> Void)?
    open override func didRemovedFromStack() {
        super.didRemovedFromStack()
        removeKeyHandlers()
        removeSwipeHandler()
        removePasteHandler()
        if !isModalScreen && hostModal == nil && !isFinishing {
            isDispatchingRemoval = true
            _ = handle("removed")
            isDispatchingRemoval = false
        }
        platformView?.cancelScheduledActions()
        LoomScreenOverlayHooks.didDisappear?(self)
        afterDisappear?()
        let close = onClose
        onClose = nil
        close?()
        platformView?.cancelPendingAwaits()
    }
    open override var canBecomeResponder: Bool { hostModal == nil }
    open override var responderPriority: HandlerPriority {
        switch boundState("priorityState")?.asString ?? meta["priority"]?.asString ?? "" {
        case "low": return .low
        case "medium": return .medium
        case "high": return .high
        case "modal": return .modal
        case "supreme": return .supreme
        default: return super.responderPriority
        }
    }
    private var focusesOnOpen: Bool { document.meta["autoFocus"]?.isTruthy ?? true }
    open override func becomeFirstResponder() -> Bool? {
        if navigationOptions["focus"]?.isTruthy == false { return false }
        if focusesOnOpen, application?.platformView?.hasTextInput == true || hostedTextInputResponder?() != nil { return true }
        return isPopoverScreen ? nil : super.becomeFirstResponder()
    }
    public var isPopoverScreen = false, popoverAutoclose = true
    open override var isAutoclosePopover: Bool { popoverAutoclose }
    open override var popoverBackgroundColor: LoomColor {
        if let slot = meta["popoverBackgroundState"]?.asString, slotValue(slot)?.asString == "clear" { return .clear }
        guard isPopoverScreen else { return super.popoverBackgroundColor }
        guard let token = meta["popoverBackground"]?.asString else { return .clear }
        return PlatformColor(overridden(environment.context).theme.color(nil, default: token)).cgColor
    }
    open override func firstResponder() -> LoomFocusTarget? {
        if let navigationSession { return navigationSession.firstResponder() }
        if searchShown, let input = searchBand?.input {
            if window?.focusTarget === input { return input }
            if !(ownsResponder(window?.focusTarget) && Self.editsText(in: window)), !Self.isVerticalArrowEvent { return input }
        }
        if let target = typeFocusResponder() ?? hostedTextInputResponder?() { return target }
        let kept = focusesOnOpen ? keptField : nil
        guard let mount = application?.platformView, focusesOnOpen || loomView != nil, let first = kept ?? mount.firstTextInputResponder() else { return super.firstResponder() }
        if let current = window?.focusTarget, current !== mount, window?.hasFocus(in: mount) == true, kept == nil || (current as? LoomView).map({ $0.focusedFieldId == nil }) != true { return current }
        return focusesOnOpen ? first : super.firstResponder()
    }
    private func typeFocusResponder() -> LoomFocusTarget? {
        guard let id = document.meta["typeFocus"]?.asString else { return nil }
        let current = window?.focusTarget
        return ownsResponder(current) && (Self.editsText(in: window) || Self.isVerticalArrowEvent) ? current : platformView?.textInputResponder(id: id)
    }
    private func ownsResponder(_ responder: LoomFocusTarget?) -> Bool { isLoaded() && (responder as? PlatformHost)?.isWithin(view) == true }
    private static var isVerticalArrowEvent: Bool {
        guard let event = Platform.current.input.currentEvent, event.kind == .keyDown else { return false }
        return event.keyPress == 126 || event.keyPress == 125
    }
    public func set(_ name: String, _ value: Value) {
        if Thread.isMainThread {
            return loomView?.set(name, value) ?? application?.set([name: value]) ?? (pending[name] = value)
        }
        if let publish = statePublisher.with({ $0 }) { publish(name, value) }
        else { DispatchQueue.main.async { [weak self] in self?.set(name, value) } }
    }
    public func localize(_ key: String) -> String { environment.context.localize(key) }
    public var libraries: LoomLibraries? { didSet { loomView?.install(libraries: viewContext(environment.context).libraries) } }
    public static var storeLibraries: ((LoomScreenController) -> LoomLibraries?)?
    public var presentationOverride: TelegramPresentationTheme? {
        didSet {
            guard presentationOverride !== oldValue else { return }
            application?.update(context: styled(environment.currentContext), themeOnly: true)
            LoomEmbeddedScreen.releaseUnusedOverrideContext()
        }
    }
    private func styled(_ base: LoomUIContext) -> LoomUIContext { LoomSkinHost.apply(overridden(base), id: source.id, document: document, origin: origin) }
    func overridden(_ base: LoomUIContext) -> LoomUIContext {
        guard let presentationOverride, presentationOverride !== appAppearance.presentation else { return base }
        return LoomEmbeddedScreen.overrideContext(presentationOverride, language: appAppearance.language) ?? base
    }
    private func viewContext(_ base: LoomUIContext) -> LoomUIContext {
        let store = document.functions.contains { $0.hasPrefix("store.") } ? LoomScreenController.storeLibraries?(self) : nil
        return source.viewContext(overridden(base), document: document, origin: origin, libraries: libraries, store: store, resolver: environment.resolver)
    }
    @discardableResult public func handle(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool { application?.handle(name, arguments, directInput: directInput) ?? false }
    open override func applyAppearance(_ theme: AnyObject) {
        guard let theme = (theme as? PresentationTheme).map({ navigationSession?.pageTheme ?? $0 }) else { return }
        defer { navigationSession?.pageThemeChanged() }
        let language = appAppearance.language, timeZone = appAppearance.timeZone
        let refreshesContext = appliedLanguage !== language || appliedTimeZone != timeZone
        if appliedTheme === theme, !refreshesContext, application != nil { return }
        (appliedTheme, appliedLanguage, appliedTimeZone) = (theme, language, timeZone)
        super.applyAppearance(theme)
        if hasClearBackground { self.backgroundColor = .clear }
        application?.update(context: refreshesContext ? viewContext(environment.refresh()) : styled(environment.refreshTheme()), themeOnly: !refreshesContext)
        barTitle = defaultBarTitle
        doneStateTitle = nil
        applyDoneState()
        navigationBarContentDidChange()
        updateChromeTheme()
    }
}
extension LoomScreenSource {
    func openPage(_ document: Document, context: LoomUIContext, state: [String: Value], frame: CGRect, images: LoomImageSource?, media: LoomNativeControlFactory?, mediaMeasure: LoomNativeControlMeasure?, layers: LoomHostedLayerFactory?, trust: LoomTrust, hostText: LoomHostText?) -> LoomApplicationPage? {
        let page = LoomApplicationPage(id: id, document: document, context: context, initialState: state, frame: frame, images: images, media: media, mediaMeasure: mediaMeasure, layers: layers, trust: trust, hostTextRegistry: hostText, mountsPlatformView: !document.uses(.rich) && !LoomScreenController.pagesOnLoomView.contains(id ?? ""))
        guard page.platformView != nil, page.view != nil || page.page != nil else { return nil }
        page.view?.hostedViewsFollowScroll = true
        return page
    }
}

extension LoomPageView {
    func passScroll(to external: @escaping (PlatformInputEvent) -> Bool?) {
        shouldScroll = { [weak self] event in
            (self?.window as? HandlerWindow)?.inLiveSwiping != true && event.platformEvent.flatMap(external) != true
        }
    }
}

extension LoomScreenController {
    public var pageOffset: NSPoint { platformView?.pageScroll.map { NSPoint(x: 0, y: $0.scrollOffset.y - $0.contentInsetTop) } ?? .zero }
    public var pageInsets: NSEdgeInsets {
        get { platformView?.pageScroll.map { NSEdgeInsets(top: $0.contentInsetTop, left: 0, bottom: $0.contentInsetBottom, right: 0) } ?? embeddedInsets ?? NSEdgeInsets(top: contentTopInset, left: 0, bottom: isModalScreen ? modalBottomInset : bottomInset, right: 0) }
        set {
            embeddedInsets = newValue
            applyInsets()
            platformView?.updateNow()
        }
    }
    public func pageScrollWheel(with event: PlatformInputEvent) {
        guard !pageWheeling else { return }
        pageWheeling = true
        if let view = loomView, let scroll = view.firstScroll() { view.scroll(event, in: scroll) } else { platformView?.deliver(event) }
        pageWheeling = false
    }
    public func pageScroll(toY y: CGFloat, animated: Bool = false) {
        if let page = platformView, let scroll = page.pageScroll { page.scrollPage(to: y + scroll.contentInsetTop, animated: animated) }
    }
    public func pageScrollToTop(animated: Bool, completion: @escaping (Bool) -> Void) {
        guard let page = platformView, let scroll = page.pageScroll, scroll.scrollOffset.y != 0 else { return completion(true) }
        page.scrollPage(to: 0, animated: animated)
        if animated { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { completion(true) } } else { completion(true) }
    }
}
