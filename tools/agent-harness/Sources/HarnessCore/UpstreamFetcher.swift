import Foundation

public final class UpstreamFetcher: NSObject, URLSessionDataDelegate {
    public enum Mode {
        case stream
        case buffered(transform: (Data) -> Data)
        case translate(ResponsesStreamTranslator)
    }

    static var protocolClasses: [AnyClass]?

    private let writer: SocketWriter
    private let mode: Mode
    private var transportFailure: ((Error) -> (status: Int, body: [String: Any]))?
    private let done = DispatchSemaphore(value: 0)
    private var status = 0
    private var buffer = Data()
    private var bytes = 0
    private var failure: Error?
    private var errorBody = Data()
    private var headers: [(String, String)] = []
    private let started = Date()
    private var firstByte: TimeInterval?
    private let lock = NSLock()
    private var stalled = false
    private var idled = false
    private var hungUp = false
    static let hangupCheck: TimeInterval = 2
    private var lastData = Date()

    private init(writer: SocketWriter, mode: Mode) {
        self.writer = writer
        self.mode = mode
    }

    public struct Result {
        public let status: Int
        public let bytes: Int
        public let error: Error?
        public var errorText: String? = nil
        public var firstByte: TimeInterval? = nil
        public var stalled = false
        public var idled = false
        public var hungUp = false
        public var turnState: String? = nil
    }

    public static func fetch(_ request: URLRequest, writer: SocketWriter, mode: Mode, firstByteTimeout: TimeInterval? = nil, idleTimeout: TimeInterval? = nil, transportFailure: ((Error) -> (status: Int, body: [String: Any]))? = nil) -> Result {
        let fetcher = UpstreamFetcher(writer: writer, mode: mode)
        fetcher.transportFailure = transportFailure
        var request = request
        request.timeoutInterval = 600
        if let protocolClasses {
            let configuration = UpstreamFetcher.configuration()
            configuration.protocolClasses = protocolClasses
            let queue = OperationQueue()
            queue.maxConcurrentOperationCount = 1
            let session = URLSession(configuration: configuration, delegate: fetcher, delegateQueue: queue)
            let task = session.dataTask(with: request)
            task.resume()
            fetcher.wait(task, firstByteTimeout: firstByteTimeout, idleTimeout: idleTimeout)
            session.finishTasksAndInvalidate()
        } else {
            let lane = SessionPool.shared.checkout()
            let task = lane.session.dataTask(with: request)
            task.delegate = fetcher
            task.resume()
            fetcher.wait(task, firstByteTimeout: firstByteTimeout, idleTimeout: idleTimeout)
            SessionPool.shared.checkin(lane)
        }
        let errorText = fetcher.errorBody.isEmpty ? nil : String(decoding: fetcher.errorBody, as: UTF8.self)
        let turnState = fetcher.headers.first { $0.0.lowercased() == ProxyServer.turnStateHeader }?.1
        return Result(status: fetcher.status, bytes: fetcher.bytes, error: fetcher.failure, errorText: errorText, firstByte: fetcher.firstByte, stalled: fetcher.stalled, idled: fetcher.idled, hungUp: fetcher.hungUp, turnState: turnState)
    }

    private func wait(_ task: URLSessionTask, firstByteTimeout: TimeInterval?, idleTimeout: TimeInterval?) {
        let limit = min(firstByteTimeout ?? .infinity, idleTimeout ?? .infinity)
        let check = min(max(limit / 4, 0.05), UpstreamFetcher.hangupCheck)
        while done.wait(timeout: .now() + check) != .success {
            let gone = writer.peerClosed
            lock.lock()
            let now = Date()
            if gone {
                hungUp = true
            } else if firstByte == nil, let firstByteTimeout, now.timeIntervalSince(started) >= firstByteTimeout {
                stalled = true
            } else if firstByte != nil, let idleTimeout, now.timeIntervalSince(lastData) >= idleTimeout {
                idled = true
            }
            let stop = stalled || idled || hungUp
            lock.unlock()
            if stop {
                task.cancel()
                done.wait()
                return
            }
        }
    }

    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 600
        configuration.timeoutIntervalForResource = 3600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpMaximumConnectionsPerHost = 4
        return configuration
    }

    final class SessionPool {
        static let shared = SessionPool(size: 4)

        final class Lane {
            let session: URLSession
            var active = 0

            init() {
                let queue = OperationQueue()
                queue.maxConcurrentOperationCount = 1
                session = URLSession(configuration: UpstreamFetcher.configuration(), delegate: nil, delegateQueue: queue)
            }
        }

        private let lock = NSLock()
        private let lanes: [Lane]

        init(size: Int) {
            lanes = (0 ..< max(size, 1)).map { _ in Lane() }
        }

        func checkout() -> Lane {
            lock.lock()
            defer { lock.unlock() }
            let lane = lanes.min { $0.active < $1.active }!
            lane.active += 1
            return lane
        }

        func checkin(_ lane: Lane) {
            lock.lock()
            lane.active -= 1
            lock.unlock()
        }
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let http = response as? HTTPURLResponse
        status = http?.statusCode ?? 502
        headers = (http?.allHeaderFields ?? [:]).compactMap { key, value in
            guard let name = key as? String else { return nil }
            return (name, "\(value)")
        }
        switch mode {
        case .stream:
            writer.writeHead(status: status, headers: headers, contentLength: nil)
        case let .translate(translator):
            translator.head(status: status)
        case .buffered:
            break
        }
        completionHandler(.allow)
    }

    public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if stalled {
            lock.unlock()
            return
        }
        if firstByte == nil {
            firstByte = Date().timeIntervalSince(started)
        }
        lastData = Date()
        lock.unlock()
        bytes += data.count
        if status >= 400, errorBody.count < 300 {
            errorBody.append(data.prefix(300 - errorBody.count))
        }
        switch mode {
        case .stream:
            writer.write(data)
            if writer.failed {
                dataTask.cancel()
            }
        case .buffered:
            buffer.append(data)
        case let .translate(translator):
            apply(translator.feed(data))
            if translator.capped {
                apply(translator.finish())
                dataTask.cancel()
            } else if writer.failed {
                dataTask.cancel()
            }
        }
    }

    private func apply(_ emissions: [ResponsesStreamTranslator.Emission]) {
        for emission in emissions {
            switch emission {
            case .start:
                writer.writeHead(status: 200, headers: [("Content-Type", "text/event-stream"), ("Cache-Control", "no-cache")], contentLength: nil)
            case let .chunk(data):
                writer.write(data)
            case let .respond(status, body):
                if status >= 400, errorBody.isEmpty {
                    errorBody = body.prefix(300)
                }
                var head = [("Content-Type", "application/json")]
                if let retry = headers.first(where: { $0.0.lowercased() == "retry-after" }) {
                    head.append(("Retry-After", retry.1))
                }
                writer.writeHead(status: status, headers: head, contentLength: body.count)
                writer.write(body)
            }
        }
    }

    static func cutOffEvent(headers: [(String, String)], error: Error) -> Data? {
        guard headers.contains(where: { $0.0.lowercased() == "content-type" && $0.1.lowercased().contains("text/event-stream") }) else {
            return nil
        }
        let object: [String: Any] = ["error": ["message": "the model's reply was cut off: \(error.localizedDescription)", "type": "upstream_disconnected"]]
        guard let json = try? JSONSerialization.data(withJSONObject: object) else {
            return nil
        }
        return Data("data: ".utf8) + json + Data("\n\n".utf8)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        failure = error
        lock.lock()
        let stalled = self.stalled || hungUp
        lock.unlock()
        if stalled {
            done.signal()
            return
        }
        if case let .translate(translator) = mode {
            if status == 0 {
                translator.head(status: 200)
            }
            apply(translator.finish(transportError: error?.localizedDescription))
            if status == 0 {
                status = 502
            }
        } else if let error, status == 0 {
            if let failure = transportFailure?(error) {
                writer.respondJSON(status: failure.status, failure.body)
                status = failure.status
            } else {
                writer.respondJSON(status: 502, ["ok": false, "error": ["message": "upstream request failed: \(error.localizedDescription)"]])
                status = 502
            }
        } else if let error, case .stream = mode, let event = UpstreamFetcher.cutOffEvent(headers: headers, error: error) {
            writer.write(event)
        } else if case let .buffered(transform) = mode {
            let body = transform(buffer)
            writer.writeHead(status: status, headers: headers, contentLength: body.count)
            writer.write(body)
        }
        done.signal()
    }
}
