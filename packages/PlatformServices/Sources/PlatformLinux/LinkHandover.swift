#if os(Linux)
import Foundation
import PlatformServices

#if canImport(Musl)
private let clientFlags = SOCK_CLOEXEC | SOCK_NONBLOCK, packetSocket = SOCK_SEQPACKET | clientFlags
#else
private let clientFlags = Int32(SOCK_CLOEXEC.rawValue | SOCK_NONBLOCK.rawValue), packetSocket = Int32(SOCK_SEQPACKET.rawValue) | clientFlags
@_silgen_name("accept4") private func accept4(_ socket: Int32, _ address: OpaquePointer?, _ length: OpaquePointer?, _ flags: Int32) -> Int32
#endif

public final class LinkHandover {
    private let arrivals: DispatchSourceRead

    public init?(folder: String, received: @escaping ([String]) -> Void, receivedFiles: (([String]) -> Void)? = nil, receivedToken: ((String) -> Void)? = nil) {
        guard let place = HandoverSocket(folder: folder), place.listens() else { return nil }
        let queue = DispatchQueue(label: "LinkHandover")
        arrivals = DispatchSource.makeReadSource(fileDescriptor: place.socket.number, queue: queue)
        arrivals.setEventHandler {
            guard let client = place.nextClient() else {
                usleep(100_000)
                return
            }
            guard HandoverSocket.isSameUser(client) else { return }
            let message = DispatchSource.makeReadSource(fileDescriptor: client.number, queue: queue)
            message.setEventHandler {
                message.cancel()
                guard let bytes = try? client.read(upTo: HandoverSocket.limit + 1, for: 0), bytes.count <= HandoverSocket.limit else { return }
                let isFiles = bytes.starts(with: Array(PlatformShareMessage.head.utf8))
                let files = isFiles ? PlatformShareMessage.decode(Array(bytes)) : nil
                if isFiles, files == nil || receivedFiles == nil { return }
                let fields = isFiles ? [] : bytes.split(separator: 0).map { String(decoding: $0, as: UTF8.self) }
                let links = fields.filter { !$0.hasPrefix(Self.tokenMark) }
                let token = fields.first { $0.hasPrefix(Self.tokenMark) }.map { String($0.dropFirst(Self.tokenMark.count)) }
                DispatchQueue.main.async {
                    guard (try? client.read(upTo: 1, for: 0) == nil) == true else { return }
                    if let token, Self.isToken(token) { receivedToken?(token) }
                    if let files, let receivedFiles { receivedFiles(files) } else { received(links) }
                    _ = HandoverSocket.write([1], to: client)
                }
            }
            message.resume()
            queue.asyncAfter(deadline: .now() + 2) { message.cancel() }
        }
        arrivals.resume()
    }

    private static let tokenMark = "activation-token:", tokenLimit = 1024

    private static func isToken(_ token: String) -> Bool {
        !token.isEmpty && token.utf8.count <= tokenLimit && !token.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    public static func startupToken(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        ["XDG_ACTIVATION_TOKEN", "DESKTOP_STARTUP_ID"].lazy.compactMap { environment[$0] }.first(where: isToken)
    }

    public static func send(_ links: [String], to folder: String, token: String? = startupToken(), within seconds: TimeInterval = 2) -> Bool {
        let fields = links + (token.map { [tokenMark + $0] } ?? [])
        return deliver([UInt8](("\0" + fields.joined(separator: "\0")).utf8), to: folder, within: seconds)
    }

    public static func sendFiles(_ paths: [String], to folder: String, within seconds: TimeInterval = 2) -> PlatformShareDelivery {
        switch PlatformShareMessage.encode(paths) {
        case let .failure(refusal): return .refused(refusal)
        case let .success(message): return deliver(message, to: folder, within: seconds) ? .delivered : .noAnswer
        }
    }

    private static func deliver(_ message: [UInt8], to folder: String, within seconds: TimeInterval) -> Bool {
        let end = ProcessInfo.processInfo.systemUptime + seconds
        var left: TimeInterval { max(0, end - ProcessInfo.processInfo.systemUptime) }
        while left > 0 {
            if let place = HandoverSocket(folder: folder), place.connects(), HandoverSocket.isSameUser(place.socket), HandoverSocket.write(message, to: place.socket) {
                do { if try place.socket.read(upTo: 1, for: left + 14 * seconds) != nil { return true } } catch {}
            }
            usleep(20_000)
        }
        return false
    }
}

final class HandoverSocket {
    static let name = "links.socket", limit = 65536
    let socket: LinuxDescriptor, folder: LinuxDescriptor
    private let path: String

    init?(folder: String) {
        path = folder + "/" + Self.name
        self.folder = LinuxDescriptor(open(folder, O_RDONLY | O_DIRECTORY | O_CLOEXEC))
        socket = LinuxDescriptor(Foundation.socket(AF_UNIX, packetSocket, 0))
        guard self.folder.number >= 0, socket.number >= 0 else { return nil }
    }

    func listens() -> Bool {
        unlink(path)
        return bind(socket.number, address, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 && listen(socket.number, 16) == 0
    }

    func connects() -> Bool { connect(socket.number, address, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0 }

    func nextClient() -> LinuxDescriptor? {
        Optional(accept4(socket.number, nil, nil, clientFlags)).flatMap { $0 >= 0 ? LinuxDescriptor($0) : nil }
    }

    static func isSameUser(_ socket: LinuxDescriptor) -> Bool {
        var processUserGroup = [uid_t](repeating: .max, count: 3), size = socklen_t(12)
        return getsockopt(socket.number, SOL_SOCKET, SO_PEERCRED, &processUserGroup, &size) == 0 && processUserGroup[1] == geteuid()
    }

    static func write(_ bytes: [UInt8], to socket: LinuxDescriptor) -> Bool { send(socket.number, bytes, bytes.count, Int32(MSG_NOSIGNAL)) == bytes.count }

    private var address: [sockaddr] { Self.address(of: "/proc/self/fd/\(folder.number)/\(Self.name)") }

    static func address(of path: String) -> [sockaddr] {
        let name = [UInt8](path.utf8.prefix(107)), bytes = name + [UInt8](repeating: 0, count: 110 - name.count)
        let first = Self.part(sa_family_t(AF_UNIX), bytes[..<14])
        return [first] + stride(from: 14, to: 110, by: 16).map {
            Self.part(sa_family_t(littleEndian: sa_family_t(bytes[$0]) | sa_family_t(bytes[$0 + 1]) << 8), bytes[($0 + 2) ..< ($0 + 16)])
        }
    }

    private static func part(_ family: sa_family_t, _ bytes: ArraySlice<UInt8>) -> sockaddr {
        let c = bytes.map { CChar(truncatingIfNeeded: $0) }
        return sockaddr(sa_family: family, sa_data: (c[0], c[1], c[2], c[3], c[4], c[5], c[6], c[7], c[8], c[9], c[10], c[11], c[12], c[13]))
    }
}
#endif
