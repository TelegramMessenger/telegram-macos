import Foundation
import LoomCore
import StoryStripInput

final class ChatListFolderSwipe {
    private let shell = ChatListShell()

    func startsInCenter(x: CGFloat, bounds: CGRect) -> Bool {
        shell.decide("folderSwipeCenter", .double(Double(x)), .double(Double(bounds.minX)), .double(Double(bounds.maxX))).isTruthy
    }

    func consumesUnpagedScroll(phase: StoryStripPhase, momentum: StoryStripPhase, dx: CGFloat, dy: CGFloat, startsInCenter: Bool = false) -> Bool {
        guard phase != .none || momentum != .none else { return false }
        return shell.decide("folderSwipeScroll", .string(Self.name(phase)), .string(Self.name(momentum)),
                            .double(Double(dx)), .double(Double(dy)), .bool(startsInCenter)).isTruthy
    }

    private static func name(_ phase: StoryStripPhase) -> String {
        switch phase {
        case .none: return ""
        case .mayBegin: return "mayBegin"
        case .began: return "began"
        case .ended: return "ended"
        case .cancelled: return "cancelled"
        case .changed, .stationary, .other: return "active"
        }
    }
}
