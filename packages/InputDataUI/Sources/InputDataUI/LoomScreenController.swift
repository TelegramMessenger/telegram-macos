import Cocoa
import LoomCore
import LoomTelegram
import LoomUI
import TGUIKit
import SwiftSignalKit
import TelegramTheme

public final class LoomUIEnvironment {
    private let make: () -> LoomUIContext
    private let themeKey: (() -> AnyHashable)?
    private let retheme: ((inout LoomUIContext) -> Void)?
    private var appliedThemeKey: AnyHashable?
    public private(set) var context: LoomUIContext
    public private(set) var contextBuilds = 1
    public private(set) var themeBuilds = 0
    public let resolver: LoomScreenResolver

    private static let overrideLibraries = LoomTelegramLibraries.registry()

    public init(overrides: URL? = nil, signer: LoomOverrideSigner? = nil, requireSignatures: Bool = false, overrideTrust: LoomTrust = .user, themeKey: (() -> AnyHashable)? = nil, retheme: ((inout LoomUIContext) -> Void)? = nil, _ make: @escaping () -> LoomUIContext) {
        self.make = make
        self.themeKey = themeKey
        self.retheme = retheme
        self.context = make()
        self.appliedThemeKey = themeKey?()
        var resolver = LoomScreenResolver(directory: overrides, prelude: LoomPrelude.telegram, signer: signer, requireSignatures: requireSignatures)
        resolver.libraries = LoomUIEnvironment.overrideLibraries
        resolver.overrideTrust = overrideTrust
        resolver.grantsAppAccess = true
        if let overrides {
            let watcher = LoomOverrideWatcher.shared(overrides)
            resolver.cache = watcher.cache
            resolver.userPrelude = watcher.userPrelude
            let warm = resolver
            watcher.start { warm.warm(id: $0) }
        }
        self.resolver = resolver
    }

    @discardableResult
    public func refresh() -> LoomUIContext {
        context = make()
        contextBuilds += 1
        appliedThemeKey = themeKey?()
        return context
    }

    @discardableResult
    public func refreshTheme() -> LoomUIContext {
        guard let retheme else { return refresh() }
        let key = themeKey?()
        if let key, key == appliedThemeKey { return context }
        retheme(&context)
        themeBuilds += 1
        appliedThemeKey = key
        return context
    }

    public var tracksTheme: Bool { themeKey != nil && retheme != nil }

    public func derived(_ make: @escaping () -> LoomUIContext) -> LoomUIEnvironment {
        LoomUIEnvironment(overrides: resolver.directory, signer: resolver.signer, requireSignatures: resolver.requireSignatures, overrideTrust: resolver.overrideTrust, make)
    }
}

public protocol LoomPageHost: AnyObject {
    func pushLoomPage(_ page: LoomScreenController)
    func popLoomPage(_ page: LoomScreenController)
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

    public static func didChange(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        LoomScreenSource.forgetDecodedScreens()
        LoomScreenController.reloadDownloadedScreens(ids)
        LoomEmbeddedScreen.reloadDownloadedScreens(ids)
        LoomNavigationBarLayout.reloadDownloadedScreens(ids)
    }
}

public enum LoomScreenSource {
    case source(String)
    case binary(Data)
    case screen(id: String, bundled: String)
    case bundled(id: String, bundle: Bundle)

    public var id: String? {
        switch self {
        case let .screen(id, _), let .bundled(id, _): return id
        default: return nil
        }
    }

    public var bundledSource: String? {
        switch self {
        case let .screen(_, source): return source
        case let .bundled(id, bundle): return bundle.url(forResource: id, withExtension: "loom", subdirectory: "Loom").flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        default: return nil
        }
    }

    private final class DecodedDocument {
        let document: Document
        let revision: UInt64?

        init(_ document: Document, revision: UInt64? = nil) {
            self.document = document
            self.revision = revision
        }
    }

    private static let decoded: NSCache<NSString, DecodedDocument> = {
        let cache = NSCache<NSString, DecodedDocument>()
        cache.countLimit = 24
        cache.totalCostLimit = 8 << 20
        return cache
    }()

    private static let compiledSources: NSCache<NSString, DecodedDocument> = {
        let cache = NSCache<NSString, DecodedDocument>()
        cache.countLimit = 24
        cache.totalCostLimit = 1 << 20
        return cache
    }()

    private static func estimatedDecodedCost(encodedBytes: Int) -> Int { encodedBytes * 8 }

    private static func cacheBundled(_ entry: DecodedDocument, forKey key: NSString, encodedBytes: Int) {
        let cost = estimatedDecodedCost(encodedBytes: encodedBytes)
        if cost <= decoded.totalCostLimit {
            decoded.setObject(entry, forKey: key, cost: cost)
        }
    }

    private static func bundledBinary(id: String, bundle: Bundle) -> Data? {
        if let downloaded = LoomDownloadedScreens.provider?(id) { return downloaded }
        return ownBinary(id: id, bundle: bundle)
    }

    private static func ownBinary(id: String, bundle: Bundle) -> Data? {
        let direct = bundle.resourceURL.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Loom/\(id).loomb")) }
        return direct ?? bundle.url(forResource: id, withExtension: "loomb", subdirectory: "Loom").flatMap { try? Data(contentsOf: $0) }
    }

    private static func decodeBundled(_ data: Data, id: String, bundle: Bundle) throws -> Document {
        do {
            return try Document(data: data, limits: .bundled)
        } catch {
            guard let own = ownBinary(id: id, bundle: bundle), own != data else { throw error }
            LoomDownloadedScreens.report?(id, "\(error)")
            return try Document(data: own, limits: .bundled)
        }
    }

    static func forgetDecodedScreens() {
        decoded.removeAllObjects()
        #if DEBUG
        baselines.removeAllObjects()
        preparedCheckoutsLock.lock()
        preparedCheckouts.removeAll()
        preparedCheckoutsLock.unlock()
        #else
        preparationLock.lock()
        preparation = nil
        preparationLock.unlock()
        #endif
    }

    #if DEBUG
    private final class BundledBaseline {
        let data: Data
        let document: Document

        init(data: Data, document: Document) {
            self.data = data
            self.document = document
        }
    }

    private static let baselines: NSCache<NSString, BundledBaseline> = {
        let cache = NSCache<NSString, BundledBaseline>()
        cache.countLimit = 24
        cache.totalCostLimit = 8 << 20
        return cache
    }()

    private final class CheckoutDocument {
        let revision: UInt64?
        let document: Document
        let encodedBytes: Int

        init(revision: UInt64?, document: Document, encodedBytes: Int) {
            self.revision = revision
            self.document = document
            self.encodedBytes = encodedBytes
        }
    }

    private static let checkoutDecoding = DispatchQueue(label: "loom.screen.checkout-decode", qos: .userInitiated)
    private static let preparedCheckoutsLock = NSLock()
    private static var preparedCheckouts: [NSString: CheckoutDocument] = [:]

    private static func bundledBaseline(_ data: Data, id: String, bundle: Bundle, key: NSString) throws -> Document {
        if let hit = baselines.object(forKey: key), hit.data == data { return hit.document }
        let document = try decodeBundled(data, id: id, bundle: bundle)
        let cost = estimatedDecodedCost(encodedBytes: data.count)
        if cost <= baselines.totalCostLimit {
            baselines.setObject(BundledBaseline(data: data, document: document), forKey: key, cost: cost)
        }
        return document
    }

    private static func takePreparedCheckout(_ key: NSString, revision: UInt64?) -> CheckoutDocument? {
        preparedCheckoutsLock.lock()
        defer { preparedCheckoutsLock.unlock() }
        guard let prepared = preparedCheckouts[key], prepared.revision == revision else { return nil }
        preparedCheckouts[key] = nil
        return prepared
    }

    private static func hasPreparedCheckout(_ key: NSString, revision: UInt64?) -> Bool {
        preparedCheckoutsLock.lock()
        defer { preparedCheckoutsLock.unlock() }
        return preparedCheckouts[key]?.revision == revision
    }

    private static func checkoutDocument(_ data: Data, snapshot: LoomLiveRevisions.Snapshot?, id: String, bundle: Bundle, key: NSString) throws -> CheckoutDocument {
        if let prepared = takePreparedCheckout(key, revision: snapshot?.revision) { return prepared }
        let bundled = try bundledBaseline(data, id: id, bundle: bundle, key: key)
        if let candidate = snapshot?.document,
           LoomScreenResolver.contractViolation(candidate, against: bundled) == nil,
           bundled.meta["sensitive"]?.isTruthy != true || candidate.meta["sensitive"]?.isTruthy == true {
            return CheckoutDocument(revision: snapshot?.revision, document: candidate, encodedBytes: snapshot?.encodedByteCount ?? data.count)
        }
        return CheckoutDocument(revision: snapshot?.revision, document: bundled, encodedBytes: data.count)
    }

    private var checkoutNeedsDecoding: Bool {
        guard case let .bundled(id, bundle) = self else { return false }
        return liveSnapshot(id: id, bundle: bundle)?.encodedByteCount != nil
    }

    private func prepareCheckout() {
        guard case let .bundled(id, bundle) = self, let snapshot = liveSnapshot(id: id, bundle: bundle) else { return }
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        if LoomScreenSource.decoded.object(forKey: key)?.revision == snapshot.revision || Self.hasPreparedCheckout(key, revision: snapshot.revision) { return }
        guard let data = Self.bundledBinary(id: id, bundle: bundle),
              let prepared = try? Self.checkoutDocument(data, snapshot: snapshot, id: id, bundle: bundle, key: key) else { return }
        Self.preparedCheckoutsLock.lock()
        Self.preparedCheckouts[key] = prepared
        Self.preparedCheckoutsLock.unlock()
    }
    #endif

    #if !DEBUG
    private final class BundledPreparation {
        let bundle: Bundle
        let id: String
        let ignoredID: String?
        var prefix: Document.BinaryPrefix?

        init(bundle: Bundle, id: String, ignoredID: String?) {
            self.bundle = bundle
            self.id = id
            self.ignoredID = ignoredID
        }
    }

    private static let preparationLock = NSLock()
    private static var preparation: BundledPreparation?

    private static func takePreparation(id: String, bundle: Bundle) -> Document.BinaryPrefix? {
        preparationLock.lock()
        defer { preparationLock.unlock() }
        guard let pending = preparation, pending.bundle == bundle, pending.ignoredID != id else { return nil }
        preparation = nil
        return pending.id == id ? pending.prefix : nil
    }
    #endif

    public var isDocumentPrepared: Bool {
        guard case let .bundled(id, bundle) = self else { return true }
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        #if DEBUG
        let revision = liveSnapshot(id: id, bundle: bundle)?.revision
        if let hit = LoomScreenSource.decoded.object(forKey: key), hit.revision == revision { return true }
        return Self.hasPreparedCheckout(key, revision: revision)
        #else
        if LoomScreenSource.decoded.object(forKey: key) != nil { return true }
        Self.preparationLock.lock()
        defer { Self.preparationLock.unlock() }
        guard let pending = Self.preparation, pending.id == id, pending.bundle == bundle else { return false }
        return pending.prefix != nil
        #endif
    }

    public func prepareDocumentOffMain(_ done: (() -> Void)? = nil) {
        #if DEBUG
        guard case let .bundled(id, bundle) = self else {
            done.map { DispatchQueue.main.async(execute: $0) }
            return
        }
        let source = self
        Self.checkoutDecoding.async {
            let key = "\(bundle.bundlePath)/\(id)" as NSString
            let snapshot = source.liveSnapshot(id: id, bundle: bundle)
            if LoomScreenSource.decoded.object(forKey: key)?.revision != snapshot?.revision, !Self.hasPreparedCheckout(key, revision: snapshot?.revision),
               let data = Self.bundledBinary(id: id, bundle: bundle),
               let prepared = try? Self.checkoutDocument(data, snapshot: snapshot, id: id, bundle: bundle, key: key) {
                Self.preparedCheckoutsLock.lock()
                Self.preparedCheckouts[key] = prepared
                Self.preparedCheckoutsLock.unlock()
            }
            done.map { DispatchQueue.main.async(execute: $0) }
        }
        #else
        prepareBundledOffMain(ignoring: nil) {
            done.map { DispatchQueue.main.async(execute: $0) }
        }
        #endif
    }

    public func prewarmBundledDocument(ignoring ignoredID: String? = nil) {
        #if !DEBUG
        prepareBundledOffMain(ignoring: ignoredID) {}
        #endif
    }

    #if !DEBUG
    private static let bundledPreparing = DispatchQueue(label: "loom.screen.bundled-prepare", qos: .userInitiated)

    private func prepareBundledOffMain(ignoring ignoredID: String?, finished: @escaping () -> Void) {
        guard case let .bundled(id, bundle) = self else { return finished() }
        let key = "\(bundle.bundlePath)/\(id)" as NSString
        guard Self.decoded.object(forKey: key) == nil else { return finished() }
        let pending = BundledPreparation(bundle: bundle, id: id, ignoredID: ignoredID)
        Self.preparationLock.lock()
        guard Self.preparation == nil else {
            Self.preparationLock.unlock()
            return finished()
        }
        Self.preparation = pending
        Self.preparationLock.unlock()
        Self.bundledPreparing.async { [weak pending] in
            autoreleasepool {
                guard let pending else { return }
                let prefix = Self.bundledBinary(id: pending.id, bundle: pending.bundle)
                    .flatMap { try? Document.prepareBinaryPrefix($0, limits: .bundled) }
                Self.preparationLock.lock()
                if Self.preparation === pending {
                    if let prefix {
                        pending.prefix = prefix
                    } else {
                        Self.preparation = nil
                    }
                }
                Self.preparationLock.unlock()
            }
            finished()
        }
    }
    #endif

    public func cancelBundledDocumentPrewarm(ignoring ignoredID: String) {
        #if !DEBUG
        guard case let .bundled(id, bundle) = self else { return }
        Self.preparationLock.lock()
        defer { Self.preparationLock.unlock() }
        if let pending = Self.preparation, pending.id == id, pending.bundle == bundle, pending.ignoredID == ignoredID {
            Self.preparation = nil
        }
        #endif
    }

    public func bundledDocument() throws -> Document {
        switch self {
        case let .bundled(id, bundle):
            let key = "\(bundle.bundlePath)/\(id)" as NSString
            #if DEBUG
            let snapshot = liveSnapshot(id: id, bundle: bundle)
            if let hit = LoomScreenSource.decoded.object(forKey: key), hit.revision == snapshot?.revision { return hit.document }
            LoomScreenSource.decoded.removeObject(forKey: key)
            #else
            let prepared = Self.takePreparation(id: id, bundle: bundle)
            if let hit = LoomScreenSource.decoded.object(forKey: key) { return hit.document }
            if let prepared {
                let document = try Document(binaryPrefix: prepared)
                Self.cacheBundled(DecodedDocument(document), forKey: key, encodedBytes: prepared.encodedByteCount)
                return document
            }
            #endif
            if let data = Self.bundledBinary(id: id, bundle: bundle) {
                #if DEBUG
                let checkout = try Self.checkoutDocument(data, snapshot: snapshot, id: id, bundle: bundle, key: key)
                Self.cacheBundled(DecodedDocument(checkout.document, revision: snapshot?.revision), forKey: key, encodedBytes: checkout.encodedBytes)
                return checkout.document
                #else
                let bundled = try Self.decodeBundled(data, id: id, bundle: bundle)
                Self.cacheBundled(DecodedDocument(bundled), forKey: key, encodedBytes: data.count)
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
        default:
            return try document()
        }
    }

    #if DEBUG
    public static var developmentResolver: (() -> LoomScreenResolver)?
    public static var liveDocuments: (revisions: LoomLiveRevisions, register: (String, URL) -> Void)?

    private func liveSnapshot(id: String, bundle: Bundle) -> LoomLiveRevisions.Snapshot? {
        guard let liveDocuments = Self.liveDocuments else { return nil }
        let source = bundle.resourceURL?.appendingPathComponent("Loom/\(id).loom")
        if let source { liveDocuments.register(id, source) }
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

    public func developmentDocument() throws -> Document {
        try resolveDevelopmentDocument().0
    }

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
            observation.override = LoomOverrideWatcher.shared(directory).subscribe(id: id) {
                DispatchQueue.main.async(execute: update)
            }
        }
        return observation
    }
    #endif

    public func document() throws -> Document {
        switch self {
        case let .binary(data):
            return try Document(data: data)
        case let .screen(_, bundled):
            return try LoomScreenSource.source(bundled).document()
        case .bundled:
            return try bundledDocument()
        case let .source(text):
            let key = text as NSString
            if let hit = Self.compiledSources.object(forKey: key) { return hit.document }
            let doc = try LoomCompilation.document(text, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app)
            let cost = text.utf8.count + Self.estimatedDecodedCost(encodedBytes: doc.encoded().count)
            if cost <= Self.compiledSources.totalCostLimit {
                Self.compiledSources.setObject(DecodedDocument(doc), forKey: key, cost: cost)
            }
            return doc
        }
    }
}

public enum LoomScreenCatalog {
    public static func bundledScreens(in root: URL? = Bundle.main.resourceURL) -> [(id: String, url: URL)] {
        guard let root = root, let bundles = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var out: [(String, URL)] = []
        for bundle in bundles where bundle.pathExtension == "bundle" {
            let dir = bundle.appendingPathComponent("Contents/Resources/Loom")
            for file in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where file.pathExtension == "loomb" {
                let source = file.deletingPathExtension().appendingPathExtension("loom")
                out.append((file.deletingPathExtension().lastPathComponent, FileManager.default.fileExists(atPath: source.path) ? source : file))
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }

}

open class LoomScreenController: ViewController {
    private static let live = NSHashTable<LoomScreenController>.weakObjects()

    public static var front: LoomScreenController? {
        let visible = live.allObjects.filter { $0.loomView?.window?.isVisible == true }
        return visible.last { $0.loomView?.window === NSApp.keyWindow } ?? visible.last { $0.loomView?.window === NSApp.mainWindow } ?? visible.last
    }

    public static var visible: [LoomScreenController] {
        live.allObjects.filter { $0.loomView?.window?.isVisible == true }
    }

    public var screenId: String? { source.id }

    public private(set) lazy var stickerFiles = LoomStickerFiles()

    private var hostObjects: [String: AnyObject] = [:]

    public func hostObject<T: AnyObject>(_ key: String, make: () -> T) -> T {
        if let current = hostObjects[key] as? T { return current }
        let value = make()
        hostObjects[key] = value
        return value
    }

    public var screenSource: LoomScreenSource { source }

    private var observers: [(slot: String, last: Value?, handler: (Value) -> Void)] = []

    public func observe(_ slot: String, _ handler: @escaping (Value) -> Void) {
        observers.append((slot, nil, handler))
    }

    private func notifyObservers() {
        guard let view = loomView else { return }
        for i in observers.indices {
            guard let value = view.runtime.value(of: observers[i].slot), value != observers[i].last else { continue }
            let first = observers[i].last == nil
            observers[i].last = value
            if !first { observers[i].handler(value) }
        }
    }

    public var currentState: [String: Value] {
        guard document.meta["sensitive"]?.isTruthy != true else { return [:] }
        var state: [String: Value] = [:]
        if let view = loomView {
            let secrets = view.runtime.secretSlotNames
            for slot in document.state where !secrets.contains(slot.name) { state[slot.name] = view.runtime.value(of: slot.name) }
        }
        return state
    }

    public private(set) var document: Document
    public let environment: LoomUIEnvironment
    private let titleKey: String
    private let hostTextRegistry: LoomHostText?
    var pending: [String: Value]
    public private(set) var loomView: LoomView?
    private static let runtimeLock = NSLock()
    private var publishedRuntime: LoomRuntime?
    public var onEvent: ((String, [Value]) -> Void)?
    public var images: LoomImageSource? {
        didSet { loomView?.images = images }
    }
    public var media: LoomNativeControlFactory? {
        didSet { loomView?.media = media }
    }
    public var mediaMeasure: LoomNativeControlMeasure? {
        didSet { loomView?.mediaMeasure = mediaMeasure }
    }
    public var layers: LoomHostedLayerFactory? {
        didSet { loomView?.hostedLayers = layers }
    }
    public var hostedViewsFollowScroll = true {
        didSet { loomView?.hostedViewsFollowScroll = hostedViewsFollowScroll }
    }
    var aboveNativesInScrolls = false
    public var scrollElasticity: NSScrollView.Elasticity = .automatic {
        didSet { loomView?.scrollElasticity = scrollElasticity }
    }

    private let source: LoomScreenSource
    private var overrideSubscription: LoomOverrideWatcher.Subscription?
    #if DEBUG
    private var checkoutSubscription: LoomLiveRevisions.Subscription?
    #endif
    public private(set) var origin: LoomScreenOrigin = .bundled

    public var trust: LoomTrust {
        switch origin {
        case .override, .userPrelude: return environment.resolver.documentTrust
        case .bundled, .rejectedOverride, .userPreludeFallback: return source.id == nil ? .user : .app
        }
    }

    public weak var account: AnyObject?
    public weak var hostModal: ModalViewController?
    public var onStateUpdate: (() -> Void)?
    public var decoratePrimaryButton: ((TextButton) -> Void)?
    public var hostedTextInputResponder: (() -> NSResponder?)?
    public var onResult: ((Value) -> Void)?
    public var popFromStack: (() -> Void)?
    public weak var pageHost: LoomPageHost?

    @discardableResult
    public func pushPage(_ id: String, state: [String: Value], event: String) -> Bool {
        guard let page = LoomScreens.page(id, from: self, state: state) else { return false }
        return pushPage(page, event: event)
    }

    @discardableResult
    public func pushPage(_ page: LoomScreenController, event: String) -> Bool {
        final class Reply { var value: Value? }
        let reply = Reply()
        page.onResult = { reply.value = $0 }
        let deliver: () -> Void = { [weak self] in
            guard let value = reply.value, !event.isEmpty else { return }
            reply.value = nil
            _ = self?.handle(event, [value])
        }
        if let host = pageHost {
            page.leftModalHeader = ModalHeaderData(image: theme.icons.chatNavigationBack, handler: { [weak host, weak page] in
                guard let page else { return }
                host?.popLoomPage(page)
            }, isCloseButton: false)
            host.pushLoomPage(page)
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
    public var searchIsLoading = false {
        didSet {
            if oldValue != searchIsLoading {
                searchBand?.searchView.isLoading = searchIsLoading
            }
        }
    }
    var searchShown = false
    var reportedQuery = ""
    var appliedRightButton: Value?
    var barButtons: LoomBarButtons?
    var sections: LoomSections?
    var sectionsAppearance = LoomSectionsAppearance.hidden
    public var sectionControllers: [ViewController] = []
    public var sectionControllerProvider: ((String) -> ViewController?)?
    public var sectionPagingEnabled: (() -> Bool)?
    public var sectionsBarFactory: ((LoomScreenController) -> LoomSectionsBar)?
    public var centerBarFactory: ((LoomScreenController) -> TitledBarView)?
    var contentSectionsBar: LoomSectionsBar?
    weak var pasteWindow: Window?
    var previousPasteHandler: (() -> Bool)?

    public func finish(_ result: Value) {
        onResult?(result)
        guard !isDispatchingRemoval else { return }
        leave()
    }

    public func leave() {
        isFinishing = true
        if let modal = hostModal {
            modal.close()
        } else if popover != nil {
            closePopover()
        } else if let pop = popFromStack {
            pop()
        } else if let pageHost {
            pageHost.popLoomPage(self)
        } else {
            navigationController?.back()
        }
        isFinishing = false
    }

    open override func backKeyAction() -> KeyHandlerResult {
        if meta["backKeyPassThrough"]?.isTruthy == true || LoomScreenController.editsText(in: window) {
            return .invokeNext
        }
        return super.backKeyAction()
    }

    static func editsText(in window: NSWindow?) -> Bool {
        guard let editor = window?.firstResponder as? NSTextView else { return false }
        return editor.isEditable
    }

    open override func escapeKeyAction() -> KeyHandlerResult {
        if popover != nil || (!isModalScreen && hostModal == nil), runKey("escape") {
            return .invoked
        }
        return super.escapeKeyAction()
    }

    var handlesBack: Bool { document.handlers.contains { $0.name == "back" } }

    open override func invokeNavigationBack() -> Bool {
        guard !isFinishing, hostModal == nil, handlesBack else { return super.invokeNavigationBack() }
        handle("back")
        return false
    }

    open override var supportSwipes: Bool {
        let blocksSwipeBack = handlesBack && !committedSwipeBackBypassesBackHandler
        return blocksSwipeBack || mouseInsideNoSwipe || mouseOverHorizontalStrip || loomView?.pagerBlocksSwipeBack == true ? false : sectionsAllowSwipeBack && super.supportSwipes
    }

    private var mouseOverHorizontalStrip: Bool {
        guard meta["stripsBlockSwipe"]?.isTruthy == true, let view = loomView, let window = view.window else { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return view.deepestElement(at: point) { $0.kind == .hscroll && !$0.style.pager && $0.contentSize.width > $0.frame.width + 1 } != nil
    }

    private var mouseInsideNoSwipe: Bool {
        guard let ids = meta["noSwipe"]?.asString, let view = loomView, let window = view.window else { return false }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return ids.split(separator: ",").contains { id in
            guard let element = view.element(id: String(id)), !element.style.hidden else { return false }
            return view.rect(of: element).contains(point)
        }
    }

    public var meta: LoomRecord { document.meta }

    public static func owner(of view: NSView) -> LoomScreenController? {
        live.allObjects.first { $0.loomView === view }
    }

    public static func page(_ view: NSView) -> LoomScreenController? {
        live.allObjects.first { $0.isLoaded() && $0.view === view }
    }

    #if DEBUG
    public static var initTrace: ((String, String, CFTimeInterval) -> Void)?
    #endif

    public init(_ source: LoomScreenSource, environment: LoomUIEnvironment, titleKey: String = "", state: [String: Value] = [:], hostTextRegistry: LoomHostText? = nil) throws {
        self.source = source
        #if DEBUG
        var traceMark = CACurrentMediaTime()
        let traceStep: (String) -> Void = { step in
            guard let trace = LoomScreenController.initTrace else { return }
            let now = CACurrentMediaTime()
            trace(source.id ?? "-", step, now - traceMark)
            traceMark = now
        }
        #else
        let traceStep: (String) -> Void = { _ in }
        #endif
        var watched: (id: String, bundled: Document)?
        if let id = source.id {
            let bundled = try source.bundledDocument()
            traceStep("decode")
            if bundled.meta["sensitive"]?.isTruthy == true {
                self.document = bundled
            } else {
                watched = (id, bundled)
                if environment.resolver.directory != nil {
                    LoomScreenController.exportDefaultOffMain(id: id, source: source, resolver: environment.resolver)
                }
                traceStep("export")
                let (doc, origin) = environment.resolver.resolve(id: id, bundled: bundled)
                traceStep("resolve")
                self.document = doc
                self.origin = origin
                if case let .rejectedOverride(url, why) = origin { NSLog("Loom screen %@ ignores %@: %@", id, url.path, why) }
                if case let .userPreludeFallback(url, why) = origin { NSLog("Loom screen %@ shows its served document without %@: %@", id, url.path, why) }
            }
        } else {
            self.document = try source.document()
        }
        self.environment = environment
        self.titleKey = titleKey
        self.hostTextRegistry = hostTextRegistry
        self.pending = state
        self.doneTitleKey = document.meta["done"]?.asString
        if let prefetch = environment.context.theme.prefetchImages {
            LoomScreenController.prefetchImageNames(origin == .bundled ? source.id : nil, document, prefetch: prefetch)
        }
        traceStep("images")
        super.init()
        traceStep("super")
        if let watched { watchOverrides(id: watched.id, bundled: watched.bundled) }
        traceStep("watch")
        #if DEBUG
        checkoutSubscription = source.observeCheckout { [weak self] in self?.reloadCheckout() }
        traceStep("observe")
        #endif
    }

    private static let exportQueue = DispatchQueue(label: "loom.screen.export-default", qos: .utility)
    private static var exportedDefaults = Set<String>()

    private static func exportDefaultOffMain(id: String, source: LoomScreenSource, resolver: LoomScreenResolver) {
        guard exportedDefaults.insert(id).inserted else { return }
        exportQueue.async {
            if let text = source.bundledSource {
                resolver.exportDefault(id: id, source: text)
            }
        }
    }

    private static func prefetchImageNames(_ id: String?, _ document: Document, prefetch: @escaping ([String]) -> Void) {
        #if DEBUG
        if LoomScreenSource.liveDocuments != nil {
            exportQueue.async {
                let names = LoomThemeImages.names(in: document)
                DispatchQueue.main.async { prefetch(names) }
            }
            return
        }
        #endif
        prefetch(imageNames(id, document))
    }

    private static var imageNames: [String: [String]] = [:]

    private static func imageNames(_ id: String?, _ document: Document) -> [String] {
        #if DEBUG
        if LoomScreenSource.liveDocuments != nil { return LoomThemeImages.names(in: document) }
        #endif
        guard let id else { return LoomThemeImages.names(in: document) }
        if let names = imageNames[id] { return names }
        let names = LoomThemeImages.names(in: document)
        imageNames[id] = names
        return names
    }

    public var titleText: String? {
        didSet { if isLoaded() { setCenterTitle(defaultBarTitle) } }
    }

    open override var defaultBarTitle: String { sectionsSlot != nil && contentSectionsBar == nil ? "" : titleText ?? environment.context.localize(titleKey.isEmpty ? document.title : titleKey) }

    private var hasClearBackground: Bool { document.meta["background"]?.asString == "clear" }

    open override var backdorColor: NSColor {
        hasClearBackground ? .clear : super.backdorColor
    }

    open override var isOpaque: Bool {
        hasClearBackground ? false : super.isOpaque
    }

    public var isBarReal = false

    open override var barIsReal: Bool { isBarReal }

    open override func getCenterBarViewOnce() -> TitledBarView {
        makeSectionsBar() ?? centerBarFactory?(self) ?? super.getCenterBarViewOnce()
    }

    open override func viewDidLoad() {
        super.viewDidLoad()
        if images == nil { images = (account as? LoomUIContextProviding)?.loomImages }
        if let slot = widthSlot { pending[slot] = .int(Int(self.view.bounds.width)) }
        if let slot = heightSlot { pending[slot] = .int(Int(self.view.bounds.height)) }
        let base = environment.tracksTheme ? environment.refreshTheme() : environment.context
        let view = LoomView(document: document, context: viewContext(base), initialState: pending, frame: self.view.bounds, images: images, media: media, layers: layers, trust: trust, startsSources: false, rendersInitially: false, hostTextRegistry: hostTextRegistry)
        view.adoptBacking(of: hostModal?.modal?.window ?? navigationController?.window ?? NSApp.keyWindow ?? NSApp.mainWindow)
        if let mediaMeasure { view.mediaMeasure = mediaMeasure }
        loomView = view
        self.view.assistantContextProvider = self
        view.assistantContextProvider = self
        syncPublishedRuntime(view.runtime)
        LoomScreenController.live.add(self)
        appliedAppearance = appAppearance
        appliedThemeAndLanguage = (ObjectIdentifier(appAppearance.presentation), ObjectIdentifier(appAppearance.language))
        appearanceDisposable.set(appearanceSignal.start(next: { [weak self] appearance in
            guard let self, !self.isModalScreen, self.hostModal == nil, self.appliedAppearance != appearance else { return }
            self.appliedAppearance = appearance
            self.updateLocalizationAndTheme(theme: appearance.presentation)
        }))
        view.onEmit = { [weak self] name, args in self?.onEvent?(name, args) }
        view.onUpdate = { [weak self] metrics in
            guard let self = self else { return }
            self.notifyObservers()
            self.syncDoneEnabled()
            self.syncChrome(animated: true)
            self.applyDoneState()
            self.onStateUpdate?()
            (self.pageHost as? LoomModalController)?.screenChromeDidUpdate(self)
            self.readyIfLoaded()
            self.syncScrollAfterUpdate()
            self.onContentHeight?(self.listHeight)
            self.guardLimits(metrics)
        }
        view.startSources()
        pending = [:]
        view.autoresizingMask = [.width, .height]
        view.structuralAnimation = document.meta["structuralAnimation"]?.asDouble ?? 0.2
        if let background = document.meta["background"]?.asString {
            view.backgroundToken = background
        }
        if hasClearBackground {
            self.backgroundColor = .clear
        }
        view.acceptsFocus = document.meta["acceptsFocus"]?.isTruthy ?? !isPopoverScreen
        view.scrollElasticity = scrollElasticity
        view.shouldScroll = { [weak self, weak view] event in
            if (view?.window as? Window)?.inLiveSwiping ?? false { return false }
            if let external = self?.pageExternalScroll, external(event) { return false }
            return true
        }
        view.hostedViewsFollowScroll = hostedViewsFollowScroll
        view.aboveNativesInScrolls = aboveNativesInScrolls
        view.onScroll = { [weak self] scroll in
            guard let self else { return }
            (self.pageHost as? LoomModalController)?.screenDidScroll(self, scroll: scroll)
            self.onScroll?(scroll.scrollOffset.y, scroll.frame.height)
            self.syncScrollState(scroll)
            self.checkScrollEnd(scroll)
        }
        self.view.addSubview(view)
        applyInsets()
        view.updateNow()
        syncDoneEnabled()
        syncChrome(animated: false)
        if hostsSections {
            installSections()
        }
        if sections == nil {
            if readySlot == nil {
                readyOnce()
            } else {
                readyIfLoaded()
                if meta["readyWithoutTimeout"]?.isTruthy != true {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                        guard let self, self.sections == nil else { return }
                        self.readyOnce()
                    }
                }
            }
        }
        view.handle("appear")
        applyDoneState()
    }

    private var appearedOnce = false
    private var hiddenSinceAppear = false

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sectionsWillAppear(animated)
        _ = loomView?.handle("willAppear")
    }

    open override func viewDidAppear(_ animated: Bool) {
        if hostModal != nil {
            ViewControllerLifecycleHooks.didAppear?(self)
        } else {
            super.viewDidAppear(animated)
        }
        sectionsDidAppear(animated)
        if appearedOnce, hiddenSinceAppear {
            hiddenSinceAppear = false
            _ = loomView?.handle("reappear")
        }
        appearedOnce = true
        installKeyHandlers()
        installSwipeHandler()
        installPasteHandler()
        LoomScreenOverlayHooks.didAppear?(self)
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        removeKeyHandlers()
        removeSwipeHandler()
        removePasteHandler()
        sectionsWillDisappear(animated)
        _ = loomView?.handle("willDisappear")
    }

    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        sectionsDidDisappear(animated)
        if appearedOnce {
            hiddenSinceAppear = true
        }
        _ = loomView?.handle("disappear")
        LoomScreenOverlayHooks.didDisappear?(self)
    }

    private var widthSlot: String? { meta["widthState"]?.asString }
    private var heightSlot: String? { meta["heightState"]?.asString }

    private var readySlot: StateSlot? {
        guard let name = meta["ready"]?.asString else { return nil }
        return document.state.first { $0.name == name }
    }

    private func readyIfLoaded() {
        guard !didSetReady, sections == nil, let slot = readySlot, let value = loomView?.runtime.value(of: slot.name), value != slot.initial else { return }
        readyOnce()
    }

    private func watchOverrides(id: String, bundled: Document) {
        guard let dir = environment.resolver.directory else { return }
        let resolver = environment.resolver
        overrideSubscription = LoomOverrideWatcher.shared(dir).subscribe(id: id) { [weak self] in
            #if DEBUG
            let baseline = (try? self?.source.bundledDocument()) ?? bundled
            guard baseline.meta["sensitive"]?.isTruthy != true else { return }
            #else
            let baseline = bundled
            #endif
            let (doc, origin) = resolver.resolve(id: id, bundled: baseline)
            DispatchQueue.main.async { self?.applyOverride(doc, origin, id: id) }
        }
    }

    static func reloadDownloadedScreens(_ ids: Set<String>) {
        imageNames = imageNames.filter { !ids.contains($0.key) }
        for screen in live.allObjects {
            guard let id = screen.source.id, ids.contains(id), case .bundled = screen.source, let bundled = try? screen.source.bundledDocument() else { continue }
            let (document, origin) = bundled.meta["sensitive"]?.isTruthy == true ? (bundled, .bundled) : screen.environment.resolver.resolve(id: id, bundled: bundled)
            screen.applyOverride(document, origin, id: id)
        }
    }

    #if DEBUG
    private func reloadCheckout() {
        guard let id = source.id, let bundled = try? source.bundledDocument() else { return }
        if environment.resolver.userPrelude?.isActive == true { environment.resolver.userPrelude?.refresh(ids: [id]) }
        let (document, origin) = bundled.meta["sensitive"]?.isTruthy == true ? (bundled, .bundled) : environment.resolver.resolve(id: id, bundled: bundled)
        applyOverride(document, origin, id: id)
    }

    public func replaceDocument(_ document: Document) {
        applyOverride(document, origin, id: source.id ?? "")
    }
    #endif

    private func applyOverride(_ doc: Document, _ origin: LoomScreenOrigin, id: String) {
        if case let .rejectedOverride(url, why) = origin, !LoomScreenResolver.isOutdated(origin) {
            NSLog("Loom screen %@ keeps its document, ignoring %@: %@", id, url.path, why)
            return
        }
        if let url = origin.userChangeURL, let dropped, dropped.url == url, (try? Data(contentsOf: url)) == dropped.data { return }
        guard doc != document else { return }
        #if DEBUG
        let previousMeta = document.meta
        if doneTitleKey == previousMeta["done"]?.asString { doneTitleKey = doc.meta["done"]?.asString }
        #endif
        document = doc
        self.origin = origin
        #if DEBUG
        if let modal = hostModal as? LoomModalController, modal.screen === self {
            modal.applyLiveMeta(from: previousMeta)
        }
        #endif
        guard let loomView else { return }
        #if DEBUG
        loomView.structuralAnimation = doc.meta["structuralAnimation"]?.asDouble ?? 0.2
        loomView.backgroundToken = doc.meta["background"]?.asString ?? "background"
        loomView.acceptsFocus = doc.meta["acceptsFocus"]?.isTruthy ?? !isPopoverScreen
        setCenterTitle(defaultBarTitle)
        #endif
        loomView.trust = trust
        #if DEBUG
        loomView.reload(context: viewContext(environment.context), document: doc)
        #else
        loomView.update(context: viewContext(environment.context), document: doc)
        #endif
        syncPublishedRuntime(loomView.runtime)
    }

    private let appearanceDisposable = MetaDisposable()
    private var appliedAppearance: Appearance?
    private var appliedThemeAndLanguage: (theme: ObjectIdentifier, language: ObjectIdentifier)?

    deinit {
        loomView?.runtime.cancelPendingAwaits()
        appearanceDisposable.dispose()
    }

    private var longFrames = 0
    private var dropped: (url: URL, data: Data?, reason: String)?

    private func guardLimits(_ metrics: LoomMetrics) {
        guard let url = origin.userChangeURL, let view = loomView else { return }
        longFrames = metrics.lastFlush + metrics.lastLayout + metrics.lastRender > LoomRuntimeLimits.longFrameMilliseconds ? longFrames + 1 : 0
        guard let reason = view.runtime.exceeded ?? (longFrames >= LoomRuntimeLimits.longFramesInARow ? "\(longFrames) frames over \(Int(LoomRuntimeLimits.longFrameMilliseconds)) ms" : nil) else { return }
        longFrames = 0
        dropped = (url, try? Data(contentsOf: url), reason)
        DispatchQueue.main.async { [weak self] in self?.dropOverride(url, reason) }
    }

    private func dropOverride(_ url: URL, _ reason: String) {
        guard origin.userChangeURL == url, let bundled = try? source.bundledDocument() else { return }
        NSLog("Loom screen %@ drops %@: %@", source.id ?? "", url.path, reason)
        document = bundled
        if case .userPrelude = origin {
            origin = .userPreludeFallback(url, reason)
        } else {
            origin = .rejectedOverride(url, reason)
        }
        loomView?.trust = trust
        loomView?.update(context: viewContext(environment.context), document: bundled)
        syncPublishedRuntime(loomView?.runtime)
        loomView?.updateNow()
    }

    private var bottomInset: CGFloat = 0
    public var isModalScreen = false

    open override var enableBack: Bool { !isModalScreen }

    open override var removeAfterDisapper: Bool { document.meta["removeAfterDisappear"]?.isTruthy == true }

    open override var abolishWhenNavigationSame: Bool { document.meta["abolishWhenNavigationSame"]?.isTruthy == true }

    open override var navigationIdentity: String { "\(super.navigationIdentity):\(screenId ?? "")" }

    public var closesWithBack = false

    open override func backSettings() -> (String, CGImage?) {
        closesWithBack ? ("", theme.icons.dismissPinned) : super.backSettings()
    }

    open override func getLeftBarViewOnce() -> BarView {
        if let navigation = navigationController, navigation.empty !== self || closesWithBack {
            return super.getLeftBarViewOnce()
        }
        return BarView(controller: self)
    }
    public var leftModalHeader: ModalHeaderData?
    public var centerModalHeader: ModalHeaderData?
    public var rightModalHeader: ModalHeaderData?
    public var modalTopInset: CGFloat = 0 {
        didSet { applyInsets() }
    }
    public var modalBottomInset: CGFloat = 0 {
        didSet { applyInsets() }
    }

    public var listHeight: CGFloat {
        guard let scroll = loomView?.firstScroll() else { return 0 }
        return scroll.contentSize.height - scroll.contentInsetTop - scroll.contentInsetBottom
    }

    open override func viewDidResized(_ size: NSSize) {
        super.viewDidResized(size)
        if let slot = widthSlot { loomView?.runtime.set(slot, .int(Int(size.width))) }
        if let slot = heightSlot { loomView?.runtime.set(slot, .int(Int(size.height))) }
        loomView?.frame = NSRect(origin: .zero, size: size)
        sections?.container.view.frame = sectionsFrame(size)
        layoutContentSectionsBar(size)
        layoutSearchBand()
    }
    public var onContentHeight: ((CGFloat) -> Void)?
    public var onScroll: ((CGFloat, CGFloat) -> Void)?

    public var contentHeight: CGFloat {
        loomView?.firstScroll()?.contentSize.height ?? 0
    }

    var contentTopInset: CGFloat {
        isModalScreen ? modalTopInset : (modal == nil && bar.height > 0 ? NavigationBarView.contentTopInset.top : 0)
    }

    private func applyInsets() {
        if let insets = embeddedInsets {
            loomView?.setScrollInsets(top: insets.top, bottom: insets.bottom)
            return
        }
        loomView?.setScrollInsets(top: contentTopInset, bottom: isModalScreen ? modalBottomInset : bottomInset)
        layoutSearchBand()
    }

    private var embeddedInsets: NSEdgeInsets?
    private var lastScrollY: CGFloat = 0

    private var scrollSlot: String? { meta["scrollState"]?.asString }
    private var scrollEndDistance: CGFloat? { meta["scrollEndDistance"]?.asDouble.map { CGFloat($0) } }

    private func syncScrollState(_ scroll: Element) {
        guard let slot = scrollSlot, let view = loomView else { return }
        let value = Value.double(Double(scroll.scrollOffset.y - scroll.contentInsetTop))
        if view.runtime.value(of: slot) != value { view.runtime.set(slot, value) }
    }

    private func syncScrollAfterUpdate() {
        guard scrollSlot != nil || scrollEndDistance != nil, let scroll = loomView?.firstScroll() else { return }
        syncScrollState(scroll)
        guard let distance = scrollEndDistance, scroll.contentSize.height != endCheckedHeight else { return }
        endCheckedHeight = scroll.contentSize.height
        if reachesEnd(scroll, distance: distance) { _ = handle("scrollEnd") }
    }

    private var endCheckedHeight: CGFloat = -1

    private func reachesEnd(_ scroll: Element, distance: CGFloat) -> Bool {
        scroll.scrollOffset.y + scroll.frame.height > scroll.contentSize.height - scroll.contentInsetBottom - distance
    }

    private func checkScrollEnd(_ scroll: Element) {
        let y = scroll.scrollOffset.y
        defer { lastScrollY = y }
        if let distance = scrollEndDistance {
            if reachesEnd(scroll, distance: distance) { _ = handle("scrollEnd") }
            return
        }
        guard y > lastScrollY else { return }
        let remaining = scroll.contentSize.height - y - scroll.frame.height
        if remaining <= scroll.frame.height {
            _ = handle("scrollEnd")
        }
    }

    public var pageExternalScroll: ((NSEvent) -> Bool)?
    private var pageWheeling = false
    private var pageScrollObservers: [Int: () -> Void] = [:]
    private var nextPageScrollObserver = 0
    private var pageScrollObserverInstalled: (view: LoomView, id: Int)?

    func observeLayerPageScroll(_ observer: @escaping () -> Void) -> (() -> Void)? {
        guard let view = loomView else { return nil }
        if pageScrollObserverInstalled?.view !== view {
            if let installed = pageScrollObserverInstalled { installed.view.removeScrollObserver(installed.id) }
            let id = view.addScrollObserver { [weak self, weak view] element in
                guard let self, !self.pageScrollObservers.isEmpty, element === view?.firstScroll() else { return }
                self.firePageScrollObservers()
            }
            pageScrollObserverInstalled = (view, id)
        }
        nextPageScrollObserver += 1
        let id = nextPageScrollObserver
        pageScrollObservers[id] = observer
        return { [weak self] in self?.pageScrollObservers[id] = nil }
    }

    func firePageScrollObservers() {
        for observer in pageScrollObservers.values { observer() }
    }

    public var isEmbeddedPage = false {
        didSet {
            guard isEmbeddedPage else { return }
            hostedViewsFollowScroll = true
            bar = .init(height: 0)
        }
    }

    open override func updateContainerContentInsets(_ insets: NSEdgeInsets, transition: ContainedViewLayoutTransition) {
        super.updateContainerContentInsets(insets, transition: transition)
        sections?.container.updateContainerContentInsets(sectionsContainerInsets, transition: transition)
        if contentSectionsBar != nil, isLoaded() {
            sections?.container.view.frame = sectionsFrame(view.bounds.size)
            layoutContentSectionsBar(view.bounds.size)
        }
        bottomInset = insets.bottom
        applyInsets()
    }

    public var doneTitleKey: String?
    public var doneEnabled = true {
        didSet {
            (rightBarView as? TextButtonBarView)?.isEnabled = doneEnabled
        }
    }

    private func syncDoneEnabled() {
        guard let name = meta["doneEnabled"]?.asString, let value = loomView?.runtime.value(of: name), value.isTruthy != doneEnabled else { return }
        doneEnabled = value.isTruthy
    }

    open override func getRightBarViewOnce() -> BarView {
        if let bar = makeBarButtons() { return bar }
        guard let key = doneTitleKey else { return makeRightButton() ?? super.getRightBarViewOnce() }
        let caption = LoomAttributedText(frame: NSMakeRect(0, 0, 16, 14), alignment: .center, usesNativeFontSmoothing: true)
        let titleButton = TextButton(titleView: caption, updateTitle: { text in
            caption.update(text, width: .greatestFiniteMagnitude, lineLimit: 1)
        })
        let button = TextButtonBarView(controller: self, text: localize(key), style: navigationButtonStyle, titleButton: titleButton)
        button.set(handler: { [weak self] _ in self?.done() }, for: .Click)
        button.isEnabled = doneEnabled
        applyDoneState(to: button)
        return button
    }

    private var doneStateTitle: String?

    private func applyDoneState(to button: TextButtonBarView? = nil) {
        guard let slot = meta["doneState"]?.asString, let button = button ?? rightBarView as? TextButtonBarView, case let .record(state)? = loomView?.runtime.value(of: slot) else { return }
        button.isHidden = state["hidden"]?.isTruthy == true
        if button.isHidden { return }
        if state["loading"]?.isTruthy == true {
            button.isLoading = true
            return
        }
        button.isLoading = false
        doneEnabled = state["enabled"]?.isTruthy != false
        button.isEnabled = doneEnabled
        if let key = state["title"]?.asString, key != doneStateTitle {
            doneStateTitle = key
            button.set(text: localize(key), for: .Normal)
        }
    }

    private func done() {
        if !handle("done") { onEvent?("done", []) }
    }

    private var sendKeyPressed: Bool {
        guard let event = Control.currentInteractionEvent, event.type == .keyDown else { return true }
        return InputDataUIHooks.shared.checkSendingAbility(event)
    }

    private var returnMeetsSendKey: Bool {
        sendKeyPressed || loomView?.hasEnteredText != true
    }

    open override func returnKeyAction() -> KeyHandlerResult {
        if runKey("return", send: sendKeyPressed) {
            return .invoked
        }
        let sendable = returnMeetsSendKey
        if doneTitleKey != nil, sendable {
            done()
            return .invoked
        }
        if let loomView = loomView, let responder = window?.firstResponder as? NSView, responder is NSText || responder is NSTextField, responder.isDescendant(of: loomView) {
            return .invokeNext
        }
        if loomView?.focusesCodeField == true {
            return .invokeNext
        }
        if sendable, let name = meta["returnKey"]?.asString, handle(name) {
            return .invoked
        }
        if isModalScreen || hostModal != nil {
            return .invoked
        }
        return super.returnKeyAction()
    }

    public var afterDisappear: (() -> Void)?
    public var onClose: (() -> Void)?

    open override func didRemovedFromStack() {
        super.didRemovedFromStack()
        if !isModalScreen && hostModal == nil && !isFinishing {
            isDispatchingRemoval = true
            _ = handle("removed")
            isDispatchingRemoval = false
        }
        loomView?.runtime.cancelScheduledActions()
        LoomScreenOverlayHooks.didDisappear?(self)
        afterDisappear?()
        let close = onClose
        onClose = nil
        close?()
        loomView?.runtime.cancelPendingAwaits()
    }

    open override var canBecomeResponder: Bool { hostModal == nil }

    open override var responderPriority: HandlerPriority {
        switch document.meta["priority"]?.asString ?? "" {
        case "medium": return .medium
        case "high": return .high
        case "modal": return .modal
        case "supreme": return .supreme
        default: return super.responderPriority
        }
    }

    private var focusesOnOpen: Bool { document.meta["autoFocus"]?.isTruthy ?? true }

    open override func becomeFirstResponder() -> Bool? {
        if focusesOnOpen, loomView?.hasTextInput == true || hostedTextInputResponder?() != nil { return true }
        if isPopoverScreen { return nil }
        return super.becomeFirstResponder()
    }

    public var isPopoverScreen = false
    public var popoverAutoclose = true
    public var popoverBackgroundToken: String?

    open override var isAutoclosePopover: Bool { popoverAutoclose }

    open override var popoverBackgroundColor: NSColor {
        if let slot = meta["popoverBackgroundState"]?.asString, (loomView?.runtime.value(of: slot) ?? pending[slot])?.asString == "clear" {
            return .clear
        }
        guard isPopoverScreen else { return super.popoverBackgroundColor }
        guard let token = popoverBackgroundToken else { return .clear }
        return NSColor(cgColor: environment.context.theme.color(nil, default: token)) ?? .clear
    }

    open override func firstResponder() -> NSResponder? {
        if searchShown, let input = searchBand?.searchView.input {
            if window?.firstResponder === input { return input }
            if !(ownsResponder(window?.firstResponder) && window?.firstResponder is NSTextView), !Self.isVerticalArrowEvent { return input }
        }
        if let target = typeFocusResponder() { return target }
        guard let loomView = loomView, let first = hostedTextInputResponder?() ?? loomView.firstTextInputResponder() else { return super.firstResponder() }
        if let current = window?.firstResponder as? NSView, current !== loomView, current.isDescendant(of: loomView) {
            return current
        }
        return focusesOnOpen ? first : super.firstResponder()
    }

    private func typeFocusResponder() -> NSResponder? {
        guard let id = document.meta["typeFocus"]?.asString, let loomView, let target = loomView.textInputResponder(id: id) else { return nil }
        let current = window?.firstResponder
        if let editor = current as? NSTextView, editor.isEditable, ownsResponder(editor) { return editor }
        return Self.isVerticalArrowEvent && ownsResponder(current) ? current : target
    }

    private func ownsResponder(_ responder: NSResponder?) -> Bool {
        guard let responder = responder as? NSView, isLoaded() else { return false }
        return responder.isDescendant(of: view)
    }

    private static var isVerticalArrowEvent: Bool {
        guard let event = NSApp.currentEvent, event.type == .keyDown else { return false }
        return event.keyCode == 126 || event.keyCode == 125
    }

    private func syncPublishedRuntime(_ runtime: LoomRuntime?) {
        LoomScreenController.runtimeLock.lock()
        publishedRuntime = runtime
        LoomScreenController.runtimeLock.unlock()
    }

    public func set(_ name: String, _ value: Value) {
        if Thread.isMainThread {
            if let view = loomView { view.runtime.set(name, value) } else { pending[name] = value }
            return
        }
        LoomScreenController.runtimeLock.lock()
        let runtime = publishedRuntime
        LoomScreenController.runtimeLock.unlock()
        if let runtime {
            runtime.publish(name, value)
        } else {
            DispatchQueue.main.async { [weak self] in self?.set(name, value) }
        }
    }

    public func localize(_ key: String) -> String { environment.context.localize(key) }

    public var libraries: LoomLibraries? {
        didSet { loomView?.install(libraries: viewContext(environment.context).libraries) }
    }

    public static var storeLibraries: ((LoomScreenController) -> LoomLibraries?)?

    private func viewContext(_ base: LoomUIContext) -> LoomUIContext {
        let store = document.functions.contains { $0.hasPrefix("store.") } ? LoomScreenController.storeLibraries?(self) : nil
        var context = base
        if let libraries { context.libraries = context.libraries.merged(with: libraries) }
        if let store { context.libraries = context.libraries.merged(with: store) }
        if origin.isUserChange, environment.resolver.refusesSensitive { context.libraries = context.libraries.refusingSensitive() }
        return context
    }

    @discardableResult
    public func handle(_ name: String, _ arguments: [Value] = [], directInput: Bool = false) -> Bool {
        loomView?.handle(name, arguments, directInput: directInput) ?? false
    }

    open override func updateLocalizationAndTheme(theme: PresentationTheme) {
        let language = ObjectIdentifier(appAppearance.language)
        let applied = (theme: ObjectIdentifier(theme), language: language)
        if let last = appliedThemeAndLanguage, last == applied, loomView != nil { return }
        let languageChanged = appliedThemeAndLanguage.map { $0.language != language } ?? true
        appliedThemeAndLanguage = applied
        super.updateLocalizationAndTheme(theme: theme)
        if hasClearBackground {
            self.backgroundColor = .clear
        }
        if languageChanged {
            loomView?.update(context: viewContext(environment.refresh()))
        } else {
            loomView?.update(theme: environment.refreshTheme())
        }
        setCenterTitle(defaultBarTitle)
        doneStateTitle = nil
        applyDoneState()
        updateChromeTheme()
    }
}

extension LoomScreenController: NavigationBackBehavior {
    public var commandBackKeyPassThrough: Bool { meta["commandBackKeyPassThrough"]?.isTruthy == true }
    public var swipeBackUsesDistanceThreshold: Bool { meta["swipeBackUsesDistanceThreshold"]?.isTruthy == true }
    public var committedSwipeBackBypassesBackHandler: Bool { meta["committedSwipeBackBypassesBackHandler"]?.isTruthy == true }
}

public extension PageScrollable {
    func observePageScroll(_ observer: @escaping () -> Void) -> (() -> Void)? {
        if let screen = self as? LoomScreenController {
            return screen.observeLayerPageScroll(observer)
        }
        guard let clip = pageClipView else { return nil }
        let token = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in observer() }
        return { NotificationCenter.default.removeObserver(token) }
    }

    func notifyPageScrolled() {
        if let clip = pageClipView {
            NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: clip)
        } else if let screen = self as? LoomScreenController {
            screen.firePageScrollObservers()
        }
    }
}

extension LoomScreenController: PageScrollable {
    private var pageScrollElement: Element? { loomView?.firstScroll() }

    public var pageClipView: NSClipView? { nil }

    public var pageOffset: NSPoint {
        guard let scroll = pageScrollElement else { return .zero }
        return NSPoint(x: 0, y: scroll.scrollOffset.y - scroll.contentInsetTop)
    }

    public var pageTargetOffset: NSPoint { pageOffset }

    public var pageInsets: NSEdgeInsets {
        get {
            guard let scroll = pageScrollElement else { return embeddedInsets ?? NSEdgeInsets() }
            return NSEdgeInsets(top: scroll.contentInsetTop, left: 0, bottom: scroll.contentInsetBottom, right: 0)
        }
        set {
            embeddedInsets = newValue
            applyInsets()
            loomView?.updateNow()
        }
    }

    public var pageElasticity: NSScrollView.Elasticity {
        get { scrollElasticity }
        set { scrollElasticity = newValue }
    }

    public func pageScrollWheel(with event: NSEvent) {
        guard !pageWheeling else { return }
        pageWheeling = true
        if let view = loomView, let scroll = pageScrollElement {
            view.scrollWheel(with: event, scrolling: scroll)
        } else {
            loomView?.scrollWheel(with: event)
        }
        pageWheeling = false
    }

    public func pageScroll(toY y: CGFloat) {
        if let view = loomView, let scroll = pageScrollElement {
            view.scroll(scroll, toOffset: y + scroll.contentInsetTop, animated: false)
        }
    }

    public func pageScrollToTop(animated: Bool, completion: @escaping (Bool) -> Void) {
        guard let view = loomView, let scroll = pageScrollElement, scroll.scrollOffset.y != 0 else {
            completion(true)
            return
        }
        view.scroll(scroll, toOffset: 0, animated: animated)
        if animated {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { completion(true) }
        } else {
            completion(true)
        }
    }

    public func pageReload() {
        loomView?.updateNow()
    }
}
