import Foundation

public enum UnixSocketClient {
    public static func request(socket path: String, method: String, path target: String, json: [String: Any]?, timeout: Int = 600, onBody: ((Data) -> Void)? = nil) throws -> HTTPResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentLinkError.transport("socket() failed") }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw AgentLinkError.transport("socket path is too long")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            throw AgentLinkError.notConnected
        }
        var readTimeout = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &readTimeout, socklen_t(MemoryLayout<timeval>.size))
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        var head = "\(method) \(target) HTTP/1.1\r\nHost: agent-harness\r\nConnection: close\r\n"
        if let body {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        let writer = SocketWriter(fd: fd)
        writer.write(Data(head.utf8))
        if let body {
            writer.write(body)
        }
        let reader = HTTPRequestReader(source: FileDescriptorSource(fd: fd))
        if let onBody {
            return try reader.readResponse(streaming: onBody)
        }
        return try reader.readResponse()
    }
}
