import Foundation
import Security
import LiveCaptions
import LiveCaptionsCore

public final class LiveCaptionsService: NSObject, NSXPCListenerDelegate {
    public static func run() -> Never {
        let service = LiveCaptionsService()
        _ = LiveCaptionsSandbox.isSandboxed
        let listener = NSXPCListener.service()
        listener.delegate = service
        withExtendedLifetime(service) {
            listener.resume()
        }
        exit(EXIT_FAILURE)
    }

    public var requiresSandbox = true
    private let connectionsLock = NSLock()
    private var connections: [ObjectIdentifier: NSXPCConnection] = [:]

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = LiveCaptionsXPCInterface.service()
        connection.remoteObjectInterface = LiveCaptionsXPCInterface.client()
        let session = LiveCaptionsServiceSession(sandboxed: !requiresSandbox || LiveCaptionsSandbox.isSandboxed)
        session.connection = connection
        connection.exportedObject = session
        let key = ObjectIdentifier(connection)
        connectionsLock.lock()
        connections[key] = connection
        connectionsLock.unlock()
        connection.invalidationHandler = { [weak session, weak self] in
            session?.closeAll()
            self?.connectionsLock.lock()
            self?.connections.removeValue(forKey: key)
            self?.connectionsLock.unlock()
        }
        connection.interruptionHandler = { [weak session] in
            session?.closeAll()
        }
        connection.resume()
        return true
    }
}

final class LiveCaptionsServiceSession: NSObject, LiveCaptionsServiceXPC {
    private final class Stream {
        let session: CaptionSession
        let queue: DispatchQueue

        init(session: CaptionSession, queue: DispatchQueue) {
            self.session = session
            self.queue = queue
        }
    }

    weak var connection: NSXPCConnection?
    private let sandboxed: Bool
    private let lock = NSLock()
    private var models: CaptionModels?
    private var streams: [Int64: Stream] = [:]

    init(sandboxed: Bool) {
        self.sandboxed = sandboxed
    }

    func ping(reply: @escaping (Bool) -> Void) {
        reply(sandboxed)
    }

    func load(_ recognizer: FileHandle, voiceDetector: FileHandle, threads: Int32, reply: @escaping (String?, [String]) -> Void) {
        guard sandboxed else {
            reply("the service is not sandboxed", [])
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            guard let asr = LiveCaptionsServiceSession.read(recognizer, limit: LiveCaptionsXPCInterface.maximumModelBytes), let vad = LiveCaptionsServiceSession.read(voiceDetector, limit: LiveCaptionsXPCInterface.maximumVoiceDetectorBytes) else {
                reply("the model file can't be read", [])
                return
            }
            do {
                let loaded = try CaptionModels(recognizer: asr, voiceDetector: vad, threads: Int(min(max(threads, 1), LiveCaptionsXPCInterface.maximumThreads)))
                self.lock.lock()
                self.streams.removeAll()
                self.models = loaded
                self.lock.unlock()
                reply(nil, loaded.languages)
            } catch let CaptionRecognizerError.loadFailed(reason) {
                reply(reason.isEmpty ? "the model didn't load" : "the model didn't load: \(reason)", [])
            } catch {
                reply("the model didn't load", [])
            }
        }
    }

    func open(_ stream: Int64, languages: String, reply: @escaping (Bool) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard let models, languages.utf8.count <= LiveCaptionsXPCInterface.maximumLanguagesLength, streams[stream] != nil || streams.count < LiveCaptionsXPCInterface.maximumStreams else {
            reply(false)
            return
        }
        let codes = languages.split(separator: ",").map(String.init).filter { models.languages.contains($0) }
        guard !codes.isEmpty, let session = CaptionSession(models: models, languages: codes) else {
            reply(false)
            return
        }
        streams[stream] = Stream(session: session, queue: DispatchQueue(label: "LiveCaptionsService.stream.\(stream)", qos: .userInitiated))
        reply(true)
    }

    func append(_ stream: Int64, samples: Data) {
        lock.lock()
        let current = streams[stream]
        lock.unlock()
        guard let current, let decoded = LiveCaptionsXPCInterface.decode(samples), !decoded.isEmpty else {
            return
        }
        current.queue.async { [weak self] in
            let json = current.session.pushRaw(decoded)
            self?.deliver(stream, json: json)
        }
    }

    func decodeOrdered(_ stream: Int64, samples: Data, reply: @escaping (Data?) -> Void) {
        lock.lock()
        let current = streams[stream]
        lock.unlock()
        guard let current, let decoded = LiveCaptionsXPCInterface.decode(samples), !decoded.isEmpty else {
            reply(nil)
            return
        }
        current.queue.async {
            reply(current.session.pushRaw(decoded))
        }
    }

    func finishOrdered(_ stream: Int64, reply: @escaping (Data?) -> Void) {
        lock.lock()
        let current = streams.removeValue(forKey: stream)
        lock.unlock()
        guard let current else {
            reply(nil)
            return
        }
        current.queue.async {
            reply(current.session.finishRaw())
        }
    }

    func close(_ stream: Int64, reply: @escaping () -> Void) {
        lock.lock()
        let current = streams.removeValue(forKey: stream)
        lock.unlock()
        guard let current else {
            reply()
            return
        }
        current.queue.async { [weak self] in
            self?.deliver(stream, json: current.session.finishRaw())
            reply()
        }
    }

    func closeAll() {
        lock.lock()
        streams.removeAll()
        models = nil
        lock.unlock()
    }

    private func deliver(_ stream: Int64, json: Data) {
        guard !json.isEmpty, let client = connection?.remoteObjectProxy as? LiveCaptionsClientXPC else {
            return
        }
        client.events(stream, json: json)
    }

    static func read(_ handle: FileHandle, limit: Int) -> [UInt8]? {
        defer {
            if #available(macOS 10.15, *) {
                try? handle.close()
            } else {
                handle.closeFile()
            }
        }
        let descriptor = handle.fileDescriptor
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= off_t(limit) else {
            return nil
        }
        let size = Int(info.st_size)
        var bytes = [UInt8](repeating: 0, count: size)
        var rest: [UInt8] = []
        var filled = 0
        while filled < size {
            let read: Int
            if filled == 0 {
                read = pread(descriptor, &bytes, size, 0)
            } else {
                let wanted = min(size - filled, 4 * 1024 * 1024)
                if rest.count != wanted {
                    rest = [UInt8](repeating: 0, count: wanted)
                }
                read = pread(descriptor, &rest, wanted, off_t(filled))
                if read > 0 {
                    bytes.replaceSubrange(filled ..< filled + read, with: rest[0 ..< read])
                }
            }
            if read < 0 && errno == EINTR { continue }
            guard read > 0 else { return nil }
            filled += read
        }
        return bytes
    }
}

enum LiveCaptionsSandbox {
    static let isSandboxed: Bool = {
        return hasSandboxEntitlement && hasContainer && !canListUserHome
    }()

    static var hasSandboxEntitlement: Bool {
        guard let task = SecTaskCreateFromSelf(nil), let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) else {
            return false
        }
        return (value as? Bool) == true
    }

    static var hasContainer: Bool {
        return ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    }

    static var canListUserHome: Bool {
        guard let entry = getpwuid(getuid()), let home = entry.pointee.pw_dir else {
            return true
        }
        guard let directory = opendir(home) else {
            return false
        }
        closedir(directory)
        return true
    }
}
