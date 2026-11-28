import Foundation

public final class ResponsesSocket: NSObject, URLSessionWebSocketDelegate {
    public static let betaHeader = "responses_websockets=2026-02-06"

    public struct Timing {
        public var firstEvent: TimeInterval?
        public var firstOutput: TimeInterval?
        public var total: TimeInterval
        public var outputText: String
        public var error: String?
        public var json: [String: Any] {
            var object: [String: Any] = ["total_ms": Int(total * 1000), "output": outputText]
            if let firstEvent {
                object["first_event_ms"] = Int(firstEvent * 1000)
            }
            if let firstOutput {
                object["first_output_ms"] = Int(firstOutput * 1000)
            }
            if let error {
                object["error"] = error
            }
            return object
        }
    }

    private let task: URLSessionWebSocketTask
    private let session: URLSession
    private let openSignal = DispatchSemaphore(value: 0)
    private var openError: String?
    public private(set) var broken = false

    public static func url(base: String) -> URL? {
        guard var components = URLComponents(string: base + "/responses") else {
            return nil
        }
        components.scheme = components.scheme == "http" ? "ws" : "wss"
        return components.url
    }

    public init?(base: String, token: String, conversation: String?) {
        guard let url = ResponsesSocket.url(base: base) else {
            return nil
        }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(ResponsesSocket.betaHeader, forHTTPHeaderField: "OpenAI-Beta")
        if let conversation {
            request.setValue(conversation, forHTTPHeaderField: "session_id")
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
        task = session.webSocketTask(with: request)
        super.init()
        task.delegate = self
        task.maximumMessageSize = 64 * 1024 * 1024
    }

    public func connect(timeout: TimeInterval) -> String? {
        task.resume()
        guard openSignal.wait(timeout: .now() + timeout) == .success else {
            return "the connection didn't open in time"
        }
        return openError
    }

    public var isOpen: Bool {
        return !broken && task.state == .running && task.closeCode == .invalid
    }

    public func close() {
        task.cancel(with: .normalClosure, reason: nil)
        session.invalidateAndCancel()
    }

    public func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        openSignal.signal()
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            openError = error.localizedDescription
            if let response = task.response as? HTTPURLResponse {
                openError = "HTTP \(response.statusCode): \(error.localizedDescription)"
            }
        }
        broken = true
        openSignal.signal()
    }

    public enum StreamEnd: Equatable {
        case completed
        case failed
        case rejected(String)
        case failedBeforeOutput(String)
        case timedOut(String)
        case sendTimedOut
        case broken(String)
        case stopped
    }

    public let opened = Date()
    public var token = ""
    public var served = 0

    public static func sendTimeout(bytes: Int, reused: Bool) -> TimeInterval {
        return max(20, Double(bytes) / (reused ? 100_000 : 20_000))
    }

    public func stream(_ request: [String: Any], firstEventTimeout: TimeInterval, idleTimeout: TimeInterval, reused: Bool = false, shouldStop: () -> Bool, onEvent: (Data, String) -> Void) -> (end: StreamEnd, firstEvent: TimeInterval?, bytes: Int) {
        var payload = request
        payload["type"] = "response.create"
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let text = String(data: data, encoding: .utf8) else {
            return (.failedBeforeOutput("could not encode the request"), nil, 0)
        }
        let requested = Date()
        let sent = DispatchSemaphore(value: 0)
        let sendError = ResultBox<String>()
        task.send(.string(text)) { error in
            if let error {
                sendError.value = error.localizedDescription
            }
            sent.signal()
        }
        let budget = ResponsesSocket.sendTimeout(bytes: data.count, reused: reused)
        while sent.wait(timeout: .now() + 1) != .success {
            if shouldStop() {
                task.cancel(with: .goingAway, reason: nil)
                return (.stopped, nil, 0)
            }
            if Date().timeIntervalSince(requested) >= budget {
                task.cancel(with: .goingAway, reason: nil)
                return (.sendTimedOut, nil, 0)
            }
        }
        if let failure = sendError.value {
            return (.failedBeforeOutput(failure), nil, 0)
        }
        let started = Date()
        var firstEvent: TimeInterval?
        var bytes = 0
        var lastEvent = Date()
        while true {
            if shouldStop() {
                return (.stopped, firstEvent, bytes)
            }
            let limit = firstEvent == nil ? firstEventTimeout - Date().timeIntervalSince(started) : idleTimeout - Date().timeIntervalSince(lastEvent)
            guard limit > 0 else {
                task.cancel(with: .goingAway, reason: nil)
                return (firstEvent == nil ? .timedOut("no answer in \(Int(firstEventTimeout)) s") : .broken("no data for \(Int(idleTimeout)) s"), firstEvent, bytes)
            }
            let received = DispatchSemaphore(value: 0)
            let message = ResultBox<URLSessionWebSocketTask.Message>()
            let receiveError = ResultBox<String>()
            task.receive { result in
                switch result {
                case let .success(value):
                    message.value = value
                case let .failure(error):
                    receiveError.value = error.localizedDescription
                }
                received.signal()
            }
            var waited = false
            while !waited {
                if received.wait(timeout: .now() + min(limit, 2)) == .success {
                    waited = true
                } else if shouldStop() {
                    task.cancel(with: .goingAway, reason: nil)
                    return (.stopped, firstEvent, bytes)
                } else if Date().timeIntervalSince(firstEvent == nil ? started : lastEvent) >= (firstEvent == nil ? firstEventTimeout : idleTimeout) {
                    task.cancel(with: .goingAway, reason: nil)
                    return (firstEvent == nil ? .timedOut("no answer in \(Int(firstEventTimeout)) s") : .broken("no data for \(Int(idleTimeout)) s"), firstEvent, bytes)
                }
            }
            if let failure = receiveError.value {
                return (firstEvent == nil ? .failedBeforeOutput(failure) : .broken(failure), firstEvent, bytes)
            }
            let raw: Data
            switch message.value {
            case let .string(value)?:
                raw = Data(value.utf8)
            case let .data(value)?:
                raw = value
            default:
                continue
            }
            guard let event = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any], let type = event["type"] as? String else {
                continue
            }
            if firstEvent == nil, type == "error" {
                return (.rejected(String(String(decoding: raw, as: UTF8.self).prefix(300))), nil, bytes)
            }
            if firstEvent == nil, type.hasPrefix("response."), !["response.created", "response.in_progress", "response.queued"].contains(type) {
                task.cancel(with: .goingAway, reason: nil)
                return (.failedBeforeOutput("the connection had \(type) left over from an earlier answer"), nil, bytes)
            }
            if firstEvent == nil {
                firstEvent = Date().timeIntervalSince(requested)
            }
            lastEvent = Date()
            bytes += raw.count
            onEvent(raw, type)
            if ["response.completed", "response.incomplete"].contains(type) {
                return (.completed, firstEvent, bytes)
            }
            if ["response.failed", "error"].contains(type) {
                return (.failed, firstEvent, bytes)
            }
        }
    }

    public func send(_ request: [String: Any], timeout: TimeInterval) -> Timing {
        var payload = request
        payload["type"] = "response.create"
        let started = Date()
        guard let data = try? JSONSerialization.data(withJSONObject: payload), let text = String(data: data, encoding: .utf8) else {
            return Timing(total: 0, outputText: "", error: "could not encode the request")
        }
        let sent = DispatchSemaphore(value: 0)
        var sendError: String?
        task.send(.string(text)) { error in
            sendError = error?.localizedDescription
            sent.signal()
        }
        guard sent.wait(timeout: .now() + timeout) == .success, sendError == nil else {
            return Timing(total: Date().timeIntervalSince(started), outputText: "", error: sendError ?? "sending timed out")
        }
        var timing = Timing(total: 0, outputText: "")
        while true {
            let left = timeout - Date().timeIntervalSince(started)
            guard left > 0 else {
                timing.error = "no answer in time"
                break
            }
            let received = DispatchSemaphore(value: 0)
            var message: URLSessionWebSocketTask.Message?
            var receiveError: String?
            task.receive { result in
                switch result {
                case let .success(value):
                    message = value
                case let .failure(error):
                    receiveError = error.localizedDescription
                }
                received.signal()
            }
            guard received.wait(timeout: .now() + left) == .success else {
                timing.error = "no answer in time"
                break
            }
            if let receiveError {
                timing.error = receiveError
                break
            }
            let raw: Data
            switch message {
            case let .string(value)?:
                raw = Data(value.utf8)
            case let .data(value)?:
                raw = value
            default:
                continue
            }
            guard let event = (try? JSONSerialization.jsonObject(with: raw)) as? [String: Any], let type = event["type"] as? String else {
                continue
            }
            let elapsed = Date().timeIntervalSince(started)
            if timing.firstEvent == nil {
                timing.firstEvent = elapsed
            }
            if timing.firstOutput == nil, type.hasPrefix("response."), !["response.created", "response.in_progress", "response.queued"].contains(type) {
                timing.firstOutput = elapsed
            }
            if type == "response.output_text.delta", let delta = event["delta"] as? String {
                timing.outputText += delta
            }
            if type == "response.completed" || type == "response.incomplete" {
                break
            }
            if type == "response.failed" || type == "error" {
                timing.error = String(String(decoding: raw, as: UTF8.self).prefix(400))
                break
            }
        }
        timing.total = Date().timeIntervalSince(started)
        return timing
    }
}
