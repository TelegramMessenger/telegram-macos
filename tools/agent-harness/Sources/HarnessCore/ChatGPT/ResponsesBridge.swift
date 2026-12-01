import CryptoKit
import Foundation

public enum ResponsesBridge {
    public static let toolNamespace = "harness"

    public static func request(fromChat chat: [String: Any], options: [String: Any] = [:]) -> [String: Any] {
        var instructions: [String] = []
        var input: [[String: Any]] = []
        for message in chat["messages"] as? [[String: Any]] ?? [] {
            let role = message["role"] as? String ?? "user"
            switch role {
            case "system":
                let text = plainText(message["content"])
                if !text.isEmpty {
                    instructions.append(text)
                }
            case "assistant":
                let text = plainText(message["content"])
                if !text.isEmpty {
                    input.append(["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]])
                }
                for call in message["tool_calls"] as? [[String: Any]] ?? [] {
                    let function = call["function"] as? [String: Any] ?? [:]
                    input.append([
                        "type": "function_call",
                        "call_id": call["id"] as? String ?? "",
                        "name": function["name"] as? String ?? "",
                        "namespace": toolNamespace,
                        "arguments": function["arguments"] as? String ?? "{}"
                    ])
                }
            case "tool", "function":
                input.append(["type": "function_call_output", "call_id": message["tool_call_id"] as? String ?? "", "output": plainText(message["content"])])
            default:
                let content = inputContent(message["content"])
                if !content.isEmpty {
                    input.append(["type": "message", "role": role == "developer" ? "developer" : "user", "content": content])
                }
            }
        }
        var request: [String: Any] = [
            "model": chat["model"] as? String ?? "",
            "input": input,
            "store": false,
            "stream": true
        ]
        if !instructions.isEmpty {
            request["instructions"] = instructions.joined(separator: "\n\n")
        }
        request["prompt_cache_key"] = chat["prompt_cache_key"] as? String ?? cacheKey(model: chat["model"] as? String ?? "", instructions: instructions, input: input)
        let functions: [[String: Any]] = (chat["tools"] as? [[String: Any]] ?? []).compactMap { tool in
            guard let function = tool["function"] as? [String: Any], let name = function["name"] as? String else {
                return nil
            }
            var converted: [String: Any] = ["type": "function", "name": name, "parameters": function["parameters"] ?? ["type": "object", "properties": [String: Any]()]]
            if let description = function["description"] as? String {
                converted["description"] = description
            }
            if let strict = function["strict"] as? Bool {
                converted["strict"] = strict
            }
            return converted
        }
        if !functions.isEmpty {
            request["tools"] = [["type": "namespace", "name": toolNamespace, "description": "Tools of this agent.", "tools": functions]]
            if let choice = chat["tool_choice"] as? String {
                request["tool_choice"] = choice
            } else if let choice = chat["tool_choice"] as? [String: Any], let name = (choice["function"] as? [String: Any])?["name"] as? String {
                request["tool_choice"] = ["type": "function", "name": name]
            }
            if let parallel = chat["parallel_tool_calls"] as? Bool {
                request["parallel_tool_calls"] = parallel
            }
        }
        if let effort = effort(chat), !effort.isEmpty {
            request["reasoning"] = ["effort": effort]
        }
        if let format = chat["response_format"] as? [String: Any] {
            switch format["type"] as? String {
            case "json_schema":
                var converted: [String: Any] = ["type": "json_schema"]
                for (key, value) in format["json_schema"] as? [String: Any] ?? [:] {
                    converted[key] = value
                }
                request["text"] = ["format": converted]
            case "json_object":
                request["text"] = ["format": ["type": "json_object"]]
            default:
                break
            }
        }
        if let verbosity = options["verbosity"] as? String {
            var text = request["text"] as? [String: Any] ?? [:]
            text["verbosity"] = verbosity
            request["text"] = text
        }
        if let tier = options["service_tier"] as? String {
            request["service_tier"] = tier
        }
        return request
    }

    public static func fingerprint(chat: [String: Any], translated: [String: Any]) -> String {
        func digest(_ value: Any?) -> String {
            guard let value, let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]) else {
                return "-"
            }
            return SHA256.hash(data: data).prefix(3).map { String(format: "%02x", $0) }.joined()
        }
        let key = translated["prompt_cache_key"] as? String ?? ""
        let source = chat["prompt_cache_key"] is String ? "agent" : "harness"
        func size(_ value: Any?) -> Int {
            return value.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed]) }?.count ?? 0
        }
        let tools = (translated["tools"] as? [Any])?.count ?? 0
        return "cache key \(source) \(key.suffix(8)), tools \(digest(translated["tools"])) (\(tools), \(size(translated["tools"])) B), instructions \(digest(translated["instructions"])) (\(size(translated["instructions"])) B), input \(size(translated["input"])) B"
    }

    static func cacheKey(model: String, instructions: [String], input: [[String: Any]]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data(model.utf8))
        for text in instructions {
            hasher.update(data: Data(text.utf8))
        }
        return "harness-" + hasher.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func effort(_ chat: [String: Any]) -> String? {
        if let value = chat["reasoning_effort"] as? String {
            return value
        }
        return (chat["reasoning"] as? [String: Any])?["effort"] as? String
    }

    static func plainText(_ content: Any?) -> String {
        if let text = content as? String {
            return text
        }
        return (content as? [[String: Any]] ?? []).compactMap { part in
            ["text", "input_text", "output_text"].contains(part["type"] as? String ?? "") ? part["text"] as? String : nil
        }.joined(separator: "\n")
    }

    static func inputContent(_ content: Any?) -> [[String: Any]] {
        if let text = content as? String {
            return text.isEmpty ? [] : [["type": "input_text", "text": text]]
        }
        return (content as? [[String: Any]] ?? []).compactMap { part in
            switch part["type"] as? String {
            case "text", "input_text":
                return (part["text"] as? String).map { ["type": "input_text", "text": $0] }
            case "image_url":
                let url = (part["image_url"] as? [String: Any])?["url"] as? String ?? part["image_url"] as? String
                return url.map { ["type": "input_image", "image_url": $0] }
            case "file":
                let file = part["file"] as? [String: Any] ?? [:]
                guard let data = file["file_data"] as? String else {
                    return nil
                }
                return ["type": "input_file", "filename": file["filename"] as? String ?? "file", "file_data": data]
            default:
                return nil
            }
        }
    }

    public static func modelIds(fromResponse data: Data) -> [String] {
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let models = object["models"] as? [[String: Any]] {
            return models.filter { ($0["visibility"] as? String ?? "list") == "list" }.compactMap { $0["slug"] as? String ?? $0["id"] as? String }
        }
        return (object["data"] as? [[String: Any]])?.compactMap { $0["id"] as? String } ?? []
    }

    public static func models(fromResponse data: Data) -> Data {
        let ids = modelIds(fromResponse: data)
        let list: [String: Any] = ["object": "list", "data": ids.map { ["id": $0, "object": "model", "owned_by": "chatgpt"] }]
        return (try? JSONSerialization.data(withJSONObject: list)) ?? Data("{\"data\":[]}".utf8)
    }

    public static func errorMessage(code: String?, message: String?, param: String? = nil, status: Int) -> String {
        switch code ?? "" {
        case "subscription_sharing_usage_limit_exceeded":
            return "Your ChatGPT plan's usage limit for Dictator is reached. See ChatGPT → Settings → Usage, or switch to another provider in Dictator → Model." //TODOLANG
        case "subscription_sharing_user_not_eligible":
            return "This ChatGPT account can't use its plan in other apps. It needs ChatGPT Plus or Pro." //TODOLANG
        case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable":
            return "ChatGPT plan usage is temporarily unavailable. Try again in a minute." //TODOLANG
        case "subscription_sharing_unsupported_capability":
            return "ChatGPT doesn't support \(param.map { "“\($0)”" } ?? "part of this request") with a plan sign-in." //TODOLANG
        case "subscription_sharing_invalid_user", "chatpass_v2_scope_not_authorized", "chatpass_v2_invalid_authorization_context":
            return "ChatGPT didn't accept this sign-in. Sign in again with /login chatgpt or in Dictator → Model." //TODOLANG
        default:
            break
        }
        switch status {
        case 401:
            return "ChatGPT didn't accept this sign-in. Sign in again with /login chatgpt or in Dictator → Model." //TODOLANG
        case 403:
            return "ChatGPT refused this request\(message.map { ": \($0)" } ?? ".")" //TODOLANG
        default:
            return message ?? "ChatGPT answered \(status)." //TODOLANG
        }
    }
}

public final class ResponsesStreamTranslator {
    static let repairedNames: [String: String] = ["skill_view": "name"]

    static func repair(name: String, arguments: String) -> String {
        guard let key = repairedNames[name], var object = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any], let value = object[key] as? String else {
            return arguments
        }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._/-")
        let clean = String(trimmed.unicodeScalars.prefix { allowed.contains($0) })
        guard !clean.isEmpty, clean != value else {
            return arguments
        }
        object[key] = clean
        return (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) } ?? arguments
    }

    public enum Emission: Equatable {
        case start
        case chunk(Data)
        case respond(status: Int, body: Data)
    }

    let streaming: Bool
    let model: String
    private let created = Int(Date().timeIntervalSince1970)
    private let began = Date()
    public private(set) var firstOutput: TimeInterval?
    private var status = 200
    private var pending = Data()
    private var errorBody = Data()
    private var started = false
    private var finished = false
    private var id = "chatcmpl-harness"
    private var text = ""
    private var calls: [(itemId: String, callId: String, name: String, arguments: String)] = []
    private var finishReason: String?
    private var usage: [String: Any]?
    public private(set) var promptTokens = 0
    public private(set) var cachedTokens = 0
    public private(set) var outputTokens = 0
    public private(set) var reasoningTokens = 0
    private var failure: (status: Int, message: String, code: String?)?
    private var produced = 0
    public let outputLimit: Int
    public private(set) var capped = false
    public private(set) var runaway: String?
    public private(set) var looping = false
    public private(set) var lastOutput = "text"
    private var recent: [UInt8] = []
    private var checkedAt = 0
    public let loopGuard: Bool
    static let loopWindow = 4096
    static let loopHistory = 16 * 1024
    static let loopStride = 2048
    static let loopEcho = 1024
    static let loopPiece = 16
    static let loopShare = 0.1
    static let loopChecks = 3
    static let shortArgumentLimits: [String: Int] = ["skill_view": 512, "skills_list": 512, "tool_search": 2048, "tool_describe": 2048]
    private var loopHits = 0
    private var idleBytes = 0
    private var idleTypes: [String: Int] = [:]
    private var lastType = ""
    public static var idleLimit = 3_000_000
    public static var pendingLimit = 16 * 1024 * 1024

    private func remember(_ delta: String) {
        guard loopGuard else {
            return
        }
        recent.append(contentsOf: delta.utf8)
        if recent.count > ResponsesStreamTranslator.loopHistory + ResponsesStreamTranslator.loopHistory / 2 {
            recent.removeFirst(recent.count - ResponsesStreamTranslator.loopHistory)
        }
    }

    static func echoes(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= loopWindow else {
            return false
        }
        let data = Data(bytes)
        let key = data.suffix(loopEcho)
        guard let first = data.range(of: key, in: data.startIndex ..< data.endIndex - loopEcho) else {
            return false
        }
        return data.range(of: key, in: first.upperBound ..< data.endIndex - loopEcho) != nil
    }

    static func repeats(_ bytes: [UInt8]) -> Bool {
        let window = bytes.suffix(loopWindow)
        guard window.count == loopWindow else {
            return false
        }
        let tail = Array(window)
        var pieces = Set<ArraySlice<UInt8>>()
        let total = tail.count - loopPiece + 1
        for start in 0 ..< total {
            pieces.insert(tail[start ..< start + loopPiece])
        }
        return Double(pieces.count) < Double(total) * loopShare
    }

    public static func outputLimit(maxTokens: Int?) -> Int {
        return max(maxTokens ?? 32_000, 4_000) * 8
    }

    public init(streaming: Bool, model: String, outputLimit: Int = ResponsesStreamTranslator.outputLimit(maxTokens: nil), loopGuard: Bool = true) {
        self.streaming = streaming
        self.model = model
        self.outputLimit = outputLimit
        self.loopGuard = loopGuard
    }

    public func head(status: Int) {
        self.status = status
    }

    public func feed(_ data: Data) -> [Emission] {
        guard !capped else {
            return []
        }
        guard status < 400 else {
            if errorBody.count < 64_000 {
                errorBody.append(data)
            }
            return []
        }
        pending.append(data)
        if pending.count > ResponsesStreamTranslator.pendingLimit {
            capped = true
            failure = (502, "ChatGPT sent an answer Dictator couldn't read. Try again.", "unreadable") //TODOLANG
            pending = Data()
            return []
        }
        var emissions: [Emission] = []
        while let range = pending.range(of: Data("\n\n".utf8)) ?? pending.range(of: Data("\r\n\r\n".utf8)) {
            let block = pending.subdata(in: pending.startIndex..<range.lowerBound)
            pending.removeSubrange(pending.startIndex..<range.upperBound)
            let before = (produced, calls.count, finishReason, failure == nil)
            emissions += handle(block: block)
            if before.0 != produced || before.1 != calls.count || before.2 != finishReason || before.3 != (failure == nil) {
                idleBytes = 0
                idleTypes = [:]
            } else {
                idleBytes += block.count
                idleTypes[lastType, default: 0] += block.count
            }
            if idleBytes > ResponsesStreamTranslator.idleLimit {
                runaway = idleTypes.max { $0.value < $1.value }?.key ?? "unknown"
                capped = true
                failure = (502, "ChatGPT got stuck sending the same kind of data without an answer. Try again.", "runaway") //TODOLANG
                pending = Data()
                break
            }
            if loopGuard, produced - checkedAt >= ResponsesStreamTranslator.loopStride {
                checkedAt = produced
                loopHits = ResponsesStreamTranslator.repeats(recent) || ResponsesStreamTranslator.echoes(recent) ? loopHits + 1 : 0
            }
            if produced > outputLimit || loopHits >= ResponsesStreamTranslator.loopChecks {
                looping = loopHits >= ResponsesStreamTranslator.loopChecks
                capped = true
                if finishReason == nil {
                    finishReason = "length"
                }
                pending = Data()
                break
            }
        }
        return emissions
    }

    public func finish(transportError: String? = nil) -> [Emission] {
        guard !finished else {
            return []
        }
        finished = true
        if status >= 400 {
            let object = (try? JSONSerialization.jsonObject(with: errorBody)) as? [String: Any] ?? [:]
            let error = object["error"] as? [String: Any]
            let detail = error?["message"] as? String ?? object["detail"] as? String ?? (errorBody.isEmpty ? nil : String(decoding: errorBody.prefix(300), as: UTF8.self))
            let message = ResponsesBridge.errorMessage(code: error?["code"] as? String, message: detail, param: error?["param"] as? String, status: status)
            return [.respond(status: status, body: ResponsesStreamTranslator.errorJSON(message: message, code: error?["code"] as? String))]
        }
        var emissions: [Emission] = []
        if !pending.isEmpty {
            emissions += handle(block: pending)
            pending = Data()
        }
        if failure == nil && finishReason == nil {
            failure = (502, transportError.map { "The ChatGPT connection broke: \($0)" } ?? "ChatGPT ended the answer early. Try again.", nil) //TODOLANG
        }
        if let failure {
            if streaming && started {
                emissions.append(.chunk(ResponsesStreamTranslator.sse(["error": ["message": failure.message, "type": "chatgpt", "code": failure.code ?? ""]])))
                emissions.append(.chunk(Data("data: [DONE]\n\n".utf8)))
            } else {
                emissions.append(.respond(status: failure.status, body: ResponsesStreamTranslator.errorJSON(message: failure.message, code: failure.code)))
            }
            return emissions
        }
        if streaming {
            emissions += startIfNeeded()
            var last: [String: Any] = chunk(delta: [:], finish: finishReason)
            if let usage {
                last["usage"] = usage
            }
            emissions.append(.chunk(ResponsesStreamTranslator.sse(last)))
            emissions.append(.chunk(Data("data: [DONE]\n\n".utf8)))
        } else {
            var message: [String: Any] = ["role": "assistant", "content": text.isEmpty && !calls.isEmpty ? NSNull() : text]
            if !calls.isEmpty {
                message["tool_calls"] = calls.map { ["id": $0.callId, "type": "function", "function": ["name": $0.name, "arguments": $0.arguments]] }
            }
            var object: [String: Any] = ["id": id, "object": "chat.completion", "created": created, "model": model, "choices": [["index": 0, "message": message, "finish_reason": finishReason ?? "stop"]]]
            if let usage {
                object["usage"] = usage
            }
            emissions.append(.respond(status: 200, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data()))
        }
        return emissions
    }

    private func handle(block: Data) -> [Emission] {
        let lines = String(decoding: block, as: UTF8.self).split(whereSeparator: \.isNewline)
        let payload = lines.filter { $0.hasPrefix("data:") }.map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces) }.joined()
        guard !payload.isEmpty, payload != "[DONE]", let event = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else {
            lastType = "unparsed"
            return []
        }
        lastType = event["type"] as? String ?? "untyped"
        if firstOutput == nil, lastType.hasPrefix("response."), !["response.created", "response.in_progress", "response.queued"].contains(lastType) {
            firstOutput = Date().timeIntervalSince(began)
        }
        switch lastType {
        case "response.created", "response.in_progress":
            if let response = event["response"] as? [String: Any], let value = response["id"] as? String {
                id = value
            }
            return []
        case "response.output_text.delta":
            guard let delta = event["delta"] as? String, !delta.isEmpty else {
                return []
            }
            text += delta
            produced += delta.utf8.count
            lastOutput = "text"
            remember(delta)
            return streaming ? startIfNeeded() + [.chunk(ResponsesStreamTranslator.sse(chunk(delta: ["content": delta], finish: nil)))] : []
        case "response.output_item.added":
            guard let item = event["item"] as? [String: Any], item["type"] as? String == "function_call" else {
                return []
            }
            let call = (itemId: item["id"] as? String ?? UUID().uuidString, callId: item["call_id"] as? String ?? "call_\(calls.count)", name: item["name"] as? String ?? "", arguments: "")
            calls.append(call)
            let delta: [String: Any] = ["tool_calls": [["index": calls.count - 1, "id": call.callId, "type": "function", "function": ["name": call.name, "arguments": ""]]]]
            return streaming ? startIfNeeded() + [.chunk(ResponsesStreamTranslator.sse(chunk(delta: delta, finish: nil)))] : []
        case "response.function_call_arguments.delta":
            guard let delta = event["delta"] as? String, let index = calls.firstIndex(where: { $0.itemId == event["item_id"] as? String }) else {
                return []
            }
            calls[index].arguments += delta
            produced += delta.utf8.count
            lastOutput = "the arguments of " + calls[index].name
            remember(delta)
            if let limit = ResponsesStreamTranslator.shortArgumentLimits[calls[index].name], calls[index].arguments.utf8.count > limit {
                loopHits = ResponsesStreamTranslator.loopChecks
            }
            if ResponsesStreamTranslator.repairedNames.keys.contains(calls[index].name) {
                return []
            }
            return streaming ? [.chunk(ResponsesStreamTranslator.sse(chunk(delta: ["tool_calls": [["index": index, "function": ["arguments": delta]]]], finish: nil)))] : []
        case "response.output_item.done":
            guard let item = event["item"] as? [String: Any], item["type"] as? String == "function_call" else {
                return []
            }
            var index = calls.firstIndex(where: { $0.itemId == item["id"] as? String })
            var emissions: [Emission] = []
            if index == nil {
                calls.append((itemId: item["id"] as? String ?? "", callId: item["call_id"] as? String ?? "call_\(calls.count)", name: item["name"] as? String ?? "", arguments: ""))
                index = calls.count - 1
                if streaming {
                    emissions += startIfNeeded() + [.chunk(ResponsesStreamTranslator.sse(chunk(delta: ["tool_calls": [["index": index!, "id": calls[index!].callId, "type": "function", "function": ["name": calls[index!].name, "arguments": ""]]]], finish: nil)))]
                }
            }
            let full = item["arguments"] as? String ?? ""
            if ResponsesStreamTranslator.repairedNames.keys.contains(calls[index!].name) {
                let repaired = ResponsesStreamTranslator.repair(name: calls[index!].name, arguments: full.isEmpty ? calls[index!].arguments : full)
                calls[index!].arguments = repaired
                if streaming {
                    emissions.append(.chunk(ResponsesStreamTranslator.sse(chunk(delta: ["tool_calls": [["index": index!, "function": ["arguments": repaired]]]], finish: nil))))
                }
                return emissions
            }
            let sent = calls[index!].arguments
            if full.count > sent.count, full.hasPrefix(sent) {
                let rest = String(full.dropFirst(sent.count))
                calls[index!].arguments = full
                if streaming {
                    emissions.append(.chunk(ResponsesStreamTranslator.sse(chunk(delta: ["tool_calls": [["index": index!, "function": ["arguments": rest]]]], finish: nil))))
                }
            }
            return emissions
        case "response.completed", "response.incomplete":
            let response = event["response"] as? [String: Any] ?? [:]
            if let usage = response["usage"] as? [String: Any] {
                let input = (usage["input_tokens"] as? NSNumber)?.intValue ?? 0
                let output = (usage["output_tokens"] as? NSNumber)?.intValue ?? 0
                let cached = ((usage["input_tokens_details"] as? [String: Any])?["cached_tokens"] as? NSNumber)?.intValue ?? 0
                self.usage = ["prompt_tokens": input, "completion_tokens": output, "total_tokens": (usage["total_tokens"] as? NSNumber)?.intValue ?? input + output, "prompt_tokens_details": ["cached_tokens": cached]]
                promptTokens = input
                cachedTokens = cached
                outputTokens = output
                reasoningTokens = ((usage["output_tokens_details"] as? [String: Any])?["reasoning_tokens"] as? NSNumber)?.intValue ?? 0
            }
            if event["type"] as? String == "response.incomplete" || response["status"] as? String == "incomplete" {
                finishReason = "length"
            } else {
                finishReason = calls.isEmpty ? "stop" : "tool_calls"
            }
            return []
        case "response.failed", "error":
            let error = (event["response"] as? [String: Any])?["error"] as? [String: Any] ?? event["error"] as? [String: Any] ?? event
            let code = error["code"] as? String
            let status: Int
            switch code ?? "" {
            case "subscription_sharing_usage_limit_exceeded", "rate_limit_exceeded":
                status = 429
            case "subscription_sharing_usage_unavailable", "subscription_sharing_user_unavailable", "server_error":
                status = 503
            case "subscription_sharing_unsupported_capability", "invalid_request_error":
                status = 400
            default:
                status = 502
            }
            failure = (status, ResponsesBridge.errorMessage(code: code, message: error["message"] as? String, param: error["param"] as? String, status: status), code)
            return []
        default:
            return []
        }
    }

    private func startIfNeeded() -> [Emission] {
        guard !started else {
            return []
        }
        started = true
        return [.start, .chunk(ResponsesStreamTranslator.sse(chunk(delta: ["role": "assistant", "content": ""], finish: nil)))]
    }

    private func chunk(delta: [String: Any], finish: String?) -> [String: Any] {
        return ["id": id, "object": "chat.completion.chunk", "created": created, "model": model, "choices": [["index": 0, "delta": delta, "finish_reason": finish.map { $0 as Any } ?? NSNull()]]]
    }

    static func sse(_ object: [String: Any]) -> Data {
        var data = Data("data: ".utf8)
        data.append((try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8))
        data.append(contentsOf: [10, 10])
        return data
    }

    static func errorJSON(message: String, code: String?) -> Data {
        return (try? JSONSerialization.data(withJSONObject: ["error": ["message": message, "type": "chatgpt", "code": code ?? ""]])) ?? Data()
    }
}
