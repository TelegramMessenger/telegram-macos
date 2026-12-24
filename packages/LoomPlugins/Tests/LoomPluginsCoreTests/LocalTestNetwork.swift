import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import PlatformServices

final class LocalTestNetwork: PlatformNetwork {
    private(set) var handlers: [PlatformSessionHandlers] = []
    private(set) var configurations: [URLSessionConfiguration] = []

    func observePath(on queue: DispatchQueue, _ handler: @escaping (PlatformNetworkPath) -> Void) -> PlatformObservation {
        Platform.headless().network.observePath(on: queue, handler)
    }

    func session(_ configuration: URLSessionConfiguration, handlers: PlatformSessionHandlers) -> URLSession? {
        self.handlers.append(handlers)
        configurations.append(configuration)
        return URLSession(configuration: configuration, delegate: Delegate(handlers), delegateQueue: .main)
    }

    private final class Delegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let handlers: PlatformSessionHandlers

        init(_ handlers: PlatformSessionHandlers) { self.handlers = handlers }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(handlers.redirect(request))
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(handlers.respond(response) ? .allow : .cancel)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            if !handlers.receive(data) { dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { handlers.complete(error) }
    }
}

final class LocalTestServer: @unchecked Sendable {
    struct Request {
        let path: String
        let text: String
    }

    let port: UInt16
    private let listener: Int32
    private let lock = NSLock()
    private var seen: [Request] = []
    private var stopped = false
    private let answer: (Request) -> String

    var requests: [Request] { lock.withLock { seen } }

    init?(_ answer: @escaping (Request) -> String) {
        self.answer = answer
        #if canImport(Glibc)
        listener = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let socket = listener
        let ready = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socket, $0, length) == 0 && listen(socket, 16) == 0 && getsockname(socket, $0, &length) == 0
            }
        }
        port = UInt16(bigEndian: address.sin_port)
        guard ready else { close(listener); return nil }
        Thread.detachNewThread { [self] in serve() }
    }

    func stop() { lock.withLock { stopped = true } }

    func url(_ path: String, scheme: String = "http") -> URL { URL(string: "\(scheme)://127.0.0.1:\(port)\(path)")! }

    private static func isWhole(_ text: String) -> Bool {
        guard let end = text.range(of: "\r\n\r\n") else { return false }
        let length = text[..<end.lowerBound].lowercased().components(separatedBy: "\r\ncontent-length:").dropFirst().first?
            .prefix { $0 != "\r\n" }.trimmingCharacters(in: .whitespaces)
        return text[end.upperBound...].utf8.count >= length.flatMap { Int($0) } ?? 0
    }

    private func serve() {
        defer { close(listener) }
        while !lock.withLock({ stopped }) {
            var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
            guard poll(&waiting, 1, 20) > 0 else { continue }
            let connection = accept(listener, nil, nil)
            guard connection >= 0 else { continue }
            #if canImport(Darwin)
            var quiet: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &quiet, socklen_t(MemoryLayout<Int32>.size))
            #endif
            var text = "", buffer = [UInt8](repeating: 0, count: 4096)
            while !Self.isWhole(text) {
                let count = read(connection, &buffer, buffer.count)
                guard count > 0 else { break }
                text += String(decoding: buffer[..<count], as: UTF8.self)
            }
            let parts = text.split(separator: " ")
            let request = Request(path: parts.count > 1 ? String(parts[1]) : "", text: text)
            lock.withLock { seen.append(request) }
            let bytes = answer(request).unicodeScalars.map { UInt8(truncatingIfNeeded: $0.value) }
            var sent = 0
            while sent < bytes.count {
                #if canImport(Glibc)
                let count = bytes[sent...].withUnsafeBytes { send(connection, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
                #else
                let count = bytes[sent...].withUnsafeBytes { send(connection, $0.baseAddress, $0.count, 0) }
                #endif
                guard count > 0 else { break }
                sent += count
            }
            close(connection)
        }
    }
}
