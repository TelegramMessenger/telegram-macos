import Foundation
import PlatformServices

package enum AIFloatingViewport {
    static let duckReach: CGFloat = 78
    static let soapReach: CGFloat = 116
    static let panelMargin: CGFloat = 40
    package static let settle: TimeInterval = 0.4

    package struct State: Equatable {
        package var space: CGRect
        package var bubbleCenter: CGPoint
        package var soap: Bool
        package var panel: CGRect?
        package var animating: Bool

        package init(space: CGRect, bubbleCenter: CGPoint, soap: Bool, panel: CGRect?, animating: Bool) {
            self.space = space
            self.bubbleCenter = bubbleCenter
            self.soap = soap
            self.panel = panel
            self.animating = animating
        }

        package static func == (lhs: State, rhs: State) -> Bool {
            NSEqualRects(lhs.space, rhs.space) && NSEqualPoints(lhs.bubbleCenter, rhs.bubbleCenter) && lhs.soap == rhs.soap && lhs.panel.matches(rhs.panel)
                && lhs.animating == rhs.animating
        }
    }

    package static func rect(_ state: State) -> CGRect {
        let space = state.space
        guard !state.animating, !NSIsEmptyRect(space) else {
            return space
        }
        let reach = state.soap ? max(duckReach, soapReach) : duckReach
        var rect = NSMakeRect(state.bubbleCenter.x - reach, state.bubbleCenter.y - reach, reach * 2, reach * 2)
        if let panel = state.panel, !NSIsEmptyRect(panel) {
            rect = NSUnionRect(rect, NSInsetRect(panel, -panelMargin, -panelMargin))
        }
        let minX = max(NSMinX(rect), NSMinX(space)), maxX = min(NSMaxX(rect), NSMaxX(space))
        let minY = max(NSMinY(rect), NSMinY(space)), maxY = min(NSMaxY(rect), NSMaxY(space))
        guard minX < maxX, minY < maxY else {
            return space
        }
        let clipped = NSMakeRect(minX, minY, maxX - minX, maxY - minY)
        let left = minX.rounded(.down), top = minY.rounded(.down)
        return NSMakeRect(left, top, NSMaxX(clipped).rounded(.up) - left, NSMaxY(clipped).rounded(.up) - top)
    }

    package static func screenFrame(_ local: CGRect, space: CGRect, flipped: Bool) -> CGRect {
        let y = flipped ? NSMaxY(space) - NSMaxY(local) : NSMinY(space) + NSMinY(local)
        return NSMakeRect(NSMinX(space) + NSMinX(local), y, NSWidth(local), NSHeight(local))
    }
}
