import Foundation

public struct HTTPRequest {
    public var method: String
    public var target: String
    public var headers: [(String, String)]
    public var body: Data
    public var privileged = false

    public init(method: String, target: String, headers: [(String, String)], body: Data) {
        self.method = method
        self.target = target
        self.headers = headers
        self.body = body
    }

    public func header(_ name: String) -> String? {
        headers.first(where: { $0.0.caseInsensitiveCompare(name) == .orderedSame })?.1
    }

    public var path: String {
        target.split(separator: "?", maxSplits: 1).first.map(String.init) ?? target
    }

    public var query: String? {
        let parts = target.split(separator: "?", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : nil
    }
}

public struct HTTPResponse {
    public var status: Int
    public var headers: [(String, String)]
    public var body: Data

    public func header(_ name: String) -> String? {
        headers.first(where: { $0.0.caseInsensitiveCompare(name) == .orderedSame })?.1
    }
}

public enum HTTPParseError: Error {
    case malformed(String)
    case tooLarge
}

public protocol ByteSource: AnyObject {
    func read(into buffer: inout [UInt8], maxLength: Int) -> Int
}

public final class FileDescriptorSource: ByteSource {
    public enum Stall {
        case keepWaiting
        case stop
    }

    private let fd: Int32
    public var onStall: (() -> Stall)?
    public private(set) var stalled = false

    public init(fd: Int32) {
        self.fd = fd
    }

    public func read(into buffer: inout [UInt8], maxLength: Int) -> Int {
        if buffer.count < maxLength {
            buffer = [UInt8](repeating: 0, count: maxLength)
        }
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, maxLength) }
            if count < 0 && errno == EINTR {
                continue
            }
            if count < 0 && (errno == EAGAIN || errno == EWOULDBLOCK) {
                if onStall?() == .keepWaiting {
                    continue
                }
                stalled = true
            }
            return count
        }
    }
}

public final class DataSource: ByteSource {
    private var data: [UInt8]
    private let chunk: Int

    public init(_ data: Data, chunk: Int = 7) {
        self.data = [UInt8](data)
        self.chunk = chunk
    }

    public func read(into buffer: inout [UInt8], maxLength: Int) -> Int {
        let count = min(maxLength, chunk, data.count)
        buffer = Array(data.prefix(count))
        data.removeFirst(count)
        return count
    }
}

public final class HTTPRequestReader {
    private let source: ByteSource
    private var buffer: [UInt8] = []
    private var scratch: [UInt8] = []
    private let maxHeaderBytes = 64 * 1024
    private let maxBodyBytes = 64 * 1024 * 1024

    public init(source: ByteSource) {
        self.source = source
    }

    public func readRequest() throws -> HTTPRequest? {
        guard let (startLine, headers) = try readHead() else {
            return nil
        }
        let requestLine = startLine.split(separator: " ")
        guard requestLine.count == 3 else {
            throw HTTPParseError.malformed("bad request line")
        }
        var request = HTTPRequest(method: String(requestLine[0]), target: String(requestLine[1]), headers: headers, body: Data())
        request.body = try readBody(request.header, untilClose: false)
        return request
    }

    public func readResponse() throws -> HTTPResponse {
        guard let (startLine, headers) = try readHead() else {
            throw HTTPParseError.malformed("connection closed before the response")
        }
        let statusLine = startLine.split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, let status = Int(statusLine[1]) else {
            throw HTTPParseError.malformed("bad status line")
        }
        var response = HTTPResponse(status: status, headers: headers, body: Data())
        response.body = try readBody(response.header, untilClose: true)
        return response
    }

    public func readResponse(streaming onBody: (Data) -> Void, head onHead: (HTTPResponse) -> Void = { _ in }) throws -> HTTPResponse {
        guard let (startLine, headers) = try readHead() else {
            throw HTTPParseError.malformed("connection closed before the response")
        }
        let statusLine = startLine.split(separator: " ", maxSplits: 2)
        guard statusLine.count >= 2, let status = Int(statusLine[1]) else {
            throw HTTPParseError.malformed("bad status line")
        }
        let response = HTTPResponse(status: status, headers: headers, body: Data())
        onHead(response)
        if let encoding = response.header("Transfer-Encoding"), encoding.lowercased().contains("chunked") {
            try readChunks(onBody)
        } else if let lengthText = response.header("Content-Length") {
            guard var remaining = Int(lengthText), remaining >= 0 else {
                throw HTTPParseError.malformed("bad content length")
            }
            while remaining > 0 {
                if buffer.isEmpty, !pull() {
                    throw HTTPParseError.malformed("connection closed inside body")
                }
                let count = min(remaining, buffer.count)
                onBody(Data(buffer.prefix(count)))
                buffer.removeFirst(count)
                remaining -= count
            }
        } else {
            repeat {
                if !buffer.isEmpty {
                    onBody(Data(buffer))
                    buffer.removeAll()
                }
            } while pull()
        }
        return response
    }

    private func readHead() throws -> (String, [(String, String)])? {
        guard let headerEnd = try fill(until: { $0.firstRange(of: [13, 10, 13, 10]) }, limit: maxHeaderBytes) else {
            if buffer.isEmpty {
                return nil
            }
            throw HTTPParseError.malformed("connection closed inside headers")
        }
        let headerBytes = buffer[buffer.startIndex..<headerEnd.lowerBound]
        buffer.removeFirst(headerEnd.upperBound - buffer.startIndex)
        guard let headerText = String(bytes: headerBytes, encoding: .utf8) else {
            throw HTTPParseError.malformed("headers are not utf8")
        }
        var lines = headerText.components(separatedBy: "\r\n")
        let startLine = lines.removeFirst()
        var headers: [(String, String)] = []
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else {
                throw HTTPParseError.malformed("bad header line")
            }
            headers.append((String(line[..<colon]).trimmingCharacters(in: .whitespaces), String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)))
        }
        return (startLine, headers)
    }

    private func readBody(_ header: (String) -> String?, untilClose: Bool) throws -> Data {
        if let encoding = header("Transfer-Encoding"), encoding.lowercased().contains("chunked") {
            return try readChunkedBody()
        }
        if let lengthText = header("Content-Length") {
            guard let length = Int(lengthText), length >= 0 else {
                throw HTTPParseError.malformed("bad content length")
            }
            guard length <= maxBodyBytes else {
                throw HTTPParseError.tooLarge
            }
            return try readExactly(length)
        }
        guard untilClose else {
            return Data()
        }
        while pull() {
            if buffer.count > maxBodyBytes {
                throw HTTPParseError.tooLarge
            }
        }
        let data = Data(buffer)
        buffer.removeAll()
        return data
    }

    private func readChunkedBody() throws -> Data {
        var body = Data()
        try readChunks { chunk in
            body.append(chunk)
        }
        return body
    }

    private func readChunks(_ onChunk: (Data) -> Void) throws {
        var total = 0
        while true {
            guard let lineEnd = try fill(until: { $0.firstRange(of: [13, 10]) }, limit: 1024) else {
                throw HTTPParseError.malformed("chunk size missing")
            }
            let sizeText = String(bytes: buffer[buffer.startIndex..<lineEnd.lowerBound], encoding: .ascii) ?? ""
            buffer.removeFirst(lineEnd.upperBound - buffer.startIndex)
            guard let size = Int(sizeText.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? "", radix: 16), size >= 0 else {
                throw HTTPParseError.malformed("bad chunk size")
            }
            if size == 0 {
                while true {
                    guard let trailerEnd = try fill(until: { $0.firstRange(of: [13, 10]) }, limit: 8192) else {
                        return
                    }
                    let isEmpty = trailerEnd.lowerBound == buffer.startIndex
                    buffer.removeFirst(trailerEnd.upperBound - buffer.startIndex)
                    if isEmpty {
                        return
                    }
                }
            }
            guard size <= maxBodyBytes - total else {
                throw HTTPParseError.tooLarge
            }
            total += size
            onChunk(try readExactly(size))
            _ = try readExactly(2)
        }
    }

    private func readExactly(_ count: Int) throws -> Data {
        while buffer.count < count {
            guard pull() else {
                throw HTTPParseError.malformed("connection closed inside body")
            }
        }
        let data = Data(buffer.prefix(count))
        buffer.removeFirst(count)
        return data
    }

    private func fill(until find: ([UInt8]) -> Range<Int>?, limit: Int) throws -> Range<Int>? {
        while true {
            if let range = find(buffer) {
                return range
            }
            if buffer.count > limit {
                throw HTTPParseError.tooLarge
            }
            guard pull() else {
                return nil
            }
        }
    }

    private func pull() -> Bool {
        let count = source.read(into: &scratch, maxLength: 65536)
        guard count > 0 else {
            return false
        }
        buffer.append(contentsOf: scratch[0 ..< count])
        return true
    }
}

public final class SocketWriter {
    private let fd: Int32
    private let lock = NSLock()
    public private(set) var failed = false

    public init(fd: Int32) {
        self.fd = fd
    }

    public var peer: Int32 {
        return ClientPeer.pid(fd)
    }

    public var peerClosed: Bool {
        var probe = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&probe, 1, 0) > 0 else {
            return false
        }
        return probe.revents & Int16(POLLHUP | POLLERR | POLLNVAL) != 0
    }

    public func write(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        guard !failed, !data.isEmpty else { return }
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let written = Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    failed = true
                    return
                }
                offset += written
            }
        }
    }

    public func writeHead(status: Int, headers: [(String, String)], contentLength: Int?) {
        var head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status).capitalized)\r\n"
        let skipped: Set<String> = ["content-length", "content-encoding", "transfer-encoding", "connection", "keep-alive"]
        for (name, value) in headers where !skipped.contains(name.lowercased()) {
            head += "\(name): \(value)\r\n"
        }
        if let contentLength {
            head += "Content-Length: \(contentLength)\r\n"
        }
        head += "Connection: close\r\n\r\n"
        write(Data(head.utf8))
    }

    public func respond(status: Int, contentType: String, body: Data) {
        writeHead(status: status, headers: [("Content-Type", contentType)], contentLength: body.count)
        write(body)
    }

    public func writeLine(_ object: [String: Any]) {
        var line = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        line.append(10)
        write(line)
    }

    public func respondJSON(status: Int, _ object: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        respond(status: status, contentType: "application/json", body: body)
    }
}

extension Array where Element == UInt8 {
    func firstRange(of pattern: [UInt8]) -> Range<Int>? {
        guard count >= pattern.count else { return nil }
        var index = startIndex
        while index <= endIndex - pattern.count {
            if self[index] == pattern[0] && Array(self[index..<index + pattern.count]) == pattern {
                return index..<index + pattern.count
            }
            index += 1
        }
        return nil
    }
}
