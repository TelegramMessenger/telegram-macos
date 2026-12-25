import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#elseif os(Windows)
import CRT
import WinSDK
#endif
import PlatformServices

func setTestEnvironment(_ name: String, _ value: String?) {
    #if os(Windows)
    _putenv_s(name, value ?? "")
    #else
    if let value { setenv(name, value, 1) } else { unsetenv(name) }
    #endif
}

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

    #if os(Windows)
    private typealias Socket = SOCKET
    private typealias Length = Int32
    #else
    private typealias Socket = Int32
    private typealias Length = socklen_t
    #endif

    let port: UInt16
    private let listener: Socket
    private let lock = NSLock()
    private var seen: [Request] = []
    private var stopped = false
    private let answer: (Request) -> String

    var requests: [Request] { lock.withLock { seen } }

    init?(_ answer: @escaping (Request) -> String) {
        self.answer = answer
        #if canImport(Glibc)
        listener = Glibc.socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #elseif os(Windows)
        var version = WSADATA()
        guard WSAStartup(0x0202, &version) == 0 else { return nil }
        listener = WinSDK.socket(AF_INET, SOCK_STREAM, 0)
        #else
        listener = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        #endif
        var address = sockaddr()
        address.sa_family = .init(AF_INET)
        address.sa_data = (0, 0, 127, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0)
        var length = Length(MemoryLayout<sockaddr>.size)
        let ready = bind(listener, &address, length) == 0 && listen(listener, 16) == 0 && getsockname(listener, &address, &length) == 0
        port = UInt16(UInt8(truncatingIfNeeded: address.sa_data.0)) << 8 | UInt16(UInt8(truncatingIfNeeded: address.sa_data.1))
        guard ready else { Self.close(listener); return nil }
        Thread.detachNewThread { [self] in serve() }
    }

    func stop() { lock.withLock { stopped = true } }

    func url(_ path: String, scheme: String = "http") -> URL { URL(string: "\(scheme)://127.0.0.1:\(port)\(path)")! }

    private static func close(_ socket: Socket) {
        #if canImport(Glibc)
        _ = Glibc.close(socket)
        #elseif os(Windows)
        closesocket(socket)
        #else
        _ = Darwin.close(socket)
        #endif
    }

    private static func isReadable(_ socket: Socket) -> Bool {
        #if os(Windows)
        var waiting = WSAPOLLFD(fd: socket, events: SHORT(POLLRDNORM), revents: 0)
        return WSAPoll(&waiting, 1, 20) > 0
        #else
        var waiting = pollfd(fd: socket, events: Int16(POLLIN), revents: 0)
        return poll(&waiting, 1, 20) > 0
        #endif
    }

    private static func isWhole(_ text: String) -> Bool {
        guard let end = text.range(of: "\r\n\r\n") else { return false }
        let length = text[..<end.lowerBound].lowercased().components(separatedBy: "\r\ncontent-length:").dropFirst().first?
            .prefix { $0 != "\r\n" }.trimmingCharacters(in: .whitespaces)
        return text[end.upperBound...].utf8.count >= length.flatMap { Int($0) } ?? 0
    }

    private func serve() {
        defer { Self.close(listener) }
        while !lock.withLock({ stopped }) {
            guard Self.isReadable(listener) else { continue }
            let connection = accept(listener, nil, nil)
            #if os(Windows)
            guard connection != INVALID_SOCKET else { continue }
            #else
            guard connection >= 0 else { continue }
            #endif
            #if canImport(Darwin)
            var quiet: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &quiet, socklen_t(MemoryLayout<Int32>.size))
            #endif
            var text = "", buffer = [UInt8](repeating: 0, count: 4096)
            while !Self.isWhole(text) {
                let count = Int(recv(connection, &buffer, .init(buffer.count), 0))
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
                let count = send(connection, Array(bytes[sent...]), bytes.count - sent, Int32(MSG_NOSIGNAL))
                #elseif os(Windows)
                let count = Int(send(connection, bytes[sent...].map(CChar.init(bitPattern:)), Int32(bytes.count - sent), 0))
                #else
                let count = send(connection, Array(bytes[sent...]), bytes.count - sent, 0)
                #endif
                guard count > 0 else { break }
                sent += count
            }
            Self.close(connection)
        }
    }
}
