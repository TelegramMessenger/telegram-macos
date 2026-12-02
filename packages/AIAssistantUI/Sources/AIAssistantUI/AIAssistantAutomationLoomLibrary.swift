import AppKit
import DocumentXPC
import LocalAgent
import Localization
import LoomCore
import LoomTelegram
import SwiftSignalKit

public enum AIAssistantAutomationLoomLibrary {
    static func make() -> LoomLibraries {
        let request = AIAssistantAutomationRequest()
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementAction("ai.setAutomationPaused") { args, call in
            guard args.count == 3, let id = args[1].asInt else { return }
            let paused = args[2].isTruthy
            request.perform(args[0].text, call: call, result: [.bool(paused)]) {
                $0.pauseAutomation(id: id, paused: paused)
            }
        }
        libraries.implementAction("ai.deleteAutomation") { args, call in
            guard args.count == 2, let id = args[1].asInt else { return }
            request.perform(args[0].text, call: call, result: []) {
                $0.removeAutomation(id: id)
            }
        }
        return libraries
    }

    public static func install(_ libraries: LoomLibraries) {
        libraries.implementSource("ai.automationMarkdown") { args, _, update in
            let text = args.first?.asString ?? ""
            update(literalMarkdown(text))
            guard let request = parseMarkdown(text, completion: { value in
                if let value { update(value) }
            }) else { return {} }
            return { request.cancel() }
        }
    }

    public static func title(for automation: LocalAgentAutomation) -> String {
        automation.kind == .watch ? L.aiAssistant.automationControllerWatch : L.aiAssistant.automationControllerAutomation
    }

    public static func state(for automation: LocalAgentAutomation) -> [String: Value] {
        [
            "automation": .record([
                "id": .int(automation.id),
                "kind": .string(automation.kind.rawValue),
                "title": .string(automation.title),
                "everyMinutes": .int(automation.everyMinutes),
                "nextRun": automation.nextRun.map { .double($0.timeIntervalSince1970) } ?? .null,
                "instructions": .string(automation.instructions),
                "lastResult": .string(automation.lastResult ?? ""),
            ]),
            "paused": .bool(automation.paused),
        ]
    }

    static func literalMarkdown(_ text: String) -> Value {
        markdownValue(String(decoding: text.utf16.prefix(DocumentTextPolicy.maximumTextUnits), as: UTF16.self))
    }

    static func parseMarkdown(_ text: String, completion: @escaping (Value?) -> Void) -> DocumentCancellation? {
        guard !text.isEmpty, text.utf8.count <= DocumentTextPolicy.maximumInputBytes else { return nil }
        return DocumentClient.fast.importInlineMarkdown(data: Data(text.utf8)) { value in
            completion(value.map { markdownValue(AIAssistantMarkdown.filteredDisplay($0)) })
        }
    }

    private static func markdownValue(_ text: String, spans: Value = .null) -> Value {
        .record(["text": .string(text), "spans": spans])
    }

    private static func markdownValue(_ markdown: DocumentInlineMarkdown) -> Value {
        guard !markdown.entities.isEmpty else { return markdownValue(markdown.text) }
        let text = markdown.text as NSString
        var spans: [Value] = []
        var offset = 0
        for entity in markdown.entities {
            let start = entity.range.lowerBound
            if start > offset {
                spans.append(.string(text.substring(with: NSRange(location: offset, length: start - offset))))
            }
            var span: [String: Value] = ["text": .string(text.substring(with: NSRange(location: start, length: entity.range.count)))]
            switch entity.type {
            case .Bold: span["weight"] = .string("bold")
            case .Italic: span["italic"] = .bool(true)
            case .Code, .Pre: span["mono"] = .bool(true)
            case .Strikethrough: span["strike"] = .bool(true)
            case let .TextUrl(url): span["link"] = .string(url)
            case .Spoiler, .BlockQuote: break
            }
            spans.append(.record(span))
            offset = entity.range.upperBound
            if spans.count > LoomSpans.maxSpans { return markdownValue(markdown.text) }
        }
        if offset < text.length { spans.append(.string(text.substring(from: offset))) }
        return markdownValue(markdown.text, spans: spans.count <= LoomSpans.maxSpans ? .list(spans) : .null)
    }
}

private final class AIAssistantAutomationRequest {
    private let disposable = MetaDisposable()

    func perform(_ event: String, call: LoomCall, result: [Value], operation: @escaping (LocalAgentClient) -> Result<Void, LocalAgentError>) {
        disposable.set((AIAssistantService.shared.perform(operation) |> deliverOnMainQueue).start(error: { error in
            call.send(event, [.string(AIAssistantChatContents.describe(error))] + result)
        }, completed: {
            call.send(event, [.string("")] + result)
        }))
    }

    deinit {
        disposable.dispose()
    }
}
