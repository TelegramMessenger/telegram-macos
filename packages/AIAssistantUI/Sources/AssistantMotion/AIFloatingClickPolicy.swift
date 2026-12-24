import Foundation
import PlatformServices

package enum AIFloatingClickPolicy {
    package enum Source: String {
        case mainWindow = "main window"
        case otherApp = "another app"
        case overlay = "overlay"
    }

    package enum Decision: Equatable {
        case pass
        case keep(redispatch: Bool)
        case dismissPopups
        case close(swallow: Bool)
    }

    package struct Context {
        package var source: Source
        package var point: CGPoint
        package var panel: CGRect?
        package var shields: [CGRect]
        package var popups: [CGRect]
        package var hitsPanel: Bool
        package var opening: Bool
        package var modal: Bool

        package init(source: Source, point: CGPoint, panel: CGRect? = nil, shields: [CGRect] = [], popups: [CGRect] = [], hitsPanel: Bool = false, opening: Bool = false, modal: Bool = false) {
            self.source = source
            self.point = point
            self.panel = panel
            self.shields = shields
            self.popups = popups
            self.hitsPanel = hitsPanel
            self.opening = opening
            self.modal = modal
        }
    }

    package static let slack: CGFloat = 2

    package static func screenPoint(quartz: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        return CGPoint(x: quartz.x, y: primaryHeight - quartz.y)
    }

    package static func movedLocation(stored: CGPoint, screen: CGPoint, frame: CGRect) -> CGPoint? {
        let current = CGPoint(x: screen.x - NSMinX(frame), y: screen.y - NSMinY(frame))
        guard abs(current.x - stored.x) > 1 || abs(current.y - stored.y) > 1 else {
            return nil
        }
        return current
    }

    static func isShielded(_ point: CGPoint, panel: CGRect?, shields: [CGRect]) -> Bool {
        guard let panel else {
            return false
        }
        return ([panel] + shields).contains { !NSIsEmptyRect($0) && NSInsetRect($0, -slack, -slack).covers(point) }
    }

    package static func decide(_ context: Context) -> Decision {
        guard context.panel != nil else {
            return .pass
        }
        let inPopup = context.popups.contains { $0.normalized.covers(context.point) }
        let shielded = inPopup || isShielded(context.point, panel: context.panel, shields: context.shields)
        switch context.source {
        case .overlay:
            if shielded || context.hitsPanel || context.opening || context.modal || !context.popups.isEmpty {
                return .pass
            }
            return .close(swallow: true)
        case .mainWindow, .otherApp:
            if shielded {
                return .keep(redispatch: !inPopup)
            }
            if context.opening || context.modal {
                return .pass
            }
            if !context.popups.isEmpty {
                return .dismissPopups
            }
            return .close(swallow: context.source == .mainWindow)
        }
    }
}
