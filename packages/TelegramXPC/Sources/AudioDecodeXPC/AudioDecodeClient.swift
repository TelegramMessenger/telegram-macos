import AudioDecodeCore
import Foundation
import LoomPayloadTransport
import LoomAudioPayload

public typealias AudioDecodeClientError = AudioDecodeCore.AudioDecodeClientError

private final class AudioDecodeXPCTransport: AudioDecodeTransport {
    let connection: NSXPCConnection
    private var onFailure: () -> Void = {}

    init(_ connection: NSXPCConnection) { self.connection = connection }

    var service: AudioDecodeServiceProtocol? {
        connection.remoteObjectProxyWithErrorHandler { [onFailure] _ in onFailure() } as? AudioDecodeServiceProtocol
    }

    func start(onFailure: @escaping () -> Void) {
        self.onFailure = onFailure
        connection.remoteObjectInterface = AudioDecodeServiceInterface.make()
        connection.interruptionHandler = onFailure
        connection.invalidationHandler = onFailure
        connection.resume()
    }

    func invalidate() { connection.invalidate() }
}

public final class AudioDecodeClient {
    public static let shared = AudioDecodeClient()

    public let serviceName: String?
    public let isAvailable: Bool
    private let limits: LoomAudioLimits
    private let requests: AudioDecodeRequests<AudioDecodeXPCTransport>
    var connection: NSXPCConnection? { requests.transport?.connection }
    var idleTimeout: TimeInterval {
        get { requests.idleTimeout }
        set { requests.idleTimeout = newValue }
    }

    public init(serviceName: String? = AudioDecodeClient.embeddedServiceName(), limits: LoomAudioLimits = AudioDecodeServiceInterface.limits) {
        self.serviceName = serviceName
        self.isAvailable = serviceName != nil
        self.limits = limits
        requests = AudioDecodeRequests { AudioDecodeXPCTransport(NSXPCConnection(serviceName: serviceName ?? "")) }
    }

    init(endpoint: NSXPCListenerEndpoint, limits: LoomAudioLimits = AudioDecodeServiceInterface.limits) {
        self.serviceName = nil
        self.isAvailable = true
        self.limits = limits
        requests = AudioDecodeRequests { AudioDecodeXPCTransport(NSXPCConnection(listenerEndpoint: endpoint)) }
    }

    public static func embeddedServiceName(in bundle: Bundle = .main) -> String? {
        let url = bundle.bundleURL.appendingPathComponent("Contents/XPCServices", isDirectory: true)
            .appendingPathComponent(AudioDecodeServiceInterface.bundleName, isDirectory: true)
        return Bundle(url: url)?.bundleIdentifier
    }

    public func decode(_ data: Data, fileExtension: String, timeout: TimeInterval = AudioDecodeServiceInterface.clientTimeout,
                       completion: @escaping (Result<Data, AudioDecodeClientError>) -> Void) {
        guard #available(macOS 10.15, *), isAvailable else { return completion(.failure(.unavailable)) }
        guard fileExtension.utf8.count <= 8, LoomAudioContainer(fileExtension: fileExtension) != nil else {
            return completion(.failure(.rejected(.unsupported)))
        }
        guard !data.isEmpty, data.count <= limits.maxFileBytes else { return completion(.failure(.rejected(.tooLarge))) }
        requests.begin(timeout: timeout, completion: completion) { [weak requests, limits] transport, id in
            guard let service = transport.service else { return false }
            let request = id.uuidString
            service.decodeAudio(data, fileExtension: fileExtension.lowercased(), request: request) { header, error in
                requests?.queue.async {
                    guard let requests, requests.isPending(id) else { service.discardPayload(request); return }
                    if header == nil, let error, error.utf8.count <= AudioDecodeServiceInterface.maximumErrorBytes {
                        requests.finish(id, .failure(.rejected(AudioDecodeFailure(rawValue: error) ?? .failed)))
                        return
                    }
                    guard error == nil, let header,
                          let receiver = try? LoomPayloadPages.Receiver(header: header, request: request,
                                                                       kind: AudioDecodeServiceInterface.payloadKind,
                                                                       maximumBytes: limits.maxPayloadBytes) else {
                        service.discardPayload(request)
                        requests.finish(id, .failure(.invalidReply))
                        return
                    }
                    guard requests.reserve(receiver.declaredBytes, for: id) else {
                        service.discardPayload(request)
                        requests.finish(id, .failure(.rejected(.busy)))
                        return
                    }
                    receiver.fetch(request: request, service: service, on: requests.queue,
                                   isActive: { [weak requests] in requests?.isPending(id) == true }) { [weak requests] result in
                        if let payload = try? result.get(), (try? LoomAudioPayload.validateEncoded(payload, limits: limits)) != nil {
                            requests?.finish(id, .success(payload))
                        } else {
                            requests?.finish(id, .failure(.invalidReply))
                        }
                    }
                }
            }
            return true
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
}
