import Foundation
import TelegramCore
import SwiftSignalKit

public struct AIAssistantForwardStep: Equatable {
    public enum Content: Equatable {
        case original(peer: Int64, namespace: Int32, id: Int32)
        case text(String, [MessageTextEntity])
        case file(URL, LocalAgentFile.Kind, caption: String, entities: [MessageTextEntity])
    }

    public let content: Content
    public let replyTo: Int?
}

public enum AIAssistantForwardPlan {
    public static let maxText = 4000
    public static let maxCaption = 1024

    public static func preparedSteps(_ records: [AIAssistantRecord], files: [Int32: (URL, LocalAgentFile.Kind)]) -> Signal<[AIAssistantForwardStep]?, NoError> {
        var preparation: Signal<[Int32: (String, [MessageTextEntity])]?, NoError> = .single([:])
        for record in records where record.kind == .text && !record.outgoing {
            preparation = preparation |> mapToSignal { parsed in
                guard let parsed else { return .single(nil) }
                return AIAssistantMarkdown.importText(record.text.trimmingCharacters(in: .whitespacesAndNewlines)) |> map { value in
                    guard let value else { return nil }
                    var result = parsed
                    result[record.id] = value
                    return result
                }
            }
        }
        return preparation |> map { parsed in
            parsed.map { steps(records, parsed: $0, file: { files[$0.id] }) }
        }
    }

    public static func steps(_ records: [AIAssistantRecord], parsed: [Int32: (String, [MessageTextEntity])] = [:], file: (AIAssistantRecord) -> (URL, LocalAgentFile.Kind)?) -> [AIAssistantForwardStep] {
        var steps: [AIAssistantForwardStep] = []
        var originals: [String: Int] = [:]
        var copies: [Int32: Int] = [:]
        for record in records where record.kind == .text {
            var reply: Int?
            if let replyTo = record.replyTo, let index = copies[replyTo] {
                reply = index
            } else if let quote = record.quote {
                let key = "\(quote.peer):\(quote.namespace):\(quote.id)"
                if let index = originals[key] {
                    reply = index
                } else {
                    steps.append(AIAssistantForwardStep(content: .original(peer: quote.peer, namespace: quote.namespace, id: quote.id), replyTo: nil))
                    originals[key] = steps.count - 1
                    reply = steps.count - 1
                }
            }
            let (text, entities) = body(record, parsed: parsed[record.id])
            let first = steps.count
            if let (url, kind) = file(record) {
                let fits = (text as NSString).length <= maxCaption
                steps.append(AIAssistantForwardStep(content: .file(url, kind, caption: fits ? text : "", entities: fits ? entities : []), replyTo: reply))
                if !fits {
                    steps += chunks(text, entities).map { AIAssistantForwardStep(content: .text($0.0, $0.1), replyTo: reply) }
                }
            } else if !text.isEmpty {
                steps += chunks(text, entities).map { AIAssistantForwardStep(content: .text($0.0, $0.1), replyTo: reply) }
            }
            if steps.count > first {
                copies[record.id] = first
            }
        }
        return steps
    }

    public static func referenced(_ steps: [AIAssistantForwardStep]) -> Set<Int> {
        return Set(steps.compactMap(\.replyTo))
    }

    static func body(_ record: AIAssistantRecord, parsed: (String, [MessageTextEntity])? = nil) -> (String, [MessageTextEntity]) {
        let trimmed = record.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if record.outgoing {
            return (trimmed, [])
        }
        return parsed ?? (String(decoding: trimmed.utf16.prefix(400_000), as: UTF16.self), [])
    }

    static func chunks(_ text: String, _ entities: [MessageTextEntity]) -> [(String, [MessageTextEntity])] {
        let string = text as NSString
        guard string.length > maxText else {
            return [(text, entities)]
        }
        var result: [(String, [MessageTextEntity])] = []
        var start = 0
        while start < string.length {
            var end = min(start + maxText, string.length)
            if end < string.length {
                let window = NSRange(location: start, length: end - start)
                let newline = string.range(of: "\n", options: .backwards, range: window)
                if newline.location != NSNotFound, newline.location > start + maxText / 2 {
                    end = newline.location + 1
                } else {
                    end = string.rangeOfComposedCharacterSequence(at: end - 1).location
                    end = max(end, start + 1)
                }
            }
            let piece = string.substring(with: NSRange(location: start, length: end - start))
            let clipped = entities.compactMap { entity -> MessageTextEntity? in
                let lower = max(entity.range.lowerBound, start)
                let upper = min(entity.range.upperBound, end)
                guard lower < upper else {
                    return nil
                }
                return MessageTextEntity(range: (lower - start) ..< (upper - start), type: entity.type)
            }
            let trimmed = piece.trimmingCharacters(in: .newlines)
            if !trimmed.isEmpty {
                result.append((piece, clipped))
            }
            start = end
        }
        return result
    }
}
