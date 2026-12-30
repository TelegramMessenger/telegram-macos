import Foundation
import LoomCore
import PlatformServices

final class ChatListFolderSwipe {
    private let decide: (String, [Value]) -> Value

    init(decide: @escaping (String, [Value]) -> Value = ChatListShell().decide(_:arguments:)) {
        self.decide = decide
    }

    func startsInCenter(x: CGFloat, bounds: CGRect) -> Bool {
        decide("folderSwipeCenter", [.double(Double(x)), .double(Double(bounds.minX)), .double(Double(bounds.maxX))]).isTruthy
    }

    func consumesUnpagedScroll(phase: PlatformScrollPhase, momentum: PlatformScrollPhase, dx: CGFloat, dy: CGFloat, startsInCenter: Bool = false) -> Bool {
        guard phase != .none || momentum != .none else { return false }
        return decide("folderSwipeScroll", [.string(Self.name(phase)), .string(Self.name(momentum)),
                                            .double(Double(dx)), .double(Double(dy)), .bool(startsInCenter)]).isTruthy
    }

    private static func name(_ phase: PlatformScrollPhase) -> String {
        switch phase {
        case .none: return ""
        case .mayBegin: return "mayBegin"
        case .began: return "began"
        case .active: return "active"
        case .ended: return "ended"
        case .cancelled: return "cancelled"
        }
    }
}
