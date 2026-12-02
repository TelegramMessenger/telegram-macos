import Foundation
import LoomCore

extension ChatHeaderDocumentLayout {
    static func placement(_ value: Value) -> Value {
        guard case var .record(fields) = value else { return value }
        for key in ["duration", "curve", "exit", "fade"] where fields[key] != nil {
            fields[key] = .null
        }
        return .record(fields)
    }

    static func keeping(_ value: Value, previous: Value?) -> Value {
        guard let previous, previous != value, placement(previous) == placement(value) else { return value }
        return previous
    }

    static func keepingAppearFade(_ next: Value, pending: Value?) -> Value {
        guard case var .record(fields) = next, fields["fade"]?.text.isEmpty ?? true,
              case let .record(previous)? = pending, let fade = previous["fade"], !fade.text.isEmpty,
              case let .record(slot)? = fields["slot"], case let .record(previousSlot)? = previous["slot"],
              slot["key"] == previousSlot["key"], fields["shown"] == .bool(true) else { return next }
        fields["fade"] = fade
        return .record(fields)
    }
}
