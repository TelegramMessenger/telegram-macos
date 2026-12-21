import Foundation
import LoomPayloadTransport
import Darwin

public enum ModelPreviewRemoteError: Error, Equatable {
    case unavailable
    case unreadable
    case connection
    case timeout
    case service(String)
    case invalidPayload
    case busy
    case quarantined
    case cancelled
}

public final class ModelPreviewRemote {
    public static let shared = ModelPreviewRemote()

    public static let minimumSystemVersion = OperatingSystemVersion(majorVersion: 15, minorVersion: 0, patchVersion: 0)

    public let serviceName: String?
    private let timeout: TimeInterval
    private let queue = DispatchQueue(label: "org.telegram.modelpreview.remote")
    private var connection: NSXPCConnection?
    private var connectionGeneration = UUID()
    private var failedGenerations: [UUID] = []
    private var failurePolicy = ModelPreviewFailurePolicy()
    private let admission = ModelPreviewAdmission()
    private var pending: [UUID: Pending] = [:]
    private var waiting: [UUID] = []
    private var active: UUID?
    private var activeStarted: DispatchTime?
    private var receivingPages = false
    private var connectionReady = false
    private var probing = false
    private var idleTask: DispatchWorkItem?
    private var probeTimeoutTask: DispatchWorkItem?
    private var activeTimeoutTask: DispatchWorkItem?
    private var requestedDeadlineTasks: [UUID: DispatchWorkItem] = [:]
    var makeConnection: (String) -> NSXPCConnection = { NSXPCConnection(serviceName: $0) }
    var operationTimeout = ModelPreviewServiceInterface.serviceTimeout
    var idleTimeout: TimeInterval = 60

    private struct Pending {
        let ticket: ModelPreviewAdmission.Ticket
        var deadline: DispatchTime
        let format: String
        let plugin: Bool
        let file: FileHandle
        let connection: NSXPCConnection
        let generation: UUID
        let completion: (Result<Data, ModelPreviewRemoteError>, @escaping () -> Void) -> Void
    }

    public init(serviceName: String? = ModelPreviewRemote.embeddedServiceName(), timeout: TimeInterval = ModelPreviewServiceInterface.clientTimeout) {
        self.serviceName = serviceName
        self.timeout = timeout
    }

    deinit {
        idleTask?.cancel()
        probeTimeoutTask?.cancel()
        activeTimeoutTask?.cancel()
        for task in requestedDeadlineTasks.values { task.cancel() }
        connection?.invalidate()
    }

    var hasPendingTimeoutTimers: Bool {
        return queue.sync {
            probeTimeoutTask != nil || activeTimeoutTask != nil || !requestedDeadlineTasks.isEmpty
        }
    }

    public static func embeddedServiceName(in bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true).appendingPathComponent(ModelPreviewServiceInterface.bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }

    public var isAvailable: Bool {
        return serviceName != nil && ProcessInfo.processInfo.isOperatingSystemAtLeast(ModelPreviewRemote.minimumSystemVersion)
    }

    @discardableResult
    public func importModel(path: String, fileExtension: String, completion: @escaping (Result<Data, ModelPreviewRemoteError>) -> Void) -> UUID {
        return importModel(path: path, fileExtension: fileExtension, consume: { result, finish in
            defer { finish() }
            completion(result)
        })
    }

    @discardableResult
    public func importModel(path: String, fileExtension: String, deadline requestedDeadline: DispatchTime? = nil, consume: @escaping (Result<Data, ModelPreviewRemoteError>, @escaping () -> Void) -> Void) -> UUID {
        importModel(path: path, fileExtension: fileExtension, plugin: false, deadline: requestedDeadline, consume: consume)
    }

    @discardableResult
    public func importPluginModel(path: String, fileExtension: String, deadline: DispatchTime, consume: @escaping (Result<Data, ModelPreviewRemoteError>, @escaping () -> Void) -> Void) -> UUID {
        importModel(path: path, fileExtension: fileExtension, plugin: true, deadline: deadline, consume: consume)
    }

    private func importModel(path: String, fileExtension: String, plugin: Bool, deadline requestedDeadline: DispatchTime?, consume: @escaping (Result<Data, ModelPreviewRemoteError>, @escaping () -> Void) -> Void) -> UUID {
        let id = UUID()
        let completion: (Result<Data, ModelPreviewRemoteError>) -> Void = { consume($0, {}) }
        guard isAvailable, let serviceName = serviceName else {
            completion(.failure(.unavailable))
            return id
        }
        let supportedExtensions = plugin ? ModelPreviewLimits.pluginExtensions : ModelPreviewFormat.importExtensions
        guard fileExtension.utf8.count <= 16, supportedExtensions.contains(fileExtension.lowercased()) else {
            completion(.failure(.unreadable))
            return id
        }
        let deadline = requestedDeadline ?? .distantFuture
        guard let ticket = admission.take() else {
            completion(.failure(.busy))
            return id
        }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        let limits = plugin ? ModelPreviewLimits.plugin : .standard
        guard descriptor >= 0, ModelPreviewFileDescriptor.acceptable(descriptor, maximumSize: limits.maxFileSize) else {
            if descriptor >= 0 { close(descriptor) }
            ticket.finish()
            completion(.failure(.unreadable))
            return id
        }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        queue.async { [self] in
            let format = fileExtension.lowercased()
            guard !self.failurePolicy.contains(file.fileDescriptor, format: format) else {
                file.closeFile()
                ticket.finish()
                completion(.failure(.quarantined))
                return
            }
            guard DispatchTime.now() < deadline else {
                file.closeFile()
                ticket.finish()
                completion(.failure(.timeout))
                return
            }
            guard let connection = self.currentConnection(serviceName: serviceName) else {
                file.closeFile()
                ticket.finish()
                completion(.failure(.busy))
                return
            }
            self.idleTask?.cancel()
            self.idleTask = nil
            self.pending[id] = Pending(ticket: ticket, deadline: deadline, format: format, plugin: plugin, file: file, connection: connection, generation: self.connectionGeneration, completion: consume)
            self.waiting.append(id)
            self.startNext()
            if let requestedDeadline = requestedDeadline, self.pending[id] != nil {
                let task = DispatchWorkItem { [weak self] in
                    guard let self else { return }
                    self.requestedDeadlineTasks.removeValue(forKey: id)
                    self.finish(id, .failure(.timeout))
                }
                self.requestedDeadlineTasks[id] = task
                self.queue.asyncAfter(deadline: requestedDeadline, execute: task)
            }
        }
        return id
    }

    public func cancel(_ id: UUID) {
        queue.async { [self] in
            if self.active == id {
                if self.receivingPages, let entry = self.pending[id],
                   let service = entry.connection.remoteObjectProxy as? ModelPreviewServiceProtocol {
                    service.discardPayload(id.uuidString)
                    self.finish(id, .failure(.cancelled))
                }
                return
            }
            guard let entry = self.pending.removeValue(forKey: id) else { return }
            self.requestedDeadlineTasks.removeValue(forKey: id)?.cancel()
            self.waiting.removeAll { $0 == id }
            entry.file.closeFile()
            entry.completion(.failure(.cancelled), { entry.ticket.finish() })
            self.startNext()
            self.scheduleIdleRelease()
        }
    }

    private func scheduleIdleRelease() {
        idleTask?.cancel()
        idleTask = nil
        guard pending.isEmpty, active == nil, connection != nil else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.idleTask = nil
            guard self.pending.isEmpty, self.active == nil, let connection = self.connection else { return }
            self.connection = nil
            self.connectionReady = false
            self.probing = false
            connection.invalidate()
        }
        idleTask = task
        queue.asyncAfter(deadline: .now() + idleTimeout, execute: task)
    }

    private func startNext() {
        guard active == nil, let id = waiting.first, var entry = pending[id] else { return }
        guard connection === entry.connection else {
            finish(id, .failure(.connection))
            return
        }
        guard DispatchTime.now() < entry.deadline else {
            finish(id, .failure(.timeout))
            return
        }
        let proxy = entry.connection.remoteObjectProxyWithErrorHandler { [weak self, weak connection = entry.connection] _ in
            self?.queue.async { self?.failAll(on: connection) }
        }
        guard let service = proxy as? ModelPreviewServiceProtocol else {
            failAll(on: entry.connection)
            return
        }
        if !connectionReady {
            guard !probing else { return }
            probing = true
            service.ping { [weak self, weak connection = entry.connection] in
                self?.queue.async {
                    guard let self = self, self.connection === connection else { return }
                    self.probeTimeoutTask?.cancel()
                    self.probeTimeoutTask = nil
                    self.connectionReady = true
                    self.probing = false
                    self.startNext()
                }
            }
            probeTimeoutTask?.cancel()
            let probeTask = DispatchWorkItem { [weak self, weak connection = entry.connection] in
                guard let self = self else { return }
                self.probeTimeoutTask = nil
                guard self.probing, !self.connectionReady, let connection = connection, self.connection === connection,
                      let head = self.waiting.first, self.pending[head]?.connection === connection else { return }
                self.finish(head, .failure(.timeout))
            }
            probeTimeoutTask = probeTask
            queue.asyncAfter(deadline: .now() + timeout, execute: probeTask)
            return
        }
        waiting.removeFirst()
        active = id
        let started = DispatchTime.now()
        activeStarted = started
        entry.deadline = min(started + timeout, entry.deadline)
        pending[id] = entry
        activeTimeoutTask?.cancel()
        let activeTask = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.activeTimeoutTask = nil
            self.finish(id, .failure(.timeout))
        }
        activeTimeoutTask = activeTask
        queue.asyncAfter(deadline: entry.deadline, execute: activeTask)
        guard #available(macOS 10.15, *) else { finish(id, .failure(.unavailable)); return }
        let policy: ModelPreviewServiceInterface.Policy = entry.plugin ? .plugin : .standard
        let request = id.uuidString
        let maximumBytes = entry.plugin ? ModelPreviewLimits.plugin.maxPayloadBytes : ModelPreviewServiceInterface.maximumReplyBytesPerRequest
        service.importModel(entry.file, fileExtension: entry.format, request: request, policy: policy.rawValue) { [weak self, ticket = entry.ticket] header, error in
            self?.queue.async { [weak self] in
                guard let self, self.active == id else { service.discardPayload(request); return }
                guard let header else {
                    if let result = ticket.reply(nil, error: error, maximumBytes: maximumBytes) { self.finish(id, result) }
                    return
                }
                guard error == nil,
                      let receiver = try? LoomPayloadPages.Receiver(header: header, request: request, kind: policy.rawValue,
                                                                   maximumBytes: maximumBytes) else {
                    self.finish(id, .failure(.invalidPayload))
                    return
                }
                guard ticket.reserveReply(bytes: receiver.declaredBytes) else {
                    service.discardPayload(request)
                    self.finish(id, .failure(.busy))
                    return
                }
                self.receivingPages = receiver.needsPage
                receiver.fetch(request: request, service: service, on: self.queue,
                               isActive: { [weak self] in self?.active == id }) { [weak self] result in
                    guard let self else { return }
                    guard let payload = try? result.get() else {
                        self.finish(id, .failure(.invalidPayload))
                        return
                    }
                    if let admitted = ticket.reply(payload, error: nil, maximumBytes: maximumBytes) { self.finish(id, admitted) }
                }
            }
        }
    }

    private func currentConnection(serviceName: String) -> NSXPCConnection? {
        if let connection = connection {
            return connection
        }
        guard failurePolicy.allowsConnection() else { return nil }
        let connection = makeConnection(serviceName)
        connection.remoteObjectInterface = ModelPreviewServiceInterface.make()
        connection.interruptionHandler = { [weak self, weak connection] in
            self?.queue.async {
                self?.failAll(on: connection)
            }
        }
        connection.invalidationHandler = { [weak self, weak connection] in
            self?.queue.async {
                guard let self = self else {
                    return
                }
                self.failAll(on: connection)
                if self.connection === connection {
                    self.connection = nil
                }
            }
        }
        connection.resume()
        self.connectionGeneration = UUID()
        self.connectionReady = false
        self.probing = false
        self.connection = connection
        return connection
    }

    private func recordFailure(_ generation: UUID) {
        guard !failedGenerations.contains(generation) else { return }
        failurePolicy.recordFailure()
        failedGenerations = Array((failedGenerations + [generation]).suffix(8))
    }

    private func failAll(on connection: NSXPCConnection?) {
        guard let connection = connection else { return }
        if self.connection === connection {
            self.connection = nil
            probeTimeoutTask?.cancel()
            probeTimeoutTask = nil
            idleTask?.cancel()
            idleTask = nil
        }
        let ids = pending.filter { $0.value.connection === connection }.map { $0.key }
        if let active = active, ids.contains(active) { finish(active, .failure(.connection)) }
        for id in ids { finish(id, .failure(.connection)) }
        connection.invalidate()
    }

    private func finish(_ id: UUID, _ result: Result<Data, ModelPreviewRemoteError>) {
        guard let entry = pending.removeValue(forKey: id) else { return }
        requestedDeadlineTasks.removeValue(forKey: id)?.cancel()
        let now = DispatchTime.now()
        let wasActive = active == id
        let executionExpired = wasActive && activeStarted.map { now >= $0 + operationTimeout } == true
        if wasActive {
            active = nil
            activeStarted = nil
            receivingPages = false
            activeTimeoutTask?.cancel()
            activeTimeoutTask = nil
        }
        waiting.removeAll { $0 == id }
        let result: Result<Data, ModelPreviewRemoteError> = now >= entry.deadline ? .failure(.timeout) : result
        switch result {
        case .failure(.connection), .failure(.timeout), .failure(.invalidPayload):
            if wasActive, result != .failure(.timeout) || executionExpired {
                failurePolicy.record(entry.file.fileDescriptor, format: entry.format)
            }
            if wasActive || result == .failure(.connection) || (probing && !connectionReady && connection === entry.connection) {
                recordFailure(entry.generation)
                if connection === entry.connection { connection = nil }
                entry.connection.invalidate()
            }
        default:
            break
        }
        entry.file.closeFile()
        entry.completion(result, { entry.ticket.finish() })
        startNext()
        scheduleIdleRelease()
    }
}
