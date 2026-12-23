#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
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
            close(descriptor)
            descriptor = -1
        }
    }

    deinit {
        if descriptor >= 0 { close(descriptor) }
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

    private static func ready(_ fd: Int32, _ events: Int16, until: TimeInterval) throws {
        var item = pollfd(fd: fd, events: events, revents: 0)
        while true {
            let remaining = until - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { break }
            let status = poll(&item, 1, Int32(ceil(remaining * 1000)))
            if status > 0 { return }
            if status == 0 || errno != EINTR { break }
        }
        throw DeveloperBridgeError("timeout", "The bridge timed out.")
    }

    static func readFrame(_ fd: Int32, timeout: TimeInterval) throws -> Data {
        let until = ProcessInfo.processInfo.systemUptime + timeout
        var frame = DeveloperFrame()
        var buffer = [UInt8](repeating: 0, count: 32768)
        while true {
            try ready(fd, Int16(POLLIN), until: until)
            let count = read(fd, &buffer, buffer.count)
            if count < 0 && [EINTR, EAGAIN].contains(errno) { continue }
            guard count > 0 else { throw DeveloperBridgeError("invalid_frame", "Connection closed before the newline.") }
            if let line = try frame.append(Data(buffer.prefix(count))) { return line }
        }
    }

    static func write(_ data: Data, fd: Int32, socket: Bool = false) throws {
        var offset = data.startIndex
        let until = ProcessInfo.processInfo.systemUptime + 10
        while offset < data.endIndex {
            if socket { try ready(fd, Int16(POLLOUT), until: until) }
            let bytes = Array(data[offset..<min(offset + 32768, data.endIndex)])
            let count = loom_developer_socket_write(fd, bytes, bytes.count, socket)
            if count < 0 && [EINTR, EAGAIN].contains(errno) { continue }
            guard count > 0 else { throw unavailable }
            offset += count
        }
    }
}

public enum DeveloperConnection {
    public static func call(_ request: DeveloperRequest, endpoints: [URL] = DeveloperEndpoint.candidates()) throws -> Any {
        let bytes = try JSONEncoder().encode(request)
        guard bytes.count <= DeveloperWire.frameLimit else { throw DeveloperBridgeError("too_large", "Frame exceeds 8 MiB.") }
        for url in endpoints {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid(),
                  info.st_mode & 0o777 == 0o600, let connection = DeveloperSocket(path: url.path, listening: false) else { continue }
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
    private var source: DispatchSourceRead?
    private var peers = Set<Int32>()
    private var active = false
    private let url: URL
    private let identity: String
    private let handle: Handler

    public init(url: URL, handle: @escaping Handler) throws {
        folder = try DeveloperDirectory.privateFolder(url.deletingLastPathComponent())
        lock = openat(folder.fd, ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard lock >= 0 else { throw DeveloperIO.unavailable }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { close(lock); throw DeveloperIO.unavailable }
        self.handle = handle
        var info = stat()
        self.url = url
        if lstat(url.path, &info) == 0 {
            guard let previous = try? folder.read(".socket-id", limit: 128),
                  Self.unlinkSocket(url, identity: String(decoding: previous, as: UTF8.self)) else {
                close(lock)
                throw DeveloperIO.unavailable
            }
        }
        guard let server = DeveloperSocket(path: url.path, listening: true),
              lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFSOCK else { close(lock); throw DeveloperIO.unavailable }
        identity = Self.identity(info)
        socket = server
        let monitor: Int32
        do {
            try folder.write(".socket-id", bytes: Data(identity.utf8), preservePermissions: false)
            try DeveloperIO.configure(server.descriptor)
            guard chmod(url.path, 0o600) == 0, server.listen() else { throw DeveloperIO.unavailable }
            monitor = fcntl(server.descriptor, F_DUPFD_CLOEXEC, 0)
            guard monitor >= 0 else { throw DeveloperIO.unavailable }
        } catch {
            server.invalidate()
            _ = Self.unlinkSocket(url, identity: identity)
            close(lock)
            throw error
        }
        active = true
        let source = DispatchSource.makeReadSource(fileDescriptor: monitor, queue: .main)
        source.setCancelHandler { close(monitor) }
        self.source = source
        source.setEventHandler { [weak self] in self?.acceptPeer() }
        source.resume()
    }

    private static func identity(_ info: stat) -> String {
        "\(info.st_dev):\(info.st_ino)"
    }

    private static func unlinkSocket(_ url: URL, identity: String) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFSOCK && info.st_uid == geteuid()
            && Self.identity(info) == identity && unlink(url.path) == 0
    }

    private static let busy = Array((try? DeveloperWire.encode(DeveloperWire.failure(id: nil, DeveloperBridgeError("busy", "The bridge is busy.")))) ?? Data())

    private func acceptPeer() {
        guard active, let server = socket else { return }
        let fd = accept(server.descriptor, nil, nil)
        guard fd >= 0 else { return }
        guard DeveloperIO.sameUser(fd), (try? DeveloperIO.configure(fd)) != nil else { close(fd); return }
        guard peers.count < 4 else {
            _ = loom_developer_socket_write(fd, Self.busy, Self.busy.count, true)
            close(fd)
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
        if peers.remove(fd) != nil { close(fd) }
    }

    public func stop() {
        guard active else { return }
        active = false
        peers.forEach { _ = shutdown($0, Int32(SHUT_RDWR)) }
        source?.cancel()
        source = nil
        socket?.invalidate()
        _ = Self.unlinkSocket(url, identity: identity)
        try? folder.remove(".socket-id")
        close(lock)
        socket = nil
    }

    deinit { stop() }
}
#endif
