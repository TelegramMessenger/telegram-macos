import Foundation

public struct PeerMediaProfilePageLayout {
    public let headerOverflow: CGFloat?
    public let tabsHeight: CGFloat
    public let cornerRadius: CGFloat

    public init(headerOverflow: CGFloat?, tabsHeight: CGFloat, cornerRadius: CGFloat) {
        self.headerOverflow = headerOverflow
        self.tabsHeight = tabsHeight
        self.cornerRadius = cornerRadius
    }

    public var topInset: CGFloat {
        headerOverflow.map { $0 + tabsHeight } ?? 0
    }

    public func maskTop(scrollOffset: CGFloat, blurEnabled: Bool) -> CGFloat? {
        guard headerOverflow != nil else { return nil }
        let minimumTop = blurEnabled ? -cornerRadius : topInset
        return max(minimumTop, -scrollOffset)
    }

    public func preservedOffset(_ offset: CGFloat, previousInset: CGFloat) -> CGFloat? {
        previousInset == topInset ? nil : offset + previousInset - topInset
    }
}

public struct PeerMediaPaneScroll: Equatable {
    public enum Target: Equatable { case inner, outer }

    public let target: Target
    public let pinsOuter: Bool

    public init(isPinned: Bool, innerOffset: CGFloat, delta: CGFloat, holdsPane: Bool) {
        let inside = isPinned || innerOffset > 0
        let leaves = inside && delta > 0 && innerOffset <= 0 && !holdsPane
        target = inside && !leaves ? .inner : .outer
        pinsOuter = leaves
    }
}
