import Foundation

public enum UserInputKind: UInt8, Hashable, Codable {
    case trackpad
    case momentum
    case wheel
    case keyboard
    case scroller
    case accessibility
    case selectionAutoscroll
}

public enum InputPhase: Hashable, Codable {
    case idle
    case tracking(UserInputKind)
    case momentum
}

public struct LockId: Hashable, Comparable, Codable {
    public let raw: UInt64

    public init(raw: UInt64) {
        self.raw = raw
    }

    public static func < (a: LockId, b: LockId) -> Bool {
        a.raw < b.raw
    }
}

public enum LockKind: UInt8, Hashable, Codable {
    case menu
    case reactionPicker
    case expansion
    case swipe
    case hoverPanel
    case tooltip

    public var isSoft: Bool {
        self == .hoverPanel || self == .tooltip
    }

    public var isHard: Bool { !isSoft }
}

public struct LockRequest: Hashable {
    public var id: LockId
    public var key: RowKey
    public var pointPx: Px
    public var screenYPx: Px
    public var kind: LockKind
    public var streaming: Bool

    public init(id: LockId, key: RowKey, pointPx: Px, screenYPx: Px, kind: LockKind, streaming: Bool = false) {
        self.id = id
        self.key = key
        self.pointPx = pointPx
        self.screenYPx = screenYPx
        self.kind = kind
        self.streaming = streaming
    }
}
