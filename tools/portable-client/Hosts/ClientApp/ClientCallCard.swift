import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientCallCard {
    static let dateGap: CGFloat = 10
    static let icon = CGSize(width: 30, height: 30), arrow = CGSize(width: 9, height: 9)

    var title, subtitle: ClientRun
    let marks: [(name: String, frame: CGRect)]
    let height: CGFloat
    let textX: CGFloat
    let subtitleX: CGFloat
    let lineGap: CGFloat
    let canCall: Bool

    static func handles(_ message: Message) -> Bool {
        guard message.media.count == 1, let action = message.media.first as? TelegramMediaAction else { return false }
        switch action.action {
        case .phoneCall, .conferenceCall: return true
        default: return false
        }
    }

    init?(_ message: Message, _ events: ClientEvents, incoming: Bool, now: Int32 = Int32(Date().timeIntervalSince1970)) {
        var facts: [String: Value] = ["outgoing": .bool(!message.flags.contains(.Incoming)), "incoming": .bool(incoming), "bubbled": true]
        let seconds: Int32?
        switch (message.media.first as? TelegramMediaAction)?.action {
        case let .phoneCall(_, _, duration, isVideo):
            facts["video"] = .bool(isVideo)
            seconds = duration
        case let .conferenceCall(call):
            facts.merge(["group": true, "missed": .bool(call.flags.contains(.isMissed)), "timestamp": .int(Int(message.timestamp)), "now": .int(Int(now)), "missedTimeout": 30]) { $1 }
            seconds = call.duration
        default: return nil
        }
        facts["duration"] = seconds.map { .int(Int($0)) } ?? .null
        guard let plan = events.call(facts), let sizes = events.callSizes, let icon = Self.image(plan["button"]), let arrow = Self.image(plan["arrow"]) else { return nil }
        func size(_ name: String) -> CGFloat { CGFloat(sizes[name]?.asDouble ?? 0) }
        func run(_ name: String, _ color: String) -> ClientRun {
            let span = plan[name]?.asList?.first?.fields
            return ClientRun(text: span?["text"]?.asString ?? "", size: CGFloat(span?["size"]?.asDouble ?? 13), weight: span?["weight"]?.asString ?? "regular", color: "palette.\(color)_\(incoming ? "incoming" : "outgoing")")
        }
        title = run("titleSpans", "textBubble")
        subtitle = run("subtitleSpans", "grayTextBubble")
        (height, textX, lineGap) = (size("height"), size("textX"), size("lineGap"))
        subtitleX = textX + Self.arrow.width + size("arrowGap")
        marks = [(icon, CGRect(origin: CGPoint(x: 0, y: ((height - Self.icon.height) / 2).rounded(.down)), size: Self.icon)),
                 (arrow, CGRect(origin: CGPoint(x: textX, y: height - size("arrowBottom") - Self.arrow.height), size: Self.arrow))]
        canCall = plan["canCall"]?.isTruthy == true
    }

    private static func image(_ value: Value?) -> String? {
        guard let name = value?.fields?["icon"]?.asString, let color = value?.fields?["color"]?.asString else { return nil }
        return "theme:\(name):palette." + color.replacingOccurrences(of: "BubbleIncoming", with: "Bubble_incoming").replacingOccurrences(of: "BubbleOutgoing", with: "Bubble_outgoing")
    }
}
