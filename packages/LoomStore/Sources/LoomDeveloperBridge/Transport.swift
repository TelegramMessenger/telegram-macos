import DeveloperSocket
import Dispatch
import Foundation

public final class DeveloperSocket {
    public private(set) var descriptor: Int32

    public init?(path: String, listening: Bool) {
        let fd = path.withCString { loom_developer_socket_open($0, listening) }
        guard fd >= 0 else { return nil }
        descriptor = fd
    }

    public func listen() -> Bool {
        loom_developer_socket_listen(descriptor)
    }

    public func invalidate() {
        if descriptor >= 0 {
            loom_file_close(descriptor)
            descriptor = -1
        }
    }

    deinit {
        if descriptor >= 0 { loom_file_close(descriptor) }
    }
}

public enum DeveloperEndpoint {
    private static var name: String {
        guard let profile = ProcessInfo.processInfo.environment["TG_ISOLATED_PROFILE"], !profile.isEmpty else { return "LoomDev" }
        return "LoomDev-" + profile.utf8.prefix(32).map { (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) ? String(UnicodeScalar($0)) : "_" }.joined()
    }

    public static func supportFolder() throws -> URL {
        let support: URL
        if let found = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            support = found
        } else {
            #if os(Linux)
            if let xdg = ProcessInfo.processInfo.environment["XDG_DATA_HOME"], !xdg.isEmpty {
                support = URL(fileURLWithPath: xdg, isDirectory: true)
            } else {
                support = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share", isDirectory: true)
            }
            #elseif os(Windows)
            if let appData = ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? ProcessInfo.processInfo.environment["APPDATA"], !appData.isEmpty {
                support = URL(fileURLWithPath: appData, isDirectory: true)
            } else {
                throw DeveloperBridgeError("unavailable", "The app support folder is unavailable.")
            }
            #else
            throw DeveloperBridgeError("unavailable", "The app support folder is unavailable.")
            #endif
        }
        return support.resolvingSymlinksInPath()
    }

    public static func server() throws -> URL {
        try supportFolder().appendingPathComponent("Telegram").appendingPathComponent(name).appendingPathComponent("s")
    }

    public static func candidates() -> [URL] {
        (try? server()).map { [$0] } ?? []
    }
}

enum DeveloperIO {
    static let unavailable = DeveloperBridgeError("unavailable", "Telegram isn't running, or AI tools are off. Open Telegram, turn on Allow AI Tools in Settings > General > Connect AI Tools, and try again.")

    static func configure(_ fd: Int32) throws {
        guard loom_developer_socket_configure(fd) else { throw unavailable }
    }

    static func sameUser(_ fd: Int32) -> Bool {
        loom_developer_socket_same_user(fd)
    }

    private static func check(_ transfer: LoomTransfer, closed: DeveloperBridgeError) throws {
        if transfer == LoomTransferTimedOut { throw DeveloperBridgeError("timeout", "The bridge timed out.") }
        if transfer != LoomTransferDone { throw closed }
    }

    static func readFrame(_ fd: Int32, timeout: TimeInterval) throws -> Data {
        let until = ProcessInfo.processInfo.systemUptime + timeout
        var frame = DeveloperFrame()
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            var count = 0
            try check(loom_developer_read(fd, &buffer, buffer.count, &count, until - ProcessInfo.processInfo.systemUptime),
                      closed: DeveloperBridgeError("invalid_frame", "Connection closed before the newline."))
            if let line = try frame.append(Data(buffer.prefix(count))) { return line }
        }
    }

    static func write(_ data: Data, fd: Int32, socket: Bool = false) throws {
        var offset = data.startIndex
        let until = ProcessInfo.processInfo.systemUptime + 10
        while offset < data.endIndex {
            let bytes = Array(data[offset..<min(offset + 32768, data.endIndex)])
            try check(loom_developer_write(fd, bytes, bytes.count, socket, until - ProcessInfo.processInfo.systemUptime), closed: unavailable)
            offset += bytes.count
        }
    }
}

public final class DeveloperInput {
    private let handle: FileHandle
    private var buffer = [UInt8](repeating: 0, count: 32768)

    public init(_ handle: FileHandle) { self.handle = handle }

    public func next() -> Data? {
        #if os(Windows)
        let data = handle.availableData
        return data.isEmpty ? nil : data
        #else
        var count = 0
        guard loom_developer_read(handle.fileDescriptor, &buffer, buffer.count, &count, .infinity) == LoomTransferDone else { return nil }
        return Data(buffer.prefix(count))
        #endif
    }
}

public enum DeveloperConnection {
    public static func call(_ request: DeveloperRequest, endpoints: [URL] = DeveloperEndpoint.candidates()) throws -> Any {
        let bytes = try JSONEncoder().encode(request)
        guard bytes.count <= DeveloperWire.frameLimit else { throw DeveloperBridgeError("too_large", "Frame exceeds 8 MiB.") }
        for url in endpoints {
            var info = LoomFileInfo()
            guard loom_file_info_at(-1, url.path, &info), info.kind == LoomFileSocket, info.owned,
                  info.permissions == 0o600, let connection = DeveloperSocket(path: url.path, listening: false) else { continue }
            return try withExtendedLifetime(connection) {
                let fd = connection.descriptor
                guard DeveloperIO.sameUser(fd) else { throw DeveloperIO.unavailable }
                try DeveloperIO.configure(fd)
                var writeError: Error?
                do { try DeveloperIO.write(bytes + [10], fd: fd, socket: true) } catch { writeError = error }
                let deadline: TimeInterval = request.method == "pair" || request.method == "open_folder" ? 120 : 60
                let reply: Data
                do { reply = try DeveloperIO.readFrame(fd, timeout: writeError == nil ? deadline : 1) }
                catch { throw writeError ?? error }
                guard let response = try JSONSerialization.jsonObject(with: reply) as? [String: Any],
                      response["v"] as? Int == 1, response["id"] as? String == request.id || response["id"] is NSNull else { throw DeveloperIO.unavailable }
                if let error = response["error"] as? [String: String] {
                    throw DeveloperBridgeError(error["code"] ?? "error", error["message"] ?? "Bridge request failed.")
                }
                guard response["id"] as? String == request.id, response["ok"] as? Bool == true, let result = response["result"] else { throw DeveloperIO.unavailable }
                return result
            }
        }
        throw DeveloperIO.unavailable
    }
}

#if !APP_STORE
public final class DeveloperListener {
    public typealias Handler = (Data, @escaping ([String: Any]) -> Void) -> Void

    private let folder: DeveloperDirectory
    private var socket: DeveloperSocket?
    private let lock: Int32
    #if os(Windows)
    private var stopEvent: Int64 = 0
    private let acceptGroup = DispatchGroup()
    #else
    private var source: DispatchSourceRead?
    #endif
    private var peers = Set<Int32>()
    private var active = false
    private let url: URL
    private let identity: String
    private let handle: Handler

    public init(url: URL, handle: @escaping Handler) throws {
        folder = try DeveloperDirectory.privateFolder(url.deletingLastPathComponent())
        lock = loom_file_lock(folder.fd, ".lock", false)
        guard lock >= 0 else { throw DeveloperIO.unavailable }
        self.handle = handle
        var info = LoomFileInfo()
        self.url = url
        if loom_file_info_at(-1, url.path, &info), info.kind != LoomFileMissing {
            guard let previous = try? folder.read(".socket-id", limit: 128),
                  Self.unlinkSocket(url, identity: String(decoding: previous, as: UTF8.self)) else {
                loom_file_close(lock)
                throw DeveloperIO.unavailable
            }
        }
        guard let server = DeveloperSocket(path: url.path, listening: true),
              loom_file_info_at(-1, url.path, &info), info.kind == LoomFileSocket else { loom_file_close(lock); throw DeveloperIO.unavailable }
        identity = Self.identity(info)
        socket = server
        #if os(Windows)
        let event = loom_developer_event_create()
        guard event != 0 else {
            server.invalidate()
            _ = Self.unlinkSocket(url, identity: identity)
            loom_file_close(lock)
            throw DeveloperIO.unavailable
        }
        stopEvent = event
        do {
            try folder.write(".socket-id", bytes: Data(identity.utf8), preservePermissions: false)
            try DeveloperIO.configure(server.descriptor)
            guard loom_file_set_permissions_at(url.path, 0o600), server.listen() else { throw DeveloperIO.unavailable }
        } catch {
            loom_developer_event_close(event)
            stopEvent = 0
            server.invalidate()
            _ = Self.unlinkSocket(url, identity: identity)
            loom_file_close(lock)
            throw error
        }
        active = true
        let serverDescriptor = server.descriptor
        acceptGroup.enter()
        DispatchQueue.global(qos: .utility).async { [weak self, acceptGroup] in
            defer { acceptGroup.leave() }
            while true {
                let fd = loom_developer_socket_accept_wait(serverDescriptor, event)
                guard fd >= 0 else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self else {
                        loom_file_close(fd)
                        return
                    }
                    self.handlePeer(fd)
                }
            }
        }
        #else
        let monitor: Int32
        do {
            try folder.write(".socket-id", bytes: Data(identity.utf8), preservePermissions: false)
            try DeveloperIO.configure(server.descriptor)
            guard loom_file_set_permissions_at(url.path, 0o600), server.listen() else { throw DeveloperIO.unavailable }
            monitor = loom_file_duplicate(server.descriptor)
            guard monitor >= 0 else { throw DeveloperIO.unavailable }
        } catch {
            server.invalidate()
            _ = Self.unlinkSocket(url, identity: identity)
            loom_file_close(lock)
            throw error
        }
        active = true
        let source = DispatchSource.makeReadSource(fileDescriptor: monitor, queue: .main)
        source.setCancelHandler { loom_file_close(monitor) }
        self.source = source
        source.setEventHandler { [weak self] in self?.acceptPeer() }
        source.resume()
        #endif
    }

    private static func identity(_ info: LoomFileInfo) -> String {
        "\(info.device):\(info.inode)"
    }

    private static func unlinkSocket(_ url: URL, identity: String) -> Bool {
        var info = LoomFileInfo()
        return loom_file_info_at(-1, url.path, &info) && info.kind == LoomFileSocket && info.owned
            && Self.identity(info) == identity && loom_file_remove(-1, url.path)
    }

    private static let busy = Array((try? DeveloperWire.encode(DeveloperWire.failure(id: nil, DeveloperBridgeError("busy", "The bridge is busy.")))) ?? Data())

    #if !os(Windows)
    private func acceptPeer() {
        guard active, let server = socket else { return }
        let fd = loom_developer_socket_accept(server.descriptor)
        guard fd >= 0 else { return }
        handlePeer(fd)
    }
    #endif

    private func handlePeer(_ fd: Int32) {
        guard active else { loom_file_close(fd); return }
        guard DeveloperIO.sameUser(fd), (try? DeveloperIO.configure(fd)) != nil else { loom_file_close(fd); return }
        guard peers.count < 4 else {
            #if os(Windows)
            DispatchQueue.global(qos: .utility).async {
                _ = loom_developer_write(fd, Self.busy, Self.busy.count, true, 0.01)
                loom_developer_socket_close_after_send(fd)
            }
            #else
            _ = loom_developer_write(fd, Self.busy, Self.busy.count, true, 0.01)
            loom_file_close(fd)
            #endif
            return
        }
        peers.insert(fd)
        DispatchQueue.global(qos: .utility).async {
            let request = Result { try DeveloperIO.readFrame(fd, timeout: 3) }
            DispatchQueue.main.async {
                guard self.active else { self.finish(fd); return }
                switch request {
                case let .success(bytes):
                    self.handle(bytes) { response in self.reply(response, to: fd) }
                case let .failure(error):
                    self.reply(DeveloperWire.failure(id: nil, error), to: fd)
                }
            }
        }
    }

    private func reply(_ response: [String: Any], to fd: Int32) {
        guard peers.contains(fd) else { return }
        guard active else { finish(fd); return }
        DispatchQueue.global(qos: .utility).async {
            let bytes: Data?
            do { bytes = try DeveloperWire.encode(response) }
            catch { bytes = try? DeveloperWire.encode(DeveloperWire.failure(id: response["id"] as? String, error)) }
            if let bytes { try? DeveloperIO.write(bytes, fd: fd, socket: true) }
            DispatchQueue.main.async { self.finish(fd) }
        }
    }

    private func finish(_ fd: Int32) {
        if peers.remove(fd) != nil { loom_file_close(fd) }
    }

    public func stop() {
        guard active else { return }
        active = false
        peers.forEach(loom_developer_socket_shutdown)
        #if os(Windows)
        if stopEvent != 0 {
            loom_developer_event_signal(stopEvent)
            acceptGroup.wait()
            loom_developer_event_close(stopEvent)
            stopEvent = 0
        }
        #else
        source?.cancel()
        source = nil
        #endif
        socket?.invalidate()
        _ = Self.unlinkSocket(url, identity: identity)
        try? folder.remove(".socket-id")
        loom_file_close(lock)
        socket = nil
    }

    deinit { stop() }
}
#endif
