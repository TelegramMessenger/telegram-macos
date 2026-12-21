import Foundation
import InputDataUI
import LoomCore
import Postbox

struct ChatHistoryTextSelectionLoom {
    enum Action: String {
        case idle, text, messages
    }

    enum Endpoint: String {
        case begin, end, top, bottom
    }

    struct Span {
        let rows: ClosedRange<Int>
        let reversed: Bool
        let action: Action
    }

    struct DragStep {
        let running: Bool
        let confirmed: Bool
        let consume: Bool
        let scroll: Bool
        let action: Action
    }

    private enum Reversal: String {
        case remove, restore
    }

    private static let document = try? LoomScreenSource.bundled(id: "chat.history.text-selection", bundle: .module).bundledDocument()

    private static func request(_ event: String, _ arguments: [Value]) -> Value? {
        let storage = Thread.current.threadDictionary
        let key = "ChatUI.HistoryTextSelection"
        let runtime: LoomRuntime
        if let existing = storage[key] as? LoomRuntime {
            runtime = existing
        } else {
            guard let document else { return nil }
            runtime = LoomRuntime(document: document, trust: .app)
            storage[key] = runtime
        }
        guard runtime.handle(event, arguments) else { return nil }
        return runtime.value(of: "output")
    }

    static func drag(started: Bool, anchor: Bool, popover: Bool, selecting: Bool, clickCount: Int, confirmed: Bool, crossedThreshold: Bool, pressure: Bool) -> DragStep? {
        guard case let .record(result)? = request("drag", [.bool(started), .bool(anchor), .bool(popover), .bool(selecting), .int(clickCount), .bool(confirmed), .bool(crossedThreshold), .bool(pressure)]),
              let action = result["action"]?.asString.flatMap(Action.init(rawValue:)) else { return nil }
        return DragStep(running: result["running"]?.isTruthy == true, confirmed: result["confirmed"]?.isTruthy == true,
                        consume: result["consume"]?.isTruthy == true, scroll: result["scroll"]?.isTruthy == true, action: action)
    }

    static func scrolled(selecting: Bool, pressure: Bool) -> (action: Action, consume: Bool)? {
        guard case let .record(result)? = request("scrolled", [.bool(selecting), .bool(pressure)]),
              let action = result["action"]?.asString.flatMap(Action.init(rawValue:)) else { return nil }
        return (action, result["consume"]?.isTruthy == true)
    }

    static func beginsMessageSelection(inBubble: Bool, selecting: Bool, bubbled: Bool) -> Bool {
        request("beginMessage", [.bool(inBubble), .bool(selecting), .bool(bubbled)])?.isTruthy == true
    }

    static func span(anchor: Int, target: Int, count: Int, text: Bool, selecting: Bool, inBubble: Bool?, bubbled: Bool, inside: Bool, character: Bool, verticalDistance: CGFloat) -> Span? {
        guard case let .record(result)? = request("rows", [.int(anchor), .int(target), .int(count), .bool(text), .bool(selecting), inBubble.map(Value.bool) ?? .null,
                                                           .bool(bubbled), .bool(inside), .bool(character), .double(Double(verticalDistance))]),
              let first = result["first"]?.asInt, let last = result["last"]?.asInt, first <= last,
              let action = result["action"]?.asString.flatMap(Action.init(rawValue:)) else { return nil }
        return Span(rows: first ... last, reversed: result["reversed"]?.isTruthy == true, action: action)
    }

    static func endpoints(row: Int, span: Span, reversible: Bool, intersections: [Bool], direction: Double) -> [(Endpoint, Endpoint)?] {
        let arguments: [Value] = [.int(row), .int(span.rows.lowerBound), .int(span.rows.upperBound), .bool(span.reversed), .bool(reversible),
                                  .list(intersections.map(Value.bool)), .double(direction)]
        return (request("endpoints", arguments)?.asList ?? []).map { value in
            guard let pair = value.asList, pair.count == 2, let start = pair[0].asString.flatMap(Endpoint.init(rawValue:)),
                  let end = pair[1].asString.flatMap(Endpoint.init(rawValue:)) else { return nil }
            return (start, end)
        }
    }

    static func changedMessages(_ changed: Set<MessageId>, before: Set<MessageId>, after: Set<MessageId>, selecting: Bool) -> Set<MessageId>? {
        let candidates = Array(changed.union(before.symmetricDifference(after)))
        let facts = candidates.map { id in
            Value.record(LoomRecord(["changed": .bool(changed.contains(id)), "before": .bool(before.contains(id)), "after": .bool(after.contains(id))]))
        }
        guard let indices = request("changed", [.list(facts), .bool(selecting)])?.asList else { return nil }
        return Set(indices.compactMap { $0.asInt }.filter(candidates.indices.contains).map { candidates[$0] })
    }

    static func restoreMessages(_ changed: inout Set<MessageId>, inRange: Set<MessageId>, selected: Set<MessageId>, selecting: Bool) -> Set<MessageId> {
        let candidates = Array(changed)
        guard case let .record(result)? = request("leaving", [.list(candidates.map { .bool(inRange.contains($0)) }), .bool(selecting)]),
              let action = result["action"]?.asString.flatMap(Reversal.init(rawValue:)), let indices = result["indices"]?.asList else { return selected }
        let leaving = Set(indices.compactMap { $0.asInt }.filter(candidates.indices.contains).map { candidates[$0] })
        changed.subtract(leaving)
        switch action {
        case .remove: return selected.subtracting(leaving)
        case .restore: return selected.union(leaving)
        }
    }
}
