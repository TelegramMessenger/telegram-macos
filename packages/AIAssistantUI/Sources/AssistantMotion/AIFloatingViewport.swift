import Foundation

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
    }

    package static func rect(_ state: State) -> CGRect {
        let space = state.space
        guard !state.animating, !space.isEmpty else {
            return space
        }
        let reach = state.soap ? max(duckReach, soapReach) : duckReach
        var rect = CGRect(x: state.bubbleCenter.x - reach, y: state.bubbleCenter.y - reach, width: reach * 2, height: reach * 2)
        if let panel = state.panel, !panel.isEmpty {
            rect = rect.union(panel.insetBy(dx: -panelMargin, dy: -panelMargin))
        }
        let minX = max(rect.minX, space.minX), maxX = min(rect.maxX, space.maxX)
        let minY = max(rect.minY, space.minY), maxY = min(rect.maxY, space.maxY)
        guard minX < maxX, minY < maxY else {
            return space
        }
        let clipped = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let left = minX.rounded(.down), top = minY.rounded(.down)
        return CGRect(x: left, y: top, width: clipped.maxX.rounded(.up) - left, height: clipped.maxY.rounded(.up) - top)
    }

    package static func screenFrame(_ local: CGRect, space: CGRect, flipped: Bool) -> CGRect {
        let y = flipped ? space.maxY - local.maxY : space.minY + local.minY
        return CGRect(x: space.minX + local.minX, y: y, width: local.width, height: local.height)
    }
}
