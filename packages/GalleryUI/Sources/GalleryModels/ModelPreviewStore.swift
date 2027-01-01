import Foundation
import PlatformServices
import ModelPreviewCore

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

public final class ModelPreviewStore {
    public static let shared = ModelPreviewStore()

    private let remote: ModelPreviewRemote
    private let limits: ModelPreviewLimits
    private let decodeQueue = DispatchQueue(label: "org.telegram.modelpreview.decode", qos: .userInitiated)
    private let renderQueue = DispatchQueue(label: "org.telegram.modelpreview.render", qos: .userInitiated)
    private let models = PlatformCache<NSString, ModelPreviewModel>()
    private let images = PlatformCache<NSString, PlatformModelSnapshot>()
    private struct Loading {
        let source: ModelPreviewSource
        var deadline: DispatchTime
        var waiting: [(Progress, (ModelPreviewModel?, Bool) -> Void)] = []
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
    private let renderSnapshot: (ModelPreviewModel, CGSize, CGFloat, Bool) -> PlatformModelSnapshot?

    init(remote: ModelPreviewRemote = .shared, limits: ModelPreviewLimits = .standard, retryTimeout: TimeInterval = ModelPreviewRemote.clientTimeout, modelCostLimit: Int = 256 << 20, snapshotCostLimit: Int = 24 << 20, renderSnapshot: @escaping (ModelPreviewModel, CGSize, CGFloat, Bool) -> PlatformModelSnapshot? = { $0.snapshot(size: $1, scale: $2, isDark: $3) }) {
        self.remote = remote
        self.limits = limits
        self.renderSnapshot = renderSnapshot
        self.retryTimeout = retryTimeout
        models.countLimit = 32
        models.totalCostLimit = modelCostLimit
        images.countLimit = 48
        images.totalCostLimit = snapshotCostLimit
    }

    public func purge() {
        models.removeAllObjects()
        images.removeAllObjects()
    }

    public var isAvailable: Bool {
        return remote.isAvailable
    }

    public func canPreview(fileName: String?, mimeType: String?, fileSize: Int64?) -> Bool {
        guard ModelPreviewFormat.canPreview(fileName: fileName, mimeType: mimeType), isAvailable else {
            return false
        }
        if let fileSize = fileSize, fileSize > limits.maxFileSize {
            return false
        }
        return true
    }

    public func cachedModel(for source: ModelPreviewSource) -> ModelPreviewModel? {
        return models.object(forKey: source.path as NSString)
    }

    public func preparedURL(for source: ModelPreviewSource) -> URL? {
        guard let ext = source.fileExtension else {
            return nil
        }
        return try? ModelPreviewFiles.preparedURL(sourcePath: source.path, fileName: source.fileName, fileExtension: ext, key: (((source.path as NSString).deletingLastPathComponent as NSString).lastPathComponent) + "_" + (source.path as NSString).lastPathComponent)
    }

    @discardableResult
    public func loadModel(_ source: ModelPreviewSource, completion: @escaping (ModelPreviewModel?) -> Void) -> Progress {
        let task = Progress(totalUnitCount: 1)
        request(source, task: task) { model, _ in
            if !task.isCancelled {
                completion(model)
            }
        }
        return task
    }

    private func request(_ source: ModelPreviewSource, task: Progress, completion: @escaping (ModelPreviewModel?, Bool) -> Void) {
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
        let known = loading[key]
        var entry = known ?? Loading(source: source, deadline: .now() + retryTimeout)
        entry.waiting.removeAll { $0.0.isCancelled }
        guard known != nil || loading.count < Self.maximumLoading, entry.waiting.count < Self.maximumWaiting else {
            completion(nil, false)
            return
        }
        entry.waiting.append((task, completion))
        loading[key] = entry
        task.cancellationHandler = { [weak self] in
            DispatchQueue.main.async {
                self?.withdrawIfAbandoned(key)
            }
        }
        if known == nil {
            start(source)
        }
    }

    private func withdrawIfAbandoned(_ key: String) {
        guard var entry = loading[key] else { return }
        entry.waiting.removeAll { $0.0.isCancelled }
        loading[key] = entry
        guard entry.waiting.isEmpty else { return }
        if let requestID = entry.requestID {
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
        let requestID = remote.importModel(path: source.path, fileExtension: ext, trust: .standard, deadline: loading[key]?.deadline, consume: { [weak self] result, release in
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
                let model = (try? result.get()).flatMap { data in
                    autoreleasepool { try? ModelPreviewModel(data: data, limits: limits) }
                }
                let isFinal = result != .failure(.connection) && result != .failure(.timeout)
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
            models.setObject(model, forKey: key as NSString, cost: model.byteCost)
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

    func cachedSnapshot(for source: ModelPreviewSource, size: CGSize, isDark: Bool) -> PlatformModelSnapshot? { images.object(forKey: snapshotKey(source, size: size, isDark: isDark)) }

    func storeSnapshot(_ image: PlatformModelSnapshot, for source: ModelPreviewSource, size: CGSize, isDark: Bool) { images.setObject(image, forKey: snapshotKey(source, size: size, isDark: isDark), cost: image.byteCost) }

    private func snapshotKey(_ source: ModelPreviewSource, size: CGSize, isDark: Bool) -> NSString { "\(source.path)|\(Int(size.width))x\(Int(size.height))|\(isDark)" as NSString }

    @discardableResult
    func renderPreview(_ source: ModelPreviewSource, size: CGSize, scale: CGFloat, isDark: Bool, completion: @escaping (ModelPreviewModel?, PlatformModelSnapshot?, Bool) -> Void) -> Progress {
        let task = Progress(totalUnitCount: 1)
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
                let image = self.renderSnapshot(model, size, scale, isDark)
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
}
