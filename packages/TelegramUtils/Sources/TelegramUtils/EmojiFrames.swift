import Colors
import Foundation
import FoundationUtils
import LoomApp
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaResources
import TelegramTheme

public enum EmojiFramePlayback: Hashable, Sendable {
    case loop, loopRange(ClosedRange<Int32>), once, onceEnd, toEnd(from: Int32), toStart(from: Int32)
    case framesCount(Int32), onceToFrame(Int32), playCount(Int32), still

    public func mode(still: Bool = false) -> String {
        if still { return "still" }
        switch self {
        case .loop: return "loop"
        case let .loopRange(r): return "loop:from=\(r.lowerBound):to=\(r.upperBound)"
        case .once, .toStart: return "once:end=first"
        case .onceEnd: return "once:end=last"
        case let .toEnd(f): return "once:from=\(f):end=last"
        case let .onceToFrame(f): return "once:to=\(f):end=last"
        case let .framesCount(n): return n > 1 ? "once:to=\(n - 1):end=last" : "still"
        case let .playCount(n): return n > 0 ? "once:count=\(n):end=first" : "still"
        case .still: return "still"
        }
    }
}

public struct EmojiFrameEntry {
    public let fileId: Int64
    public let file: TelegramMediaFile?
    public let textColor, explicitColor: PlatformColor?
    public let mode: String

    public init(fileId: Int64, file: TelegramMediaFile? = nil, textColor: PlatformColor? = nil,
                explicitColor: PlatformColor? = nil, mode: String = "loop") {
        (self.fileId, self.file, self.textColor, self.explicitColor, self.mode) = (fileId, file, textColor, explicitColor, mode)
    }

    public init(file: TelegramMediaFile, textColor: PlatformColor? = nil, explicitColor: PlatformColor? = nil, mode: String = "loop") {
        self.init(fileId: file.fileId.id, file: file, textColor: textColor, explicitColor: explicitColor, mode: mode)
    }
}

public struct EmojiFrameRegistration {
    public let registration: FrameSourceRegistration
    public let kind: FrameSourceKind
    public let tintable, placeholder: Bool
    public let tint: PlatformColor?
    public var key: String { registration.key }

    public func source(mode: String) -> String { "frames:\(key):\(mode)" }
    public func source(_ playback: EmojiFramePlayback, still: Bool = false) -> String {
        source(mode: playback.mode(still: still || kind == .stillImage))
    }
    public var themedKey: String { theme.contentFilter.marking(key) }
    public func themedSource(_ playback: EmojiFramePlayback) -> String { "frames:\(themedKey):\(playback.mode(still: kind == .stillImage))" }
    public func cancel() { registration.cancel() }
}

public final class EmojiFirstFrameRequest: FrameSourceSink {
    private static let nextId = Atomic<UInt64>(value: 1 << 62)
    private let lock = NSLock()
    private let provider: FrameSourceProviding
    private let key: String
    private let requestId: UInt64
    private let width, height: Int32
    private var completion: ((LoomPixelImage?) -> Void)?

    fileprivate init(provider: FrameSourceProviding, key: String, width: Int32, height: Int32, completion: @escaping (LoomPixelImage?) -> Void) {
        (self.provider, self.key, self.width, self.height, self.completion) = (provider, key, width, height, completion)
        requestId = Self.nextId.modify { $0 &+ 1 }
    }

    deinit { cancel() }

    fileprivate func start() {
        provider.attach(self)
        provider.open(key)
        guard lock.withLock({ completion != nil }) else { return }
        provider.frames(requestId, key: key, first: 0, count: 1, step: 1, width: width, height: height, cache: true)
    }

    public func cancel() { _ = finish() }

    public func opened(_ key: String, info: FrameSourceInfo) {}

    public func openFailed(_ key: String, reason: FrameSourceFailure) {
        guard key == self.key else { return }
        deliver(nil)
    }

    public func frames(_ request: UInt64, pixels: FrameSourcePixels) {
        guard request == requestId else { return }
        let width = Int(self.width), height = Int(self.height)
        let (needed, overflow) = pixels.rowBytes.multipliedReportingOverflow(by: height)
        guard !overflow, pixels.rowBytes >= width * 4, pixels.rowBytes % 4 == 0, pixels.bytes.count == needed else { return deliver(nil) }
        deliver(LoomBitmap.image(Array(pixels.bytes), width: width, height: height, bytesPerRow: pixels.rowBytes, space: LoomRasterSpace.sRGB))
    }

    public func framesFailed(_ request: UInt64, reason: FrameSourceFailure) {
        guard request == requestId else { return }
        deliver(nil)
    }

    private func deliver(_ image: LoomPixelImage?) { finish()?(image) }

    private func finish() -> ((LoomPixelImage?) -> Void)? {
        let callback = lock.withLock {
            defer { completion = nil }
            return completion
        }
        guard let callback else { return nil }
        provider.detach(self)
        provider.close(key)
        return callback
    }
}

public enum EmojiFrames {
    public static func firstFrame(key: String, width: Int32, height: Int32, source: FrameSourceProviding? = nil,
                                  completion: @escaping (LoomPixelImage?) -> Void) -> EmojiFirstFrameRequest? {
        guard !key.isEmpty, width > 0, height > 0, let provider = source ?? FrameSource.shared else { return nil }
        let request = EmojiFirstFrameRequest(provider: provider, key: key, width: width, height: height, completion: completion)
        request.start()
        return request
    }

    public static func firstFrame(key: String, size: CGSize, scale: CGFloat = System.backingScale, source: FrameSourceProviding? = nil,
                                  completion: @escaping (LoomPixelImage?) -> Void) -> EmojiFirstFrameRequest? {
        let factor = max(1, scale)
        guard size.width > 0, size.height > 0 else { return nil }
        return firstFrame(key: key, width: Int32(max(1, (size.width * factor).rounded())),
                          height: Int32(max(1, (size.height * factor).rounded())), source: source, completion: completion)
    }

    public static func contentId(for fileId: Int64) -> String { "emoji/\(fileId)" }

    public static func isTintable(_ file: TelegramMediaFile) -> Bool {
        file.paintToText || file.isCustomTemplateEmoji || isDefaultStatusesPackId(file.emojiReference)
    }

    public static func tintColor(for file: TelegramMediaFile?, textColor: PlatformColor?,
                                 explicit: PlatformColor? = nil, defaultStatusColor: PlatformColor? = nil) -> PlatformColor? {
        if let explicit { return explicit }
        guard let file else { return textColor }
        if isDefaultStatusesPackId(file.emojiReference) { return defaultStatusColor ?? theme.colors.accent }
        return file.paintToText || file.isCustomTemplateEmoji ? textColor : nil
    }

    public static func kind(for file: TelegramMediaFile?) -> FrameSourceKind {
        guard let file else { return .auto }
        return file.isAnimatedSticker ? .lottie : (file.isVideoSticker ? .videoWebm : .stillImage)
    }

    public static func descriptor(fileId: Int64, file: TelegramMediaFile? = nil, tintable: Bool? = nil) -> FrameSourceDescriptor {
        FrameSourceDescriptor(kind: kind(for: file), contentId: contentId(for: fileId), tintable: tintable ?? file.map(isTintable) ?? false)
    }

    public static func fitRect(dimensions: CGSize?, in rect: CGRect) -> CGRect {
        let target: CGSize = if let dims = dimensions, dims.width > 0, dims.height > 0 {
            dims.aspectFitted(rect.size)
        } else {
            CGSize(width: min(rect.width, rect.height), height: min(rect.width, rect.height))
        }
        return CGRect(x: rect.midX - target.width / 2, y: rect.midY - target.height / 2, width: target.width, height: target.height)
    }

    public static func fitRect(for file: TelegramMediaFile?, in rect: CGRect) -> CGRect {
        fitRect(dimensions: file?.dimensions?.size, in: rect)
    }

    public static func register(fileId: Int64? = nil, file: TelegramMediaFile? = nil, engine: TelegramEngine?,
                                textColor: PlatformColor? = nil, explicitColor: PlatformColor? = nil,
                                defaultStatusColor: PlatformColor? = nil, source: FrameSourceProviding? = nil,
                                packFile: Signal<TelegramMediaFile?, NoError>? = nil) -> EmojiFrameRegistration? {
        guard let id = fileId ?? file?.fileId.id, let provider = source ?? FrameSource.shared else { return nil }
        let forcedTint = explicitColor != nil
        let tintable = forcedTint || (file.map(isTintable) ?? false)
        let descriptor = descriptor(fileId: id, file: file, tintable: tintable)
        let frames = resolved(descriptor, fileId: id, file: file, forcedTint: forcedTint, engine: { engine }, packFile: packFile)
        guard let token = provider.register(frames), !token.key.isEmpty, token.key.utf8.count <= 4096, !token.key.contains(":") else { return nil }
        let tint = tintColor(for: file, textColor: textColor, explicit: explicitColor, defaultStatusColor: defaultStatusColor)
        return EmojiFrameRegistration(registration: token, kind: descriptor.kind, tintable: tintable, placeholder: file == nil, tint: tint)
    }

    public static func register(fileId: Int64? = nil, file: TelegramMediaFile? = nil, context: any AccountContextProtocol,
                                textColor: PlatformColor? = nil, explicitColor: PlatformColor? = nil,
                                defaultStatusColor: PlatformColor? = nil, source: FrameSourceProviding? = nil,
                                packFile: Signal<TelegramMediaFile?, NoError>? = nil) -> EmojiFrameRegistration? {
        register(fileId: fileId, file: file, engine: context.engine, textColor: textColor, explicitColor: explicitColor,
                 defaultStatusColor: defaultStatusColor, source: source, packFile: packFile)
    }

    public static func registerEffect(of file: TelegramMediaFile, engine: TelegramEngine?, source: FrameSourceProviding? = nil) -> FrameSourceRegistration? {
        guard let effect = file.premiumEffect, let provider = source ?? FrameSource.shared else { return nil }
        let descriptor = FrameSourceDescriptor(contentId: "sticker-effect/\(file.fileId.id)")
        let frames = resolved(descriptor, fileId: file.fileId.id, file: file, resource: effect.resource, engine: { engine })
        guard let token = provider.register(frames), !token.key.isEmpty, token.key.utf8.count <= 4096, !token.key.contains(":") else { return nil }
        return token
    }

    public static func extractFrames(from layout: LoomHostTextLayout, context: (any AccountContextProtocol)?,
                                     registrations: inout [FrameSourceRegistration], seen: inout [FrameSourceDescriptor: FrameSourceRegistration],
                                     still override: Bool? = nil, source: FrameSourceProviding? = nil,
                                     lookup: (String) -> EmojiFrameEntry?) -> (layout: LoomHostTextLayout, emojis: [Value]) {
        let still = override ?? ((context?.isLite(.emoji) ?? false) || Platform.current.accessibility.reduceMotion)
        return extractFrames(from: layout, engine: context?.engine, registrations: &registrations, seen: &seen,
                             still: still, source: source, lookup: lookup)
    }

    public static func extractFrames(from layout: LoomHostTextLayout, engine: TelegramEngine?,
                                     registrations: inout [FrameSourceRegistration], seen: inout [FrameSourceDescriptor: FrameSourceRegistration],
                                     still: Bool = false, source: FrameSourceProviding? = nil,
                                     lookup: (String) -> EmojiFrameEntry?) -> (layout: LoomHostTextLayout, emojis: [Value]) {
        guard !layout.emojis.isEmpty, let provider = source ?? FrameSource.shared else { return (layout, []) }
        var remaining: [(range: NSRange, id: String, rect: CGRect)] = []
        var placed: [Value] = []
        for item in layout.emojis {
            guard let entry = lookup(item.id) else {
                remaining.append(item)
                continue
            }
            if layout.spoilers.contains(where: { $0.rect.intersects(CGRect(x: item.rect.midX, y: item.rect.midY, width: 1, height: 1)) }) {
                continue
            }
            let forcedTint = entry.explicitColor != nil
            let tintable = forcedTint || (entry.file.map(isTintable) ?? false)
            let descriptor = descriptor(fileId: entry.fileId, file: entry.file, tintable: tintable)
            let token: FrameSourceRegistration
            if let existing = seen[descriptor] {
                token = existing
            } else if let created = provider.register(resolved(descriptor, fileId: entry.fileId, file: entry.file, forcedTint: forcedTint,
                                                               engine: { engine })),
                      !created.key.isEmpty, created.key.utf8.count <= 4096, !created.key.contains(":") {
                seen[descriptor] = created
                registrations.append(created)
                token = created
            } else {
                remaining.append(item)
                continue
            }
            let rect = fitRect(for: entry.file, in: item.rect)
            let mode = still || descriptor.kind == .stillImage ? "still" : entry.mode
            let tint = tintColor(for: entry.file, textColor: entry.textColor, explicit: entry.explicitColor)
            var fields: [String: Value] = [
                "k": .string(token.key), "m": .string(mode),
                "x": .double(rect.minX), "y": .double(rect.minY), "w": .double(rect.width), "h": .double(rect.height),
            ]
            if let hex = tint?.loomSRGBHex(uppercase: false) { fields["c"] = .string(hex) }
            if entry.file == nil { fields["p"] = .bool(true) }
            placed.append(.record(fields))
        }
        return (remaining.count == layout.emojis.count ? layout : layout.withEmojis(remaining), placed)
    }

    public final class Files {
        private final class Batch {
            let request = MetaDisposable()
            var ids: [Int64] = []
            var waiting = 0

            deinit { request.dispose() }
        }

        private final class Entry {
            enum State { case queued, loading(Batch), loaded(TelegramMediaFile), missing(retryAt: TimeInterval) }
            var state: State = .queued
            let subscribers = Bag<(TelegramMediaFile?) -> Void>()
        }

        private let lock = NSLock()
        fileprivate weak var account: Account?
        private let resolveBatch: ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>
        private let now: () -> TimeInterval
        private let scheduleFlush: (@escaping () -> Void) -> Void
        private let unusedLimit: Int
        private var entries: [Int64: Entry] = [:], pending: [Int64] = []
        private var unused: [Int64: Int] = [:], unusedQueue: [(key: Int64, order: Int)] = []
        private var unusedHead = 0, unusedOrder = 0

        public init(unusedLimit: Int = 2048,
                    now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                    scheduleFlush: @escaping (@escaping () -> Void) -> Void = { Queue.mainQueue().justDispatch($0) },
                    resolveBatch: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>) {
            (self.unusedLimit, self.now, self.scheduleFlush, self.resolveBatch) = (unusedLimit, now, scheduleFlush, resolveBatch)
        }

        public func cached(fileId: Int64) -> TelegramMediaFile? {
            lock.withLock {
                guard case let .loaded(file)? = entries[fileId]?.state else { return nil }
                return file
            }
        }

        public func remember(_ file: TelegramMediaFile) {
            guard file.isCustomEmoji, file.fileId.namespace == Namespaces.Media.CloudFile else { return }
            let id = file.fileId.id
            lock.lock()
            let entry = entries[id] ?? Entry()
            if case .loaded = entry.state { lock.unlock(); return }
            let cancel = entry.subscribers.isEmpty ? nil : leaveBatchLocked(entry)
            entry.state = .loaded(file)
            entries[id] = entry
            if entry.subscribers.isEmpty { markUnusedLocked(id) }
            let notify = entry.subscribers.copyItems()
            lock.unlock()
            cancel?.request.dispose()
            notify.forEach { $0(file) }
        }

        public func load(fileIds: [Int64]) -> Signal<[Int64: TelegramMediaFile], NoError> {
            combineLatest(fileIds.map { load(fileId: $0) |> take(1) }) |> map { files in
                files.reduce(into: [:]) { result, file in if let file { result[file.fileId.id] = file } }
            }
        }

        public func load(fileId: Int64) -> Signal<TelegramMediaFile?, NoError> {
            Signal { [weak self] subscriber in
                guard let self else { subscriber.putCompletion(); return EmptyDisposable }
                self.lock.lock()
                let entry = self.entries[fileId] ?? Entry()
                self.unused.removeValue(forKey: fileId)
                let first = entry.subscribers.isEmpty
                let token = entry.subscribers.add { subscriber.putNext($0) }
                switch entry.state {
                case let .loaded(file):
                    self.lock.unlock()
                    subscriber.putNext(file)
                case let .missing(retryAt) where self.now() < retryAt:
                    self.lock.unlock()
                    subscriber.putNext(nil)
                case let .loading(batch):
                    if first { batch.waiting += 1 }
                    self.lock.unlock()
                case .queued where !first:
                    self.lock.unlock()
                case .queued, .missing:
                    entry.state = .queued
                    self.entries[fileId] = entry
                    self.pending.append(fileId)
                    let schedule = self.pending.count == 1
                    self.lock.unlock()
                    if schedule { self.scheduleFlush { [weak self] in self?.flush() } }
                }
                return ActionDisposable { [weak self] in
                    guard let self else { return }
                    let cancel = self.lock.withLock { () -> Batch? in
                        entry.subscribers.remove(token)
                        guard entry.subscribers.isEmpty else { return nil }
                        switch entry.state {
                        case .loaded, .missing: self.markUnusedLocked(fileId)
                        case .queued: self.entries.removeValue(forKey: fileId)
                        case .loading: return self.leaveBatchLocked(entry)
                        }
                        return nil
                    }
                    cancel?.request.dispose()
                }
            }
        }

        private func leaveBatchLocked(_ entry: Entry) -> Batch? {
            guard case let .loading(batch) = entry.state else { return nil }
            batch.waiting -= 1
            guard batch.waiting == 0 else { return nil }
            for id in batch.ids {
                if case let .loading(current)? = entries[id]?.state, current === batch { entries[id] = nil }
            }
            return batch
        }

        private func markUnusedLocked(_ key: Int64) {
            guard unusedLimit > 0 else {
                if entries[key]?.subscribers.isEmpty == true { entries.removeValue(forKey: key) }
                return
            }
            unusedOrder += 1; unused[key] = unusedOrder; unusedQueue.append((key, unusedOrder))
            while unused.count > unusedLimit, unusedHead < unusedQueue.count {
                let oldest = unusedQueue[unusedHead]; unusedHead += 1
                guard unused[oldest.key] == oldest.order else { continue }
                unused.removeValue(forKey: oldest.key)
                if entries[oldest.key]?.subscribers.isEmpty == true { entries.removeValue(forKey: oldest.key) }
            }
            if unusedQueue.count - unusedHead > unused.count * 2 + 1024 {
                unusedQueue = unusedQueue[unusedHead...].filter { unused[$0.key] == $0.order }; unusedHead = 0
            } else if unusedHead > 1024, unusedHead * 2 > unusedQueue.count {
                unusedQueue.removeFirst(unusedHead); unusedHead = 0
            }
        }

        private func flush() {
            let batch = Batch()
            lock.withLock {
                for id in pending {
                    guard let entry = entries[id], case .queued = entry.state else { continue }
                    entry.state = .loading(batch)
                    batch.ids.append(id)
                }
                pending.removeAll(keepingCapacity: true)
                batch.waiting = batch.ids.count
            }
            guard !batch.ids.isEmpty else { return }
            let result = resolveBatch(batch.ids)
            batch.request.set((result |> then(.single([:])) |> take(1)).start(next: { [weak self, weak batch] files in
                guard let self, let batch else { return }
                let retryAt = self.now() + 30
                self.lock.lock()
                let deliveries = batch.ids.compactMap { id -> ([(TelegramMediaFile?) -> Void], TelegramMediaFile?)? in
                    guard let entry = self.entries[id], case let .loading(current) = entry.state, current === batch else { return nil }
                    let file = files[id]
                    entry.state = file.map(Entry.State.loaded) ?? .missing(retryAt: retryAt)
                    if entry.subscribers.isEmpty { self.markUnusedLocked(id); return nil }
                    return (entry.subscribers.copyItems(), file)
                }
                self.lock.unlock()
                for (targets, file) in deliveries { targets.forEach { $0(file) } }
            }))
        }

        public static func shared(for engine: TelegramEngine) -> Files { EmojiFrames.files(for: engine) }
    }

    public static var resolveFiles: (Account, [Int64]) -> Signal<[Int64: TelegramMediaFile], NoError> = { _, _ in .single([:]) }
    private static let filesLock = NSLock()
    private static var accountFiles: [ObjectIdentifier: Files] = [:]

    public static func files(for engine: TelegramEngine) -> Files {
        let account = engine.account, key = ObjectIdentifier(account)
        return filesLock.withLock {
            if let existing = accountFiles[key], existing.account === account { return existing }
            accountFiles = accountFiles.filter { $0.value.account != nil }
            let created = Files { [weak account] ids in
                account.map { resolveFiles($0, ids) } ?? .single([:])
            }
            created.account = account
            accountFiles[key] = created
            return created
        }
    }

    public static func file(id: Int64, engine: TelegramEngine) -> Signal<TelegramMediaFile?, NoError> { files(for: engine).load(fileId: id) }
    public static func file(id: Int64, context: any AccountContextProtocol) -> Signal<TelegramMediaFile?, NoError> { files(for: context.engine).load(fileId: id) }
    public static func clearFiles(for account: Account) { filesLock.withLock { _ = accountFiles.removeValue(forKey: ObjectIdentifier(account)) } }
    public static func setFiles(_ files: Files, for account: Account) { filesLock.withLock { files.account = account; accountFiles[ObjectIdentifier(account)] = files } }

    public static func resolved(_ descriptor: FrameSourceDescriptor, fileId: Int64, file: TelegramMediaFile? = nil,
                                resource: TelegramMediaResource? = nil,
                                forcedTint: Bool = false, engine: @escaping () -> TelegramEngine?,
                                packFile: Signal<TelegramMediaFile?, NoError>? = nil) -> FrameSourceResolved {
        if let file, let active = engine() { files(for: active).remember(file) }
        let known = file.map { ($0.immediateThumbnailData, $0.dimensions?.size ?? .zero) }
        let pending = file == nil ? Promise<(Data?, CGSize)>() : nil
        return FrameSourceResolved(descriptor: descriptor, outline: { reply in
            guard resource == nil else { return nil }
            if let known { reply(known.0, known.1); return nil }
            if let active = engine(), let cached = files(for: active).cached(fileId: fileId) {
                reply(cached.immediateThumbnailData, cached.dimensions?.size ?? .zero)
                return nil
            }
            guard let pending else { return nil }
            return (pending.get() |> take(1) |> deliverOnMainQueue).start(next: { reply($0.0, $0.1) }).dispose
        }) { deliver in
            guard let engine = engine() else { deliver(nil); return nil }
            let store = files(for: engine)
            let cached = file ?? store.cached(fileId: fileId)
            return loadResolved(file: cached, pending: pending, resolve: {
                guard let packFile else { return store.load(fileId: fileId) }
                return packFile |> map { file in
                    if let file { store.remember(file) }
                    return file
                }
            }, fetch: { file, group -> Signal<EngineMediaResource.ResourceData, NoError> in
                let resource = resource ?? file.resource
                if let bundle = resource as? LocalBundleResource {
                    return LocalBundleResources.data(name: bundle.name, ext: bundle.ext) |> map { EngineMediaResource.ResourceData($0) } |> runOn(.concurrentDefaultQueue()) |> filter(\.isComplete)
                }
                let reference = file.packFileReference
                group.add(engine.resources.fetch(reference: reference.stickerResourceReference(resource),
                                                 userLocation: reference.userLocation, userContentType: reference.userContentType).start())
                return engine.resources.data(resource: EngineMediaResource(resource)) |> filter(\.isComplete)
            },
            decode: { file, data in
                let kind = resource == nil ? kind(for: file) : descriptor.kind
                let path = kind == .videoWebm && !data.storagePath.isEmpty ? data.storagePath : nil
                return data.read().map { FrameSourceLoaded(data: $0, tintable: forcedTint || (resource == nil && isTintable(file)), kind: kind, path: path) }
            },
            deliver: deliver)
        }
    }

    static func loadResolved<T>(
        file: TelegramMediaFile? = nil,
        pending: Promise<(Data?, CGSize)>? = nil,
        resolve: () -> Signal<TelegramMediaFile?, NoError>,
        fetch: @escaping (TelegramMediaFile, DisposableSet) -> Signal<T, NoError>,
        decode: @escaping (TelegramMediaFile, T) -> FrameSourceLoaded?,
        deliver: @escaping (FrameSourceLoaded?) -> Void
    ) -> () -> Void {
        let finished = Atomic(value: false)
        func reply(_ loaded: FrameSourceLoaded?) {
            if !finished.swap(true) { deliver(loaded) }
        }
        let group = DisposableSet()
        func startFetch(_ resolved: TelegramMediaFile) {
            pending?.set(.single((resolved.immediateThumbnailData, resolved.dimensions?.size ?? .zero)))
            group.add((fetch(resolved, group) |> take(1) |> mapToSignal { data -> Signal<FrameSourceLoaded?, NoError> in
                deferred { .single(decode(resolved, data)) } |> runOn(.concurrentDefaultQueue())
            }).start(next: reply, completed: { reply(nil) }))
        }
        if let file {
            startFetch(file)
        } else {
            group.add((resolve() |> then(.single(nil)) |> take(1)).start(next: { resolved in
                if let resolved { startFetch(resolved) } else { reply(nil) }
            }))
        }
        return {
            _ = finished.swap(true)
            group.dispose()
        }
    }
}
