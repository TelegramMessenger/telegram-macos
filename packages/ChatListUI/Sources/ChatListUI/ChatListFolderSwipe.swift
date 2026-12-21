import AppKit

final class ChatListFolderSwipe {
    private let shell = ChatListShell()

    func startsInCenter(x: CGFloat, bounds: CGRect) -> Bool {
        shell.decide("folderSwipeCenter", .double(Double(x)), .double(Double(bounds.minX)), .double(Double(bounds.maxX))).isTruthy
    }

    func consumesUnpagedScroll(phase: NSEvent.Phase, momentum: NSEvent.Phase, dx: CGFloat, dy: CGFloat, startsInCenter: Bool = false) -> Bool {
        guard !phase.isEmpty || !momentum.isEmpty else { return false }
        return shell.decide("folderSwipeScroll", .string(Self.name(phase)), .string(Self.name(momentum)),
                            .double(Double(dx)), .double(Double(dy)), .bool(startsInCenter)).isTruthy
    }

    private static func name(_ phase: NSEvent.Phase) -> String {
        switch phase {
        case []: return ""
        case .mayBegin: return "mayBegin"
        case .began: return "began"
        case .ended: return "ended"
        case .cancelled: return "cancelled"
        default: return "active"
        }
    }
}
