import Foundation
import PlatformServices
import TelegramRust

public final class LottieFrameSource: FrameSourceProviding {
    private enum SlotKey: Hashable {
        case resolve(String, UInt64)
        case load(String, UInt64)
        case open(String, UInt64)
        case render(UInt64)
        case retry(String, UInt64)
        case idle(String)
    }

    private struct Input {
        let generation: UInt64
        var loader: FrameSourceResolved?
        var outline: FrameSourceOutline?
        var loaded: FrameSourceLoaded?
        var policyKey: Int?
    }

    private struct WeakSink {
        weak var value: FrameSourceSink?
    }

    private struct CacheSpec {
        let key: String
        let first: Int
        let count: Int
        let step: Int
        let width: UInt32
        let height: UInt32
    }

    private final class CancelSlot {
        var isCancelled = false
        var cancel: (() -> Void)?
    }

    private static let maximumStringBytes = 32 * 1024
    private let client: LottieIsolatedClient
    private let handle: UInt64
    private let lock = NSLock()
    private let loadQueue = DispatchQueue(label: "org.telegram.LottieFrameSource.load", qos: .userInitiated, attributes: .concurrent)
    private var nextToken: UInt64 = 0
    private var nextMediaHandle: Int64 = 1 << 40
    private var loaders: [String: [(UInt64, FrameSourceResolved)]] = [:]
    private var maximumOutputSizes: [String: Int] = [:]
    private var inputs: [String: Input] = [:]
    private var resolvers: [String: (String) -> FrameSourceResolved?] = [:]
    private var slots: [SlotKey: CancelSlot] = [:]
    private var requests: [UInt64: (key: String, cache: CacheSpec?)] = [:]
    private var animations: [Int64: LottieIsolatedAnimation] = [:]
    private var mediaSessions: [Int64: FrameSourceMediaSession] = [:]
    private var freshlyOpened: Set<Int64> = []
    private var sinks: [WeakSink] = []
    package var idleParkDelay: TimeInterval = 2.0

    public convenience init(client: LottieIsolatedClient) {
        self.init(client: client, maxInFlight: IsolatedHelper.lottieRender.maximumConcurrentRequests)
    }

    package init(client: LottieIsolatedClient, maxInFlight: Int, cacheBytes: Int? = nil) {
        self.client = client
        let bytes = Array(IsolatedWriter.write {
            $0.put(UInt32(max(1, maxInFlight)))
            if let cacheBytes { $0.put(UInt32(max(0, cacheBytes))) }
        })
        handle = telegram_frame_source_open(0, bytes, bytes.count).object ?? 0
    }

    deinit { if handle != 0 { _ = loom_bridge_free(handle) } }
    public func detach(_ sink: FrameSourceSink) { lock.withLock { sinks.removeAll { $0.value == nil || $0.value === sink } } }
    public func open(_ key: String) { open(key, notifying: nil) }
    package func open(_ key: String, notifying sink: FrameSourceSink?) { send(2, attaching: sink) { $0.put(key) } }
    public func close(_ key: String) {
        cancelIdlePark(key)
        send(11) { $0.put(key) }
    }
    public func park(_ key: String) {
        cancelIdlePark(key)
        send(18) { $0.put(key) }
    }

    public func attach(_ sink: FrameSourceSink?) {
        lock.withLock {
            guard let sink else { return sinks.removeAll() }
            sinks.removeAll { $0.value == nil || $0.value === sink }
            sinks.append(WeakSink(value: sink))
        }
    }

    public func resolve(_ prefix: String, _ resolver: @escaping (String) -> FrameSourceResolved?) {
        guard !prefix.isEmpty, !prefix.contains(where: { ".:,[]=".contains($0) }) else { return }
        lock.withLock {
            if resolvers[prefix] == nil { resolvers[prefix] = resolver }
        }
    }

    package var pendingLoadCounts: (resolved: Int, bytes: Int) {
        lock.withLock { (inputs.values.compactMap(\.loader).count, inputs.values.compactMap(\.loaded).count) }
    }

    package func hasTerminalFailure(key: String) -> Bool {
        guard let policyKey = lock.withLock({ inputs[key]?.policyKey }) else { return false }
        return client.hasTerminalFailure(policyKey)
    }

    package func isPoisoned(key: String) -> Bool {
        guard let policyKey = lock.withLock({ inputs[key]?.policyKey }) else { return false }
        return client.isPoisoned(policyKey)
    }

    public func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
        register(FrameSourceResolved(descriptor: descriptor, load: load))
    }

    public func outline(_ key: String) -> FrameSourceOutline? { lock.withLock { inputs[key]?.outline ?? loaders[key]?.last?.1.outline } }

    public func register(_ source: FrameSourceResolved) -> FrameSourceRegistration? {
        register(source, maximumOutputSize: 8 * 1024 * 1024)
    }

    package func register(_ descriptor: FrameSourceDescriptor, maximumOutputSize: Int, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
        register(FrameSourceResolved(descriptor: descriptor, load: load), maximumOutputSize: maximumOutputSize)
    }

    private func register(_ source: FrameSourceResolved, maximumOutputSize: Int) -> FrameSourceRegistration? {
        guard maximumOutputSize > 0, maximumOutputSize <= LottieRenderLimits.maximumJSONSize else { return nil }
        let input = Self.encode(1) { Self.write(source.descriptor, to: &$0) }
        guard let (key, token) = lock.withLock({ () -> (String, UInt64)? in
            guard let reply = call(input), let key = IsolatedReader.read(Data(reply), { try $0.string(maximum: Self.maximumStringBytes) }) else { return nil }
            nextToken += 1
            loaders[key, default: []].append((nextToken, source))
            maximumOutputSizes[key] = maximumOutputSize
            return (key, nextToken)
        }) else { return nil }
        return FrameSourceRegistration(key: key) { [weak self] in self?.unregister(key, token: token) }
    }

    public func frames(_ request: UInt64, key: String, first: Int, count: Int, step stepBy: Int, width: Int32, height: Int32) {
        frames(request, key: key, first: first, count: count, step: stepBy, width: width, height: height, cache: false, lookup: false)
    }

    public func frames(_ request: UInt64, key: String, first: Int, count: Int, step stepBy: Int, width: Int32, height: Int32, cache: Bool) {
        frames(request, key: key, first: first, count: count, step: stepBy, width: width, height: height, cache: cache, lookup: true)
    }

    package func frames(_ request: UInt64, key: String, first: Int, count: Int, step stepBy: Int, width: Int32, height: Int32, cache: Bool, lookup: Bool) {
        guard first >= 0, count >= 0, stepBy >= 0, width >= 0, height >= 0 else { return notify { $0.framesFailed(request, reason: .invalidRequest) } }
        let spec = CacheSpec(key: key, first: first, count: count, step: stepBy, width: UInt32(width), height: UInt32(height))
        if cache, lookup, let cached = readCacheBatch(spec) { return notify { $0.frames(request, pixels: cached) } }
        cancelIdlePark(key)
        lock.withLock { requests[request] = (key, cache ? spec : nil) }
        send(cache ? 15 : 7) {
            $0.put(request)
            Self.putSpec(spec, to: &$0)
        }
    }

    package func readCachedFrame(key: String, frame: Int, width: Int32, height: Int32, into pixels: inout [UInt8]) -> Bool {
        guard handle != 0, frame >= 0, width > 0, height > 0 else { return false }
        let (frameBytes, overflow) = Int(width).multipliedReportingOverflow(by: 4 * Int(height))
        guard !overflow, frameBytes > 0, pixels.count >= frameBytes else { return false }
        let input = Self.specBytes(CacheSpec(key: key, first: frame, count: 1, step: 1, width: UInt32(width), height: UInt32(height)))
        return telegram_frame_source_cache_read(handle, input, input.count, &pixels, frameBytes) == TELEGRAM_RUST_DONE
    }

    private func readCacheBatch(_ spec: CacheSpec) -> FrameSourcePixels? {
        guard handle != 0, spec.count > 0, spec.width > 0, spec.height > 0 else { return nil }
        let (row, o1) = Int(spec.width).multipliedReportingOverflow(by: 4)
        let (frameBytes, o2) = row.multipliedReportingOverflow(by: Int(spec.height))
        let (total, o3) = frameBytes.multipliedReportingOverflow(by: spec.count)
        guard !o1, !o2, !o3, total > 0, total <= IsolatedFrame.maximumPayloadBytes - LottieRenderReply.timingBytes else { return nil }
        let input = Self.specBytes(spec)
        var out = [UInt8](repeating: 0, count: total + 1)
        guard telegram_frame_source_cache_read(handle, input, input.count, &out, out.count) == TELEGRAM_RUST_DONE else { return nil }
        return FrameSourcePixels(rowBytes: row, bytes: Data(out.dropLast()), isLast: out.last != 0)
    }

    private func storeCache(_ spec: CacheSpec, raw: Data, mirror: Bool) -> Data? {
        guard handle != 0 else { return nil }
        var input = Self.specBytes(spec, extraCapacity: 1 + raw.count)
        input.append(0)
        input.append(contentsOf: raw)
        if mirror {
            var out = [UInt8](repeating: 0, count: raw.count)
            return telegram_frame_source_cache_store(handle, input, input.count, &out, out.count) == TELEGRAM_RUST_DONE ? Data(out) : nil
        }
        var flag: [UInt8] = [0]
        return telegram_frame_source_cache_store(handle, input, input.count, &flag, 1) == TELEGRAM_RUST_DONE ? raw : nil
    }

    private func unregister(_ key: String, token: UInt64) {
        let input = Self.encode(12) { $0.put(key) }
        lock.withLock {
            loaders[key]?.removeAll { $0.0 == token }
            if loaders[key]?.isEmpty == true {
                loaders.removeValue(forKey: key)
                maximumOutputSizes.removeValue(forKey: key)
            }
            _ = call(input)
        }
    }

    private func call(_ bytes: [UInt8]) -> [UInt8]? { handle == 0 ? nil : telegram_frame_source_step(handle, bytes, bytes.count).bytes }

    private func notify(_ deliver: (FrameSourceSink) -> Void) {
        lock.withLock { () -> [FrameSourceSink] in
            sinks.removeAll { $0.value == nil }
            return sinks.compactMap(\.value)
        }.forEach(deliver)
    }

    private func send(_ op: UInt8, attaching sink: FrameSourceSink? = nil, pixels: (UInt64, Data)? = nil, onReopenMismatch: (() -> Void)? = nil, _ fill: (inout IsolatedWriter) -> Void) {
        let input = Self.encode(op, fill)
        lock.lock()
        if let sink { sinks.append(WeakSink(value: sink)) }
        guard let bytes = call(input) else {
            lock.unlock()
            return
        }
        var actions: [() -> Void] = []
        var replies: [() -> Void] = []
        var mismatched = false
        let maxStr = Self.maximumStringBytes
        let parsed = IsolatedReader.read(Data(bytes)) { r -> Bool in
            func str(_ r: inout IsolatedReader) throws -> String { try r.string(maximum: maxStr) }
            _ = try r.array(maximum: 4096) { r -> Int in
                switch try r.integer(UInt8.self) {
                case 1:
                    let (key, gen) = (try str(&r), try r.integer(UInt64.self))
                    if inputs[key]?.generation != gen { inputs[key] = Input(generation: gen) }
                    actions.append { self.startLoad(key, gen) }
                case 2:
                    cancelSlot(.load(try str(&r), try r.integer()), into: &actions)
                case 3:
                    let (key, gen, flags, fitz) = (try str(&r), try r.integer(UInt64.self), try r.integer(UInt8.self), try r.integer(Int32.self))
                    let rgb = [try r.double(), try r.double(), try r.double()]
                    let kind = FrameSourceKind(rawValue: try r.integer(UInt8.self)) ?? .lottie
                    let maxOutput = maximumOutputSizes[key] ?? 8 * 1024 * 1024
                    let options = LottieRenderOptions(fitzModifier: flags & 1 != 0 ? fitz : nil, color: flags & 2 != 0 ? rgb : nil, maximumOutputSize: maxOutput)
                    actions.append { self.startOpen(key, gen, kind, options) }
                case 4:
                    cancelSlot(.open(try str(&r), try r.integer()), into: &actions)
                case 5:
                    let (req, _, _, animID) = (try r.integer(UInt64.self), try str(&r), try r.integer(UInt64.self), try r.integer(Int64.self))
                    guard let batch = LottieFrameBatch(frame: try r.integer(), count: try r.integer(), step: try r.integer(),
                                                       width: try r.integer(), height: try r.integer(), bytesPerRow: try r.integer()) else {
                        throw IsolatedFailureCode.malformedInput
                    }
                    let colors = try r.array(maximum: LottieRenderLimits.maximumColors) { r -> LottieColorValue in
                        guard let color = LottieColorValue(keyPath: try r.string(maximum: LottieRenderLimits.maximumKeyPathLength),
                                                           red: try r.double(), green: try r.double(), blue: try r.double()) else {
                            throw IsolatedFailureCode.malformedInput
                        }
                        return color
                    }
                    actions.append { self.startRender(req, animID, batch, colors) }
                case 6:
                    let req: UInt64 = try r.integer()
                    cancelSlot(.render(req), into: &actions)
                    requests.removeValue(forKey: req)
                case 7:
                    let animID: Int64 = try r.integer()
                    actions.append { self.closeHandle(animID) }
                case 8:
                    let (key, gen, prefix, name) = (try str(&r), try r.integer(UInt64.self), try str(&r), try str(&r))
                    inputs[key] = Input(generation: gen)
                    actions.append { self.startResolve(key, gen, prefix, name) }
                case 9:
                    let key = try str(&r)
                    if let input = inputs.removeValue(forKey: key) {
                        cancelSlot(.resolve(key, input.generation), into: &actions)
                    }
                    cancelSlot(.idle(key), into: &actions)
                case 10:
                    let (key, since) = (try str(&r), try r.double())
                    if let k = inputs[key]?.policyKey { actions.append { self.client.recordCleanLoop(k, since: since) } }
                case 11:
                    let (key, gen, delayMs) = (try str(&r), try r.integer(UInt64.self), try r.integer(UInt32.self))
                    actions.append {
                        self.schedule(.retry(key, gen), after: Int(delayMs)) { $0.sendKeyGen(19, key, gen) }
                    }
                case 12:
                    let (key, gen) = (try str(&r), try r.integer(UInt64.self))
                    cancelSlot(.retry(key, gen), into: &actions)
                default: throw IsolatedFailureCode.malformedInput
                }
                return 0
            }
            _ = try r.array(maximum: 4097) { r -> Int in
                switch try r.integer(UInt8.self) {
                case 1:
                    let (key, w, h, hasFrames, frames, rate, tint) = (try str(&r), try r.integer(UInt32.self), try r.integer(UInt32.self),
                                                                      try r.bool(), try r.integer(UInt64.self), try r.integer(UInt32.self), try r.bool())
                    let info = FrameSourceInfo(width: Int32(w), height: Int32(h), frames: hasFrames ? Int(frames) : nil, rate: Int32(rate), tintable: tint)
                    replies.append { [sinks] in sinks.forEach { $0.value?.opened(key, info: info) } }
                case 2:
                    let (key, reason) = (try str(&r), try r.raw(FrameSourceFailure.self))
                    replies.append { [sinks] in sinks.forEach { $0.value?.openFailed(key, reason: reason) } }
                case 3:
                    let (req, row, mirror, w, h, count, last) = (try r.integer(UInt64.self), Int(try r.integer(UInt64.self)), try r.bool(),
                                                                 try r.integer(UInt32.self), try r.integer(UInt32.self), Int(try r.integer(UInt64.self)), try r.bool())
                    replies.append {
                        self.deliverFrames(req, row: row, mirror: mirror, width: w, height: h, count: count, isLast: last, pixels: pixels)
                    }
                case 4:
                    let (req, reason) = (try r.integer(UInt64.self), try r.raw(FrameSourceFailure.self))
                    if reason == .invalidReply { mismatched = true }
                    requests.removeValue(forKey: req)
                    replies.append { self.notify { $0.framesFailed(req, reason: reason) } }
                default: throw IsolatedFailureCode.malformedInput
                }
                return 0
            }
            return true
        }
        lock.unlock()
        guard parsed == true else { return }
        if mismatched { onReopenMismatch?() }
        actions.forEach { $0() }
        replies.forEach { $0() }
    }

    private func schedule(_ id: SlotKey, after milliseconds: Int, fire: @escaping (LottieFrameSource) -> Void) {
        let slot = CancelSlot()
        let work = DispatchWorkItem { [weak self, weak slot] in
            guard let self, let slot, self.lock.withLock({
                guard self.slots[id] === slot else { return false }
                self.slots.removeValue(forKey: id)
                return true
            }) else { return }
            fire(self)
        }
        slot.cancel = { work.cancel() }
        lock.withLock { slots.updateValue(slot, forKey: id) }?.cancel?()
        loadQueue.asyncAfter(deadline: .now() + .milliseconds(milliseconds), execute: work)
    }

    private func cancelIdlePark(_ key: String) {
        lock.withLock { slots.removeValue(forKey: .idle(key)) }?.cancel?()
    }

    private func deliverFrames(_ request: UInt64, row: Int, mirror: Bool, width: UInt32, height: UInt32, count: Int, isLast: Bool, pixels: (UInt64, Data)?) {
        let pending = lock.withLock { requests.removeValue(forKey: request) }
        guard let (reqID, raw) = pixels, reqID == request else {
            return notify { $0.framesFailed(request, reason: .invalidReply) }
        }
        let adjusted = pending?.cache.map { $0.count == count ? $0 : CacheSpec(key: $0.key, first: $0.first, count: count, step: $0.step, width: $0.width, height: $0.height) }
        let body = adjusted.map { storeCache($0, raw: raw, mirror: mirror) }
            ?? (mirror ? Self.mirror(raw, width: width, height: height, rowBytes: UInt32(row), count: UInt32(count)) : raw)
        guard let body else {
            return notify { $0.framesFailed(request, reason: .invalidReply) }
        }
        notify { $0.frames(request, pixels: FrameSourcePixels(rowBytes: row, bytes: body, isLast: isLast)) }
        if let key = pending?.key, idleParkDelay >= 0 {
            schedule(.idle(key), after: max(1, Int((idleParkDelay * 1000).rounded()))) { $0.send(20) { $0.put(key) } }
        }
    }

    private func beginSlot<T>(_ id: SlotKey, _ fetch: () -> T?) -> (CancelSlot, T)? {
        let slot = CancelSlot()
        return lock.withLock { () -> (CancelSlot, T)? in
            switch id {
            case let .resolve(key, gen), let .load(key, gen), let .open(key, gen):
                guard inputs[key]?.generation == gen else { return nil }
            default: break
            }
            guard let found = fetch() else { return nil }
            slots[id] = slot
            return (slot, found)
        }
    }

    private func sendKeyGen(_ op: UInt8, _ key: String, _ gen: UInt64, _ extra: ((inout IsolatedWriter) -> Void)? = nil) {
        send(op) {
            $0.put(key)
            $0.put(gen)
            extra?(&$0)
        }
    }

    private func sendFail(_ request: UInt64, _ reason: FrameSourceFailure, _ retryable: Bool, _ drop: Bool) {
        send(9) {
            $0.put(request)
            $0.put(reason.rawValue)
            $0.put(retryable)
            $0.put(drop)
        }
    }

    private func startResolve(_ key: String, _ gen: UInt64, _ prefix: String, _ name: String) {
        let id = SlotKey.resolve(key, gen)
        guard let (slot, resolver) = beginSlot(id, { resolvers[prefix] }) else {
            return sendKeyGen(14, key, gen) { $0.put(FrameSourceFailure.unknownKey.rawValue) }
        }
        loadQueue.async { [weak self] in
            guard let self, !self.lock.withLock({ slot.isCancelled }) else { return }
            let resolved = resolver(name)
            let isLive = self.lock.withLock { () -> Bool in
                guard self.slots.removeValue(forKey: id) != nil, !slot.isCancelled else { return false }
                if let resolved { self.inputs[key]?.loader = resolved }
                return true
            }
            guard isLive else { return }
            guard let resolved else {
                return self.sendKeyGen(14, key, gen) { $0.put(FrameSourceFailure.unknownKey.rawValue) }
            }
            self.sendKeyGen(13, key, gen) { Self.write(resolved.descriptor, to: &$0) }
        }
    }

    private func startLoad(_ key: String, _ gen: UInt64) {
        let id = SlotKey.load(key, gen)
        guard let (slot, loader) = beginSlot(id, {
            let source = inputs[key]?.loader ?? loaders[key]?.last?.1
            inputs[key]?.outline = source?.outline
            inputs[key]?.loader = nil
            return source
        }) else {
            return sendKeyGen(4, key, gen)
        }
        loadQueue.async { [weak self] in
            guard let self, !self.lock.withLock({ slot.isCancelled }) else { return }
            guard let cancel = loader.load({ [weak self] loaded in
                guard let self, self.lock.withLock({
                    guard self.slots[id] === slot, self.inputs[key]?.generation == gen else { return false }
                    self.slots.removeValue(forKey: id)
                    self.inputs[key]?.loaded = loaded
                    return true
                }) else { return }
                guard let loaded else { return self.sendKeyGen(4, key, gen) }
                func ready(_ kind: FrameSourceKind?) {
                    self.sendKeyGen(3, key, gen) {
                        $0.put(UInt64(loaded.data.count))
                        $0.put(UInt8(loaded.tintable.map { $0 ? 2 : 1 } ?? 0))
                        $0.put(UInt8(kind.map { $0.rawValue + 1 } ?? 0))
                    }
                }
                if loader.descriptor.kind == .auto, (loaded.kind ?? .auto) == .auto {
                    self.client.identify(loaded.data, completion: ready)
                } else { ready(loaded.kind) }
            }) else { return }
            self.attachCancel(slot, cancel)
        }
    }

    private func closeHandle(_ animID: Int64) {
        let found = lock.withLock { () -> (LottieIsolatedAnimation?, FrameSourceMediaSession?) in
            freshlyOpened.remove(animID)
            return (animations.removeValue(forKey: animID), mediaSessions.removeValue(forKey: animID))
        }
        if let anim = found.0 { client.close(anim) }
        found.1?.close()
    }

    private func startOpen(_ key: String, _ gen: UInt64, _ kind: FrameSourceKind, _ options: LottieRenderOptions) {
        func fail(_ reason: FrameSourceFailure, _ retryable: Bool) {
            sendKeyGen(6, key, gen) {
                $0.put(reason.rawValue)
                $0.put(retryable)
            }
        }
        let id = SlotKey.open(key, gen)
        if kind == .videoWebm || kind == .stillImage {
            guard let backend = FrameSourceMediaHooks.backend else { return fail(kind == .videoWebm ? .unsupportedVideo : .loadFailed, false) }
            guard let (slot, input) = beginSlot(id, { inputs[key]?.loaded }) else { return fail(.loadFailed, false) }
            if let cancel = backend.open(kind: kind, data: input.data, path: input.path, completion: { [weak self] result in
                guard let self else { return }
                self.lock.withLock { _ = self.slots.removeValue(forKey: id) }
                switch result {
                case let .success(session):
                    let info = session.info
                    guard let frames = Int32(exactly: info.frames ?? 0), info.frames == nil || (1 ... LottieRenderLimits.maximumFrameIndex).contains(frames) else {
                        session.close()
                        return fail(.invalidReply, false)
                    }
                    let handleID = self.lock.withLock {
                        self.nextMediaHandle += 1
                        self.mediaSessions[self.nextMediaHandle] = session
                        return self.nextMediaHandle
                    }
                    self.sendKeyGen(5, key, gen) {
                        $0.put(handleID)
                        for value in [info.width, info.height, 0, frames, info.rate] { $0.put(value) }
                        $0.put(UInt8(info.frames != nil ? 1 : 0))
                    }
                case let .failure(error): fail(error.reason, error.retryable)
                }
            }) { attachCancel(slot, cancel) }
            return
        }
        guard let (slot, data) = beginSlot(id, { inputs[key]?.loaded?.data }) else { return fail(.loadFailed, false) }
        let policyKey = LottieIsolatedClient.policyKey(for: data)
        if client.isPoisoned(policyKey) {
            lock.withLock { _ = slots.removeValue(forKey: id) }
            return fail(client.hasTerminalFailure(policyKey) ? .loadFailed : .helperLost, false)
        }
        if let req = client.open(data, options: options, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case let .success(anim):
                self.lock.withLock {
                    self.animations[anim.id] = anim
                    self.freshlyOpened.insert(anim.id)
                    if self.slots.removeValue(forKey: id) != nil { self.inputs[key]?.policyKey = anim.key }
                }
                self.send(5, onReopenMismatch: { self.client.recordFailure(anim.key, "reopened with other timing") }) {
                    $0.put(key)
                    $0.put(gen)
                    $0.put(anim.id)
                    for value in [anim.width, anim.height, anim.start, anim.end, anim.fps] { $0.put(value) }
                }
            case let .failure(error):
                self.lock.withLock { _ = self.slots.removeValue(forKey: id) }
                self.pruneDeadHandles()
                let base = Self.mapError(error, open: true)
                let (reason, retryable) = base.0 == .helperLost && self.client.hasTerminalFailure(policyKey) ? (.loadFailed, false) : (base.0, base.1)
                fail(reason, retryable)
            }
        }) { attachCancel(slot) { req.cancelIfWaiting() } }
    }

    private func startRender(_ request: UInt64, _ animID: Int64, _ batch: LottieFrameBatch, _ colors: [LottieColorValue]) {
        let id = SlotKey.render(request)
        if let (slot, media) = beginSlot(id, { mediaSessions[animID] }) {
            if let cancel = media.render(first: Int(batch.frame), count: Int(batch.count), step: Int(batch.step),
                                         width: batch.width, height: batch.height, bytesPerRow: batch.bytesPerRow, completion: { [weak self] result in
                guard let self else { return }
                self.lock.withLock { _ = self.slots.removeValue(forKey: id) }
                switch result {
                case let .success(out):
                    guard out.rowBytes == Int(batch.bytesPerRow), (1 ... Int(batch.count)).contains(out.count),
                          out.bytes.count == batch.frameByteCount * out.count,
                          out.discoveredFrames.map({ $0 > Int(batch.frame) + (out.count - 1) * Int(batch.step) && $0 <= LottieRenderLimits.maximumFrameIndex }) ?? true else {
                        return self.sendFail(request, .invalidReply, false, true)
                    }
                    self.send(8, pixels: (request, out.bytes)) {
                        $0.put(request)
                        $0.put(UInt64(out.rowBytes))
                        $0.put(UInt64(out.bytes.count))
                        $0.put(UInt32(out.count))
                        $0.put(UInt8(out.discoveredFrames != nil ? 1 : 0))
                        $0.put(UInt64(out.discoveredFrames ?? 0))
                        $0.put(UInt8(out.isLast ? 1 : 0))
                    }
                case let .failure(error):
                    self.sendFail(request, error.reason, error.retryable, error.reason == .helperLost)
                }
            }) { attachCancel(slot, cancel) }
            return
        }
        guard let (slot, animation) = beginSlot(id, { animations[animID] }) else { return sendFail(request, .helperLost, true, true) }
        if client.isPoisoned(animation.key) {
            if let removed = lock.withLock({ () -> LottieIsolatedAnimation? in
                slots.removeValue(forKey: id)
                freshlyOpened.remove(animID)
                return animations.removeValue(forKey: animID)
            }) { client.close(removed) }
            return sendFail(request, client.hasTerminalFailure(animation.key) ? .loadFailed : .helperLost, false, true)
        }
        let cancel = client.renderBytes(animation, batch, colors: colors) { [weak self] result in
            guard let self else { return }
            let wasFresh = self.lock.withLock { () -> Bool in
                _ = self.slots.removeValue(forKey: id)
                return self.freshlyOpened.remove(animation.id) != nil
            }
            switch result {
            case let .success((bytes, duration)):
                let slow = self.client.recordSlowRender(animation.key, duration: duration, frames: batch.count)
                let now = self.client.clock()
                self.send(8, pixels: (request, bytes)) {
                    $0.put(request)
                    $0.put(UInt64(batch.bytesPerRow))
                    $0.put(UInt64(bytes.count))
                    $0.put(now)
                    $0.put(slow)
                }
            case let .failure(error):
                let wasLive = self.client.isLive(animation)
                if case let .rejected(code) = error, code != .resourceLimit, wasFresh {
                    self.client.recordFailure(animation.key, "render refused after open")
                }
                self.pruneDeadHandles()
                let base = Self.mapError(error, open: false, live: wasLive)
                let isTerminal = self.client.hasTerminalFailure(animation.key)
                let reason = (base.0 == .helperLost || base.0 == .invalidReply) && isTerminal ? .loadFailed : base.0
                self.sendFail(request, reason, isTerminal ? false : base.1, isTerminal ? true : base.2)
            }
        }
        attachCancel(slot, cancel)
    }

    private func attachCancel(_ slot: CancelSlot, _ cancel: @escaping () -> Void) {
        if lock.withLock({ () -> Bool in
            if slot.isCancelled { return true }
            slot.cancel = cancel
            return false
        }) { cancel() }
    }

    private func cancelSlot(_ key: SlotKey, into actions: inout [() -> Void]) {
        guard let slot = slots.removeValue(forKey: key) else { return }
        slot.isCancelled = true
        if let cancel = slot.cancel { actions.append(cancel) }
        slot.cancel = nil
    }

    private func pruneDeadHandles() {
        let dead = lock.withLock { () -> [Int64] in
            let ids = animations.compactMap { client.isLive($0.value) ? nil : $0.key }
            for id in ids {
                animations.removeValue(forKey: id)
                freshlyOpened.remove(id)
            }
            return ids
        }
        if !dead.isEmpty { _ = lock.withLock { call(Self.encode(10) { $0.put(dead) { $0.put($1) } }) } }
    }

    private static func encode(_ op: UInt8, _ fill: (inout IsolatedWriter) -> Void) -> [UInt8] {
        Array(IsolatedWriter.write {
            $0.put(op)
            fill(&$0)
        })
    }

    private static func specBytes(_ spec: CacheSpec, extraCapacity: Int = 0) -> [UInt8] {
        Array(IsolatedWriter.write(capacity: 40 + spec.key.utf8.count + extraCapacity) { Self.putSpec(spec, to: &$0) })
    }

    private static func putSpec(_ spec: CacheSpec, to writer: inout IsolatedWriter) {
        writer.put(spec.key)
        for value in [spec.first, spec.count, spec.step] { writer.put(UInt64(value)) }
        writer.put(spec.width)
        writer.put(spec.height)
    }

    private static func write(_ desc: FrameSourceDescriptor, to writer: inout IsolatedWriter) {
        writer.put(desc.kind.rawValue)
        writer.put(UInt8((desc.tintable ? 1 : 0) | (desc.mirror ? 2 : 0) | (desc.fitzModifier != nil ? 4 : 0) | (desc.baseColor != nil ? 8 : 0)))
        writer.put(desc.fitzModifier ?? 0)
        let base = desc.baseColor ?? FrameSourceColor(red: 0, green: 0, blue: 0)
        for channel in [base.red, base.green, base.blue] { writer.put(channel) }
        writer.put(desc.contentId)
        writer.put(desc.keyPathColors) { w, entry in
            w.put(entry.keyPath)
            for channel in [entry.color.red, entry.color.green, entry.color.blue] { w.put(channel) }
        }
    }

    private static func mapError(_ error: IsolatedServiceError, open: Bool, live: Bool = true) -> (FrameSourceFailure, Bool, Bool) {
        switch error {
        case .connectionLost where open, .protocolViolation where open:
            return (.helperLost, true, true)
        case .invalidRequest where !open && !live:
            return (.helperLost, true, true)
        case .connectionLost, .protocolViolation, .crashed, .timeLimitExceeded, .unavailable:
            return (.helperLost, false, true)
        case .rejected(.malformedInput) where !open, .rejected(.internalError) where !open:
            return (.helperLost, false, true)
        case .invalidReply:
            return (.invalidReply, false, true)
        case .rejected(.resourceLimit) where !open, .cancelled where !open:
            return (.helperLost, false, false)
        case .rejected(.unsupportedInput) where !open, .invalidRequest where !open:
            return (.invalidRequest, false, false)
        default:
            return (.loadFailed, false, false)
        }
    }

    private static func mirror(_ raw: Data, width: UInt32, height: UInt32, rowBytes: UInt32, count: UInt32) -> Data? {
        var input = Array(IsolatedWriter.write(capacity: 16 + raw.count) { for value in [width, height, rowBytes, count] { $0.put(value) } })
        input.append(contentsOf: raw)
        var output = [UInt8](repeating: 0, count: raw.count)
        return telegram_frame_source_mirror(0, input, input.count, &output, output.count) == TELEGRAM_RUST_DONE ? Data(output) : nil
    }
}
