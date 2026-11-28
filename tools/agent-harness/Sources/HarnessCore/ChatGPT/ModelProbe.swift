import Foundation

extension ProxyServer {
    public func modelProbe(system: String, user: String, model: String, repeats: Int) -> [String: Any] {
        guard let chatGPT else {
            return ["error": "the probe works with the ChatGPT plan sign-in only"]
        }
        guard case let .success(token) = chatGPT.accessToken() else {
            return ["error": "no ChatGPT token"]
        }
        let chat: [String: Any] = ["model": model, "reasoning_effort": "low", "prompt_cache_key": "harness-model-probe", "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        let request = ResponsesBridge.request(fromChat: chat, options: responseOptions)
        let base = ProxyServer.chatGPTBase
        var http: [[String: Any]] = []
        for _ in 0 ..< repeats {
            http.append(ProxyServer.probeHTTP(base: base, token: token, request: request).json)
        }
        var socket: [[String: Any]] = []
        var connect: [String: Any] = [:]
        let started = Date()
        if let connection = ResponsesSocket(base: base, token: token, conversation: "harness-model-probe") {
            let failure = connection.connect(timeout: 15)
            connect = ["connect_ms": Int(Date().timeIntervalSince(started) * 1000), "error": failure ?? NSNull()]
            if failure == nil {
                for _ in 0 ..< repeats {
                    socket.append(connection.send(request, timeout: 60).json)
                }
            }
            connection.close()
        }
        return ["http": http, "websocket": socket, "websocket_connect": connect]
    }

    public func idleProbe(system: String, user: String, model: String, idle: TimeInterval, pings: Bool) -> [String: Any] {
        guard let chatGPT, case let .success(token) = chatGPT.accessToken() else {
            return ["error": "no ChatGPT token"]
        }
        let chat: [String: Any] = ["model": model, "reasoning_effort": "low", "prompt_cache_key": "harness-model-probe", "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
        let request = ResponsesBridge.request(fromChat: chat, options: responseOptions)
        guard let connection = ResponsesSocket(base: ProxyServer.chatGPTBase, token: token, conversation: nil), connection.connect(timeout: 15) == nil else {
            return ["error": "no connection"]
        }
        defer { connection.close() }
        let first = connection.send(request, timeout: 60).json
        let started = Date()
        var pingFailures = 0
        var warmups: [[String: Any]] = []
        while Date().timeIntervalSince(started) < idle {
            Thread.sleep(forTimeInterval: min(pings ? 45 : 15, idle - Date().timeIntervalSince(started)))
            if pings {
                var warm = request
                warm["generate"] = false
                let timing = connection.send(warm, timeout: 30)
                warmups.append(timing.json)
                if timing.error != nil {
                    pingFailures += 1
                }
            }
        }
        let open = connection.isOpen
        let after = connection.send(request, timeout: 60).json
        return ["first": first, "idle_s": Int(idle), "warmups": warmups, "warmup_failures": pingFailures, "open_before_send": open, "after_idle": after]
    }

    static func probeHTTP(base: String, token: String, request: [String: Any]) -> ResponsesSocket.Timing {
        var upstream = URLRequest(url: URL(string: base + "/responses")!)
        upstream.httpMethod = "POST"
        upstream.setValue("application/json", forHTTPHeaderField: "Content-Type")
        upstream.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        upstream.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        upstream.setValue("harness-model-probe", forHTTPHeaderField: "session_id")
        upstream.httpBody = try? JSONSerialization.data(withJSONObject: request)
        let started = Date()
        let box = ResultBox<ResponsesSocket.Timing>()
        let done = DispatchSemaphore(value: 0)
        Task {
            var timing = ResponsesSocket.Timing(total: 0, outputText: "")
            do {
                let lane = UpstreamFetcher.SessionPool.shared.checkout()
                defer { UpstreamFetcher.SessionPool.shared.checkin(lane) }
                let (bytes, response) = try await lane.session.bytes(for: upstream)
                if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                    timing.error = "HTTP \(http.statusCode)"
                }
                for try await line in bytes.lines {
                    guard line.hasPrefix("data:"), let event = (try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8))) as? [String: Any], let type = event["type"] as? String else {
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
                    if type == "response.completed" || type == "response.failed" || type == "error" {
                        break
                    }
                }
            } catch {
                timing.error = error.localizedDescription
            }
            timing.total = Date().timeIntervalSince(started)
            box.value = timing
            done.signal()
        }
        _ = done.wait(timeout: .now() + 90)
        return box.value ?? ResponsesSocket.Timing(total: Date().timeIntervalSince(started), outputText: "", error: "timed out")
    }
}
