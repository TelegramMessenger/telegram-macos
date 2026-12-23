import Foundation; import PlatformServices

public struct ChatRowGeometry {
    public static var adminBadgePadding: PlatformEdgeInsets {
        let metrics = ChatHistoryMetrics.current
        return PlatformEdgeInsets(top: metrics.adminBadgeInset, left: metrics.adminBadgeInset, bottom: metrics.adminBadgeInset, right: metrics.adminBadgeTrailingInset)
    }

    public static func listAdminBadgeSpacing(statusWidth: CGFloat) -> CGFloat {
        let metrics = ChatHistoryMetrics.current
        return metrics.plainAdminBadgeGap + max(0, statusWidth - metrics.plainAdminBadgeStatusOverlap)
    }

    @inline(__always) public static func avatarFrame(leftInset: CGFloat, rowHeight: CGFloat, isBubbled: Bool) -> NSRect {
        let metrics = ChatHistoryMetrics.current
        let size = metrics.avatarSize
        return NSRect(x: leftInset + metrics.avatarShift, y: isBubbled ? rowHeight - size : 6, width: size, height: size)
    }
}
