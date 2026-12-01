import Foundation

public struct DictatorResponse {
    public let status: Int
    public let body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }

    public var json: [String: Any] {
        return (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
    }

    public var error: String? {
        return json["error"] as? String
    }
}

public enum DictatorClientError: Error, Equatable {
    case notRunning(String)
    case transport(String)

    public var message: String {
        switch self {
        case let .notRunning(path):
            return "Dictator isn't running (no answer on \(path)). Start it with: dictator launch"
        case let .transport(text):
            return "couldn't talk to Dictator: \(text)"
        }
    }
}

public protocol DictatorTransport {
    func send(method: String, path: String, json: [String: Any]?) throws -> DictatorResponse
}

public struct DictatorSocket: DictatorTransport {
    public let path: String
    public var timeout: Int

    public init(path: String = DictatorSocket.defaultPath(), timeout: Int = 60) {
        self.path = path
        self.timeout = timeout
    }

    public static func defaultPath(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        #if DEBUG
        if let socket = environment["DICTATOR_SOCKET"], !socket.isEmpty {
            return socket
        }
        if let home = environment["AGENT_HARNESS_HOME"], !home.isEmpty {
            return URL(fileURLWithPath: home).appendingPathComponent("agent.sock").path
        }
        #endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("AgentHarness/agent.sock").path
    }

    public func send(method: String, path target: String, json: [String: Any]?) throws -> DictatorResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw DictatorClientError.transport("socket() failed")
        }
        defer { close(fd) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
            throw DictatorClientError.transport("socket path is too long")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            throw DictatorClientError.notRunning(path)
        }
        var wait = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) } ?? Data()
        var head = "\(method) \(target) HTTP/1.1\r\nHost: dictator\r\nConnection: close\r\n"
        if json != nil {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        let request = Data(head.utf8) + body
        try request.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                guard written > 0 else {
                    throw DictatorClientError.transport("write failed")
                }
                offset += written
            }
        }
        var received = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                received.append(buffer, count: count)
                if let response = DictatorSocket.complete(received) {
                    return response
                }
            } else if count == 0 {
                break
            } else {
                throw DictatorClientError.transport(errno == EAGAIN ? "Dictator didn't answer in \(timeout) s" : String(cString: strerror(errno)))
            }
        }
        guard let response = DictatorSocket.parse(received) else {
            throw DictatorClientError.transport("malformed answer")
        }
        return response
    }

    static func complete(_ data: Data) -> DictatorResponse? {
        guard let (status, headers, body) = split(data), let length = headers["content-length"].flatMap(Int.init), body.count >= length else {
            return nil
        }
        return DictatorResponse(status: status, body: body.prefix(length))
    }

    public static func parse(_ data: Data) -> DictatorResponse? {
        guard let (status, headers, body) = split(data) else {
            return nil
        }
        if let length = headers["content-length"].flatMap(Int.init) {
            return DictatorResponse(status: status, body: body.prefix(length))
        }
        if headers["transfer-encoding"]?.lowercased() == "chunked" {
            return DictatorResponse(status: status, body: dechunk(body))
        }
        return DictatorResponse(status: status, body: body)
    }

    static func split(_ data: Data) -> (Int, [String: String], Data)? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            return nil
        }
        let head = String(decoding: data[data.startIndex ..< end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let statusLine = lines.removeFirst().split(separator: " ")
        guard statusLine.count >= 2, let status = Int(statusLine[1]) else {
            return nil
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return (status, headers, Data(data[end.upperBound...]))
    }

    static func dechunk(_ data: Data) -> Data {
        var output = Data()
        var rest = data[...]
        while let lineEnd = rest.range(of: Data("\r\n".utf8)) {
            let size = Int(String(decoding: rest[rest.startIndex ..< lineEnd.lowerBound], as: UTF8.self).trimmingCharacters(in: .whitespaces), radix: 16) ?? 0
            guard size > 0 else { break }
            let start = lineEnd.upperBound
            let stop = rest.index(start, offsetBy: size, limitedBy: rest.endIndex) ?? rest.endIndex
            output.append(rest[start ..< stop])
            rest = rest[min(rest.index(stop, offsetBy: 2, limitedBy: rest.endIndex) ?? rest.endIndex, rest.endIndex)...]
        }
        return output
    }
}
