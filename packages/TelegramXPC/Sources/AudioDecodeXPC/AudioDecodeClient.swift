import AudioDecodeCore
import Foundation
import LoomPayloadTransport
import LoomAudioPayload

public enum AudioDecodeClientError: Error, Equatable {
    case unavailable
    case timeout
    case connection
    case invalidReply
    case rejected(AudioDecodeFailure)
}

public final class AudioDecodeClient {
    public static let shared = AudioDecodeClient()

    public let serviceName: String?
    private let endpoint: NSXPCListenerEndpoint?
    private let queue = DispatchQueue(label: "org.telegram.audiodecode.client")
    private let limits: LoomAudioLimits
    var connection: NSXPCConnection?
    private var replyBytes = 0
    private var pending: [UUID: (connection: NSXPCConnection, bytes: Int, timeout: DispatchWorkItem, completion: (Result<Data, AudioDecodeClientError>) -> Void)] = [:]
    private var idleWorkItem: DispatchWorkItem?
    var idleTimeout: TimeInterval = 30

    public init(serviceName: String? = AudioDecodeClient.embeddedServiceName(), limits: LoomAudioLimits = AudioDecodeServiceInterface.limits) {
        self.serviceName = serviceName
        self.endpoint = nil
        self.limits = limits
    }

    init(endpoint: NSXPCListenerEndpoint, limits: LoomAudioLimits = AudioDecodeServiceInterface.limits) {
        self.serviceName = nil
        self.endpoint = endpoint
        self.limits = limits
    }

    deinit {
        idleWorkItem?.cancel()
        let entries = Array(pending.values)
        pending.removeAll()
        connection?.invalidate()
        for entry in entries {
            entry.timeout.cancel()
            entry.completion(.failure(.connection))
        }
    }

    public static func embeddedServiceName(in bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
            .appendingPathComponent(AudioDecodeServiceInterface.bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }

    public var isAvailable: Bool { serviceName != nil || endpoint != nil }

    public func decode(_ data: Data, fileExtension: String, timeout: TimeInterval = AudioDecodeServiceInterface.clientTimeout,
                       completion: @escaping (Result<Data, AudioDecodeClientError>) -> Void) {
        guard #available(macOS 10.15, *), isAvailable else { return completion(.failure(.unavailable)) }
        guard fileExtension.utf8.count <= 8, LoomAudioContainer(fileExtension: fileExtension) != nil else {
            return completion(.failure(.rejected(.unsupported)))
        }
        guard !data.isEmpty, data.count <= limits.maxFileBytes else { return completion(.failure(.rejected(.tooLarge))) }
        let id = UUID()
        let limits = self.limits
        queue.async { [self] in
            guard pending.count < AudioDecodeServiceInterface.maximumConnections else {
                completion(.failure(.rejected(.busy)))
                return
            }
            let connection = currentConnection()
            idleWorkItem?.cancel()
            idleWorkItem = nil
            let timeoutItem = DispatchWorkItem { [weak self, weak connection] in
                guard let self, self.pending[id] != nil else { return }
                self.finish(id, .failure(.timeout))
                if let connection { self.fail(connection) }
            }
            pending[id] = (connection, 0, timeoutItem, completion)
            let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] _ in
                self?.queue.async { self?.fail(connection) }
            }
            guard let service = proxy as? AudioDecodeServiceProtocol else {
                fail(connection)
                return
            }
            queue.asyncAfter(deadline: .now() + timeout, execute: timeoutItem)
            let request = id.uuidString
            service.decodeAudio(data, fileExtension: fileExtension.lowercased(), request: request) { [weak self] header, error in
                self?.queue.async { [weak self] in
                    guard let self, self.pending[id] != nil else { service.discardPayload(request); return }
                    if header == nil, let error, error.utf8.count <= AudioDecodeServiceInterface.maximumErrorBytes {
                        self.finish(id, .failure(.rejected(AudioDecodeFailure(rawValue: error) ?? .failed)))
                        return
                    }
                    guard error == nil, let header,
                          let receiver = try? LoomPayloadPages.Receiver(header: header, request: request,
                                                                       kind: AudioDecodeServiceInterface.payloadKind,
                                                                       maximumBytes: limits.maxPayloadBytes) else {
                        service.discardPayload(request)
                        self.finish(id, .failure(.invalidReply))
                        return
                    }
                    guard receiver.declaredBytes <= AudioDecodeServiceInterface.maximumReplyBytes - self.replyBytes else {
                        service.discardPayload(request)
                        self.finish(id, .failure(.rejected(.busy)))
                        return
                    }
                    self.pending[id]?.bytes = receiver.declaredBytes
                    self.replyBytes += receiver.declaredBytes
                    receiver.fetch(request: request, service: service, on: self.queue,
                                   isActive: { [weak self] in self?.pending[id] != nil }) { [weak self] result in
                        guard let self else { return }
                        if let payload = try? result.get(), (try? LoomAudioPayload.validateEncoded(payload, limits: limits)) != nil {
                            self.finish(id, .success(payload))
                        } else {
                            self.finish(id, .failure(.invalidReply))
                        }
                    }
                }
            }
        }
    }

    public func decodeSync(_ data: Data, fileExtension: String, timeout: TimeInterval = AudioDecodeServiceInterface.clientTimeout) throws -> Data {
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<Data, AudioDecodeClientError> = .failure(.timeout)
        decode(data, fileExtension: fileExtension, timeout: timeout) { result in
            outcome = result
            done.signal()
        }
        guard done.wait(timeout: .now() + timeout + 1) == .success else { throw AudioDecodeClientError.timeout }
        return try outcome.get()
    }

    private func currentConnection() -> NSXPCConnection {
        if let connection { return connection }
        let connection: NSXPCConnection
        if let endpoint {
            connection = NSXPCConnection(listenerEndpoint: endpoint)
        } else {
            connection = NSXPCConnection(serviceName: serviceName ?? "")
        }
        connection.remoteObjectInterface = AudioDecodeServiceInterface.make()
        connection.interruptionHandler = { [weak self, weak connection] in
            self?.queue.async { if let connection { self?.fail(connection) } }
        }
        connection.invalidationHandler = { [weak self, weak connection] in
            self?.queue.async { if let connection { self?.fail(connection) } }
        }
        connection.resume()
        self.connection = connection
        return connection
    }

    private func fail(_ connection: NSXPCConnection) {
        if self.connection === connection { self.connection = nil }
        for (id, entry) in pending where entry.connection === connection {
            finish(id, .failure(.connection))
        }
        connection.invalidate()
    }

    private func finish(_ id: UUID, _ result: Result<Data, AudioDecodeClientError>) {
        guard let entry = pending.removeValue(forKey: id) else { return }
        entry.timeout.cancel()
        replyBytes -= entry.bytes
        entry.completion(result)
        scheduleIdleRelease()
    }

    private func scheduleIdleRelease() {
        idleWorkItem?.cancel()
        idleWorkItem = nil
        guard pending.isEmpty, connection != nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pending.isEmpty, let connection = self.connection else { return }
            self.idleWorkItem = nil
            self.connection = nil
            connection.invalidate()
        }
        idleWorkItem = work
        queue.asyncAfter(deadline: .now() + idleTimeout, execute: work)
    }
}
