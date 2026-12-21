import AudioDecodeCore
import Foundation
import LoomPayloadTransport
import LoomAudioPayload
import Security

public final class AudioDecodeService: NSObject, NSXPCListenerDelegate, AudioDecodeServiceProtocol {
    private let lock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]
    private var queued = 0
    private let queue = DispatchQueue(label: "org.telegram.audiodecode.service")
    private let pages = LoomPayloadPages.Store(maximumBytes: AudioDecodeServiceInterface.maximumReplyBytes, maximumTransfers: AudioDecodeServiceInterface.maximumQueuedRequests)
    private let watchdogQueue = DispatchQueue(label: "org.telegram.audiodecode.watchdog")
    private let timeout: TimeInterval
    private let limits: LoomAudioLimits
    private let requiresSandbox: Bool
    private let onTimeout: () -> Void

    public init(timeout: TimeInterval = AudioDecodeServiceInterface.serviceTimeout, limits: LoomAudioLimits = AudioDecodeServiceInterface.limits,
                requiresSandbox: Bool = true, onTimeout: @escaping () -> Void = { _exit(EXIT_FAILURE) }) {
        self.timeout = timeout
        self.limits = limits
        self.requiresSandbox = requiresSandbox
        self.onTimeout = onTimeout
        super.init()
    }

    public static func run() -> Never {
        let service = AudioDecodeService()
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) { listener.resume() }
        _exit(EXIT_FAILURE)
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        lock.lock()
        guard connections.count < AudioDecodeServiceInterface.maximumConnections else {
            lock.unlock()
            return false
        }
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        pages.add(key)
        lock.unlock()
        connection.invalidationHandler = { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.connections.removeValue(forKey: key)
            self.pages.remove(key)
            self.lock.unlock()
        }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.exportedInterface = AudioDecodeServiceInterface.make()
        connection.exportedObject = self
        connection.resume()
        return true
    }

    public func ping(reply: @escaping () -> Void) {
        queue.async(execute: reply)
    }

    public func readPayloadPage(_ request: String, index: Int32, reply: @escaping (Int32, Data?) -> Void) {
        guard let connection = NSXPCConnection.current() else { reply(index, nil); return }
        reply(index, pages.page(request, index: index, owner: ObjectIdentifier(connection)))
    }

    public func discardPayload(_ request: String) {
        guard let connection = NSXPCConnection.current() else { return }
        pages.discard(request, owner: ObjectIdentifier(connection))
    }

    public func decodeAudio(_ data: Data, fileExtension: String, request: String, reply: @escaping (Data?, String?) -> Void) {
        guard #available(macOS 10.15, *), request.utf8.count == 36,
              let connection = NSXPCConnection.current() else {
            reply(nil, AudioDecodeFailure.failed.rawValue)
            return
        }
        let owner = ObjectIdentifier(connection)
        let expiry = DispatchTime.now() + AudioDecodeServiceInterface.clientTimeout
        decodeAudio(data, fileExtension: fileExtension) { payload, error in
            guard let payload else { reply(nil, error); return }
            let metadata = self.pages.offer(payload, request: request, kind: AudioDecodeServiceInterface.payloadKind, owner: owner, deadline: expiry)
            reply(metadata, metadata == nil ? AudioDecodeFailure.busy.rawValue : nil)
        }
    }

    public func decodeAudio(_ data: Data, fileExtension: String, reply: @escaping (Data?, String?) -> Void) {
        lock.lock()
        guard queued < AudioDecodeServiceInterface.maximumQueuedRequests else {
            lock.unlock()
            reply(nil, AudioDecodeFailure.busy.rawValue)
            return
        }
        queued += 1
        lock.unlock()
        let input = data
        queue.async { [self] in
            let watchdog = DispatchWorkItem(block: onTimeout)
            watchdogQueue.asyncAfter(deadline: .now() + timeout, execute: watchdog)
            let result = autoreleasepool { perform(input, fileExtension: fileExtension) }
            watchdog.cancel()
            lock.lock()
            queued -= 1
            lock.unlock()
            switch result {
            case let .success(payload):
                reply(payload, nil)
            case let .failure(error):
                reply(nil, error.rawValue)
            }
        }
    }

    func perform(_ data: Data, fileExtension: String) -> Result<Data, AudioDecodeFailure> {
        guard !requiresSandbox || AudioDecodeSandbox.isSandboxed else { return .failure(.notSandboxed) }
        do {
            let payload = try AudioDecoder.decode(data, fileExtension: fileExtension, limits: limits)
            return .success(payload.encoded())
        } catch let error as AudioDecodeFailure {
            return .failure(error)
        } catch {
            return .failure(.failed)
        }
    }
}

enum AudioDecodeSandbox {
    static let isSandboxed: Bool = hasSandboxEntitlement && ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil && !canListUserHome

    static var hasSandboxEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) else { return false }
        return (value as? Bool) == true
    }

    static var canListUserHome: Bool {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else { return true }
        guard let directory = opendir(home) else { return false }
        closedir(directory)
        return true
    }
}
