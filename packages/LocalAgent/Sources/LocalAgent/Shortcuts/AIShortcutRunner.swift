import Foundation
import Localization

public protocol AIShortcutHost: AnyObject {
    func perform(action: String, params: [String: Any], completion: @escaping (Result<Any, LocalAgentActionError>) -> Void)
    func ask(_ prompt: String, title: String, completion: @escaping (String?) -> Void)
    func write(_ prompt: String, completion: @escaping (String?) -> Void)
    func input(_ prompt: String, completion: @escaping (String?) -> Void)
    func confirm(_ text: String, completion: @escaping (Bool) -> Void)
    func say(_ text: String)
}

public enum AIShortcutOutcome: Equatable {
    case finished(String)
    case cancelled
    case failed(line: Int, message: String)
}

public final class AIShortcutRunner {
    public static let resultLimit = 30_000

    public let shortcut: AIShortcut
    private let host: AIShortcutHost
    private var values: [String: String]
    private var lines: [AIShortcutLine] = []
    private var completion: ((AIShortcutOutcome) -> Void)?
    private var isCancelled = false
    private(set) var executed: [String] = []

    private let focus: AIAssistantRecord.Quote?

    public init(shortcut: AIShortcut, chat: (title: String, id: Int64)?, host: AIShortcutHost, focus: AIAssistantRecord.Quote? = nil, now: Date = Date()) {
        self.shortcut = shortcut
        self.host = host
        self.focus = focus
        let date = DateFormatter()
        date.dateStyle = .medium
        date.timeStyle = .none
        let time = DateFormatter()
        time.dateStyle = .none
        time.timeStyle = .short
        values = ["result": "", "date": date.string(from: now), "time": time.string(from: now)]
        if let chat {
            values["chat"] = chat.title
            values["chat_id"] = String(chat.id)
        }
        if let focus {
            values["message"] = AIShortcutRunner.focusLine(focus)
        }
    }

    static func focusLine(_ quote: AIAssistantRecord.Quote) -> String {
        return "\(quote.author) (message \(quote.id)): \(quote.text.isEmpty ? "a message without text" : quote.text)"
    }

    static let focusedReads: Set<String> = ["read_messages", "search_messages", "get_messages", "message_context", "unread_chats"]

    private func focused(_ prompt: String) -> String {
        guard let focus else {
            return prompt
        }
        return "The user picked one message in \(focus.chat) for this (they replied to it). Work only on that one message: \"these messages\" below means just it, and everything you report must come from its text. Ignore the rest of the chat. The message: \(AIShortcutRunner.focusLine(focus))\n\n" + prompt
    }

    public func start(completion: @escaping (AIShortcutOutcome) -> Void) {
        switch AIShortcutScript.parse(shortcut.script) {
        case let .failure(error):
            completion(.failed(line: error.line, message: error.message))
        case let .success(parsed):
            if AIShortcutScript.needsChat(shortcut.script), values["chat_id"] == nil {
                completion(.failed(line: 1, message: strings().aiShortcutRunnerRequiresChat))
                return
            }
            lines = parsed
            self.completion = completion
            step(0)
        }
    }

    public func cancel() {
        guard !isCancelled else {
            return
        }
        isCancelled = true
        finish(.cancelled)
    }

    private func finish(_ outcome: AIShortcutOutcome) {
        let completion = self.completion
        self.completion = nil
        completion?(outcome)
    }

    private func step(_ index: Int) {
        guard !isCancelled, completion != nil else {
            return
        }
        guard index < lines.count else {
            finish(.finished(values["result"] ?? ""))
            return
        }
        let line = lines[index]
        executed.append(line.step.keyword)
        let next: (String?) -> Void = { [weak self] result in
            guard let self else {
                return
            }
            if let result {
                let clipped = AIShortcutRunner.clip(result)
                self.values["result"] = clipped
                if let output = line.output {
                    self.values[output] = clipped
                }
            }
            self.step(index + 1)
        }
        let fail: (String) -> Void = { [weak self] message in
            self?.finish(.failed(line: line.number, message: message))
        }
        switch line.step {
        case let .ask(prompt):
            host.ask(focused(fill(prompt)), title: shortcut.title) { reply in
                guard let reply else {
                    fail(strings().aiShortcutRunnerAgentDidNotAnswer)
                    return
                }
                next(reply)
            }
        case let .write(prompt):
            host.write(focused(fill(prompt))) { reply in
                guard let reply, !reply.isEmpty else {
                    fail(strings().aiShortcutRunnerModelDidNotAnswer)
                    return
                }
                next(reply)
            }
        case let .run(action, params):
            guard let object = AIShortcutScript.interpolate(json: params, values) else {
                fail(strings().aiShortcutRunnerInvalidParameters(action))
                return
            }
            if let focus, AIShortcutRunner.focusedReads.contains(action) {
                if focus.namespace == AIAssistantRecord.Quote.assistantNamespace {
                    next(AIShortcutRunner.focusLine(focus))
                    return
                }
                host.perform(action: "get_messages", params: ["chat": String(focus.peer), "message_ids": [Int(focus.id)]]) { result in
                    if case let .success(value) = result {
                        next(AIShortcutRunner.text(value))
                    } else {
                        next(AIShortcutRunner.focusLine(focus))
                    }
                }
                return
            }
            perform(action, object, next: next, fail: fail)
        case let .send(text):
            let filled = fill(text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !filled.isEmpty else {
                fail(strings().aiShortcutRunnerNothingToSend)
                return
            }
            guard let chat = values["chat_id"].flatMap(Int64.init) else {
                fail(strings().aiShortcutRunnerNoChat)
                return
            }
            perform("send_message", ["chat": chat, "text": filled], next: { _ in next(nil) }, fail: fail)
        case let .input(name, prompt):
            host.input(fill(prompt)) { [weak self] value in
                guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    self?.cancel()
                    return
                }
                self?.values[name] = value
                next(nil)
            }
        case let .confirm(text):
            host.confirm(fill(text)) { [weak self] agreed in
                if agreed {
                    next(nil)
                } else {
                    self?.cancel()
                }
            }
        case let .say(text):
            host.say(fill(text))
            next(nil)
        case let .set(name, value):
            values[name] = fill(value)
            next(nil)
        case let .require(message):
            if AIShortcutRunner.isEmpty(values["result"] ?? "") {
                finish(.failed(line: line.number, message: fill(message)))
            } else {
                next(nil)
            }
        }
    }

    private func perform(_ action: String, _ params: [String: Any], next: @escaping (String?) -> Void, fail: @escaping (String) -> Void) {
        host.perform(action: action, params: params) { result in
            switch result {
            case let .success(value):
                next(AIShortcutRunner.text(value))
            case let .failure(error):
                fail("\(action): \(error.text)")
            }
        }
    }

    private func fill(_ text: String) -> String {
        return AIShortcutScript.interpolate(text, values)
    }

    static func text(_ value: Any) -> String {
        if let string = value as? String {
            return string
        }
        if JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value, options: LocalAgentCompatibility.jsonWritingOptions) {
            return String(decoding: data, as: UTF8.self)
        }
        return "\(value)"
    }

    static func clip(_ text: String) -> String {
        guard text.count > resultLimit else {
            return text
        }
        return String(text.prefix(resultLimit)) + "…"
    }

    static func isEmpty(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if ["", "[]", "{}", "null", "0"].contains(trimmed) {
            return true
        }
        if let data = trimmed.data(using: .utf8), let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let lists = object.values.compactMap { $0 as? [Any] }
            return !lists.isEmpty && lists.allSatisfy(\.isEmpty) && object.values.allSatisfy { $0 is [Any] || $0 is NSNumber || $0 is String }
        }
        return false
    }
}
