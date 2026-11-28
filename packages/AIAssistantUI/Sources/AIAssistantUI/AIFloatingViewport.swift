import Foundation
import CoreGraphics

enum AIFloatingViewport {
    static let duckReach: CGFloat = 78
    static let soapReach: CGFloat = 116
    static let panelMargin: CGFloat = 40
    static let settle: CFTimeInterval = 0.4

    struct State: Equatable {
        var space: CGRect
        var bubbleCenter: CGPoint
        var soap: Bool
        var panel: CGRect?
        var animating: Bool
    }

    static func rect(_ state: State) -> CGRect {
        guard !state.animating, !state.space.isEmpty else {
            return state.space
        }
        let reach = state.soap ? max(duckReach, soapReach) : duckReach
        var rect = CGRect(x: state.bubbleCenter.x - reach, y: state.bubbleCenter.y - reach, width: reach * 2, height: reach * 2)
        if let panel = state.panel, !panel.isEmpty {
            rect = rect.union(panel.insetBy(dx: -panelMargin, dy: -panelMargin))
        }
        let clipped = rect.intersection(state.space).integral
        guard !clipped.isNull, !clipped.isEmpty else {
            return state.space
        }
        return clipped
    }

    static func screenFrame(_ local: CGRect, space: CGRect, flipped: Bool) -> CGRect {
        let y = flipped ? space.maxY - local.maxY : space.minY + local.minY
        return CGRect(x: space.minX + local.minX, y: y, width: local.width, height: local.height)
    }
}
