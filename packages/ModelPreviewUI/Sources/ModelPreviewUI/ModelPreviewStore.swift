import Foundation
import PlatformServices
import ModelPreviewCore

public final class ModelPreviewTask {
    private let lock = NSLock()
    private var _isCancelled = false
    private var cancelHandler: (() -> Void)?

    public var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isCancelled
    }

    public func cancel() {
        lock.lock()
        _isCancelled = true
        let handler = cancelHandler
        cancelHandler = nil
        lock.unlock()
        handler?()
    }

    func setCancelHandler(_ handler: @escaping () -> Void) {
        lock.lock()
        guard !_isCancelled else {
            lock.unlock()
            handler()
            return
        }
        cancelHandler = handler
        lock.unlock()
    }
}

public struct ModelPreviewSource: Equatable {
    public let path: String
    public let fileName: String?
    public let mimeType: String?

    public init(path: String, fileName: String?, mimeType: String?) {
        self.path = path
        self.fileName = fileName
        self.mimeType = mimeType
    }

    var fileExtension: String? {
        return ModelPreviewFormat.fileExtension(fileName: fileName, mimeType: mimeType)
    }
}

private final class ModelPreviewCache<Value> {
    private let lock = NSLock()
    private let countLimit: Int
    private let totalCostLimit: Int
    private var values: [String: (value: Value, cost: Int)] = [:]
    private var order: [String] = []
    private var totalCost = 0

    init(countLimit: Int, totalCostLimit: Int) {
        self.countLimit = countLimit
        self.totalCostLimit = totalCostLimit
    }

    func value(forKey key: String) -> Value? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = values[key] else { return nil }
        if let index = order.firstIndex(of: key), index + 1 < order.count {
            order.remove(at: index)
            order.append(key)
        }
        return entry.value
    }

    func setValue(_ value: Value, forKey key: String, cost: Int) {
        let entryCost = max(0, cost)
        var evicted: [Value] = []
        lock.lock()
        if let previous = values.removeValue(forKey: key) {
            totalCost -= previous.cost
            evicted.append(previous.value)
            if let index = order.firstIndex(of: key) { order.remove(at: index) }
        }
        if totalCostLimit == 0 || entryCost <= totalCostLimit {
            values[key] = (value, entryCost)
            order.append(key)
            totalCost += entryCost
            while (countLimit > 0 && order.count > countLimit) || (totalCostLimit > 0 && totalCost > totalCostLimit) {
                guard !order.isEmpty else { break }
                let oldest = order.removeFirst()
                if let removed = values.removeValue(forKey: oldest) {
                    totalCost -= removed.cost
                    evicted.append(removed.value)
                }
            }
        }
        lock.unlock()
        _ = evicted
    }

    func removeAll() {
        lock.lock()
        let dropped = values
        values.removeAll()
        order.removeAll()
        totalCost = 0
        lock.unlock()
        _ = dropped
    }
}

public final class ModelPreviewStore {
    public static let shared = ModelPreviewStore()

    private let remote: ModelPreviewRemote
    private let limits: ModelPreviewLimits
    private let decodeQueue = DispatchQueue(label: "org.telegram.modelpreview.decode", qos: .userInitiated)
    private let renderQueue = DispatchQueue(label: "org.telegram.modelpreview.render", qos: .userInitiated)
    private let models: ModelPreviewCache<ModelPreviewModel>
    private let images: ModelPreviewCache<ModelPreviewSnapshot>
    private struct Loading {
        let source: ModelPreviewSource
        var deadline: DispatchTime
        var waiting: [(ModelPreviewTask, (ModelPreviewModel?, Bool) -> Void)]
        var retry = false
        var token = UUID()
        var requestID: UUID?
    }

    private static let maximumLoading = 64
    private static let maximumWaiting = 64
    private let retryTimeout: TimeInterval
    private var retryScheduled = false
    private var loading: [String: Loading] = [:]
    private var failed = Set<String>()
    private let renderSnapshot: (ModelPreviewModel, CGSize, CGFloat, Bool) -> ModelPreviewSnapshot?

    init(remote: ModelPreviewRemote = .shared, limits: ModelPreviewLimits = .standard, retryTimeout: TimeInterval = ModelPreviewRemote.clientTimeout, modelCostLimit: Int = 256 << 20, snapshotCostLimit: Int = 24 << 20, renderSnapshot: @escaping (ModelPreviewModel, CGSize, CGFloat, Bool) -> ModelPreviewSnapshot? = ModelPreviewSnapshotRenderer().render) {
        self.remote = remote
        self.limits = limits
        self.renderSnapshot = renderSnapshot
        self.retryTimeout = retryTimeout
        models = ModelPreviewCache(countLimit: 32, totalCostLimit: modelCostLimit)
        images = ModelPreviewCache(countLimit: 48, totalCostLimit: snapshotCostLimit)
    }

    public func purge() {
        models.removeAll()
        images.removeAll()
    }

    public var isAvailable: Bool {
        return remote.isAvailable
    }

    public func canPreview(fileName: String?, mimeType: String?, fileSize: Int64?) -> Bool {
        guard isAvailable, ModelPreviewFormat.canPreview(fileName: fileName, mimeType: mimeType) else {
            return false
        }
        if let fileSize = fileSize, fileSize > limits.maxFileSize {
            return false
        }
        return true
    }

    public func cachedModel(for source: ModelPreviewSource) -> ModelPreviewModel? {
        return models.value(forKey: source.path)
    }

    public func preparedURL(for source: ModelPreviewSource) -> URL? {
        guard let ext = source.fileExtension else {
            return nil
        }
        return try? ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: source.fileName, fileExtension: ext, key: (((source.path as NSString).deletingLastPathComponent as NSString).lastPathComponent) + "_" + (source.path as NSString).lastPathComponent)
    }

    @discardableResult
    public func loadModel(_ source: ModelPreviewSource, completion: @escaping (ModelPreviewModel?) -> Void) -> ModelPreviewTask {
        let task = ModelPreviewTask()
        if let model = cachedModel(for: source) {
            completion(model)
            return task
        }
        request(source, task: task) { model, _ in
            if !task.isCancelled {
                completion(model)
            }
        }
        return task
    }

    private func request(_ source: ModelPreviewSource, task: ModelPreviewTask, completion: @escaping (ModelPreviewModel?, Bool) -> Void) {
        assert(Thread.isMainThread)
        let key = source.path
        if let model = cachedModel(for: source) {
            completion(model, true)
            return
        }
        if failed.contains(key) {
            completion(nil, true)
            return
        }
        if var entry = loading[key] {
            entry.waiting.removeAll { $0.0.isCancelled }
            guard entry.waiting.count < Self.maximumWaiting else {
                completion(nil, false)
                return
            }
            entry.waiting.append((task, completion))
            loading[key] = entry
            observeCancellation(task, key: key)
            return
        }
        guard loading.count < Self.maximumLoading else {
            completion(nil, false)
            return
        }
        loading[key] = Loading(source: source, deadline: .now() + retryTimeout, waiting: [(task, completion)])
        observeCancellation(task, key: key)
        start(source)
    }

    private func observeCancellation(_ task: ModelPreviewTask, key: String) {
        task.setCancelHandler { [weak self] in
            DispatchQueue.main.async {
                self?.withdrawIfAbandoned(key)
            }
        }
    }

    private func withdrawIfAbandoned(_ key: String) {
        guard var entry = loading[key] else { return }
        entry.waiting.removeAll { $0.0.isCancelled }
        guard entry.waiting.isEmpty else {
            loading[key] = entry
            return
        }
        if let requestID = entry.requestID {
            loading[key] = entry
            remote.cancel(requestID)
        } else {
            loading.removeValue(forKey: key)
        }
    }

    private func start(_ source: ModelPreviewSource) {
        let key = source.path
        let token = UUID()
        loading[key]?.token = token
        loading[key]?.requestID = nil
        guard let ext = source.fileExtension else {
            deliver(key, token: token, model: nil, isFinal: true)
            return
        }
        let limits = self.limits
        let requestID = remote.importModel(path: source.path, fileExtension: ext, deadline: loading[key]?.deadline, consume: { [weak self] result, release in
            guard let self else { release(); return }
            if case .failure(.busy) = result {
                release()
                DispatchQueue.main.async {
                    guard self.loading[key]?.token == token else { return }
                    self.loading[key]?.requestID = nil
                    self.loading[key]?.retry = true
                    self.scheduleRetry()
                }
                return
            }
            if case .failure(.cancelled) = result {
                release()
                DispatchQueue.main.async {
                    guard var entry = self.loading[key], entry.token == token else { return }
                    entry.waiting.removeAll { $0.0.isCancelled }
                    if entry.waiting.isEmpty {
                        self.loading.removeValue(forKey: key)
                    } else {
                        entry.deadline = .now() + self.retryTimeout
                        self.loading[key] = entry
                        self.start(entry.source)
                    }
                }
                return
            }
            self.decodeQueue.async {
                defer { release() }
                var model: ModelPreviewModel?
                var isFinal = false
                switch result {
                case let .success(data):
                    model = autoreleasepool {
                        try? ModelPreviewModel(data: data, limits: limits)
                    }
                    isFinal = true
                case .failure(.service), .failure(.unavailable), .failure(.unreadable), .failure(.quarantined), .failure(.invalidPayload):
                    isFinal = true
                case .failure:
                    isFinal = false
                }
                DispatchQueue.main.async {
                    self.deliver(key, token: token, model: model, isFinal: isFinal)
                }
            }
        })
        if loading[key]?.token == token {
            loading[key]?.requestID = requestID
        }
    }

    private func scheduleRetry() {
        guard !retryScheduled else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self else { return }
            self.retryScheduled = false
            for key in Array(self.loading.keys) {
                guard var entry = self.loading[key], entry.retry else { continue }
                entry.waiting.removeAll { $0.0.isCancelled }
                if entry.waiting.isEmpty {
                    self.loading.removeValue(forKey: key)
                } else if DispatchTime.now() >= entry.deadline {
                    self.deliver(key, token: entry.token, model: nil, isFinal: false)
                } else {
                    entry.retry = false
                    self.loading[key] = entry
                    self.start(entry.source)
                }
            }
        }
    }

    private func deliver(_ key: String, token: UUID, model: ModelPreviewModel?, isFinal: Bool) {
        if let model = model {
            models.setValue(model, forKey: key, cost: model.byteCost)
        } else if isFinal {
            failed.insert(key)
        }
        guard let entry = loading[key], model != nil || isFinal || entry.token == token else {
            return
        }
        loading.removeValue(forKey: key)
        if entry.token != token, let requestID = entry.requestID {
            remote.cancel(requestID)
        }
        for (task, completion) in entry.waiting where !task.isCancelled {
            completion(model, isFinal)
        }
    }

    func cachedSnapshot(for source: ModelPreviewSource, size: CGSize, isDark: Bool) -> ModelPreviewSnapshot? { images.value(forKey: snapshotKey(source, size: size, isDark: isDark)) }

    func storeSnapshot(_ image: ModelPreviewSnapshot, for source: ModelPreviewSource, size: CGSize, isDark: Bool) { images.setValue(image, forKey: snapshotKey(source, size: size, isDark: isDark), cost: ModelPreviewStore.snapshotCost(image)) }

    static func snapshotCost(_ snapshot: ModelPreviewSnapshot) -> Int { snapshot.byteCost }

    private func snapshotKey(_ source: ModelPreviewSource, size: CGSize, isDark: Bool) -> String { "\(source.path)|\(Int(size.width))x\(Int(size.height))|\(isDark)" }

    @discardableResult
    func renderPreview(_ source: ModelPreviewSource, size: CGSize, scale: CGFloat, isDark: Bool, completion: @escaping (ModelPreviewModel?, ModelPreviewSnapshot?, Bool) -> Void) -> ModelPreviewTask {
        let task = ModelPreviewTask()
        if let model = cachedModel(for: source), let image = cachedSnapshot(for: source, size: size, isDark: isDark) {
            completion(model, image, true)
            return task
        }
        request(source, task: task) { [weak self] model, isFinal in
            guard let self = self, !task.isCancelled else {
                return
            }
            guard let model = model else {
                completion(nil, nil, isFinal)
                return
            }
            if let image = self.cachedSnapshot(for: source, size: size, isDark: isDark) {
                completion(model, image, true)
                return
            }
            self.renderQueue.async {
                guard !task.isCancelled else {
                    return
                }
                let image = self.renderSync(model: model, size: size, scale: scale, isDark: isDark)
                if let image = image {
                    self.storeSnapshot(image, for: source, size: size, isDark: isDark)
                }
                DispatchQueue.main.async {
                    if !task.isCancelled {
                        completion(model, image, true)
                    }
                }
            }
        }
        return task
    }

    private func renderSync(model: ModelPreviewModel, size: CGSize, scale: CGFloat, isDark: Bool) -> ModelPreviewSnapshot? { renderSnapshot(model, size, scale, isDark) }
}
