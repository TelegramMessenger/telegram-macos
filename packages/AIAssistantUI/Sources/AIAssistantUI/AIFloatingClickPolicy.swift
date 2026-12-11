import Foundation
import CoreGraphics

enum AIFloatingClickPolicy {
    enum Source: String {
        case mainWindow = "main window"
        case otherApp = "another app"
        case overlay = "overlay"
    }

    enum Decision: Equatable {
        case pass
        case keep(redispatch: Bool)
        case dismissPopups
        case close(swallow: Bool)
    }

    struct Context {
        var source: Source
        var point: NSPoint
        var panel: NSRect?
        var shields: [NSRect] = []
        var popups: [NSRect] = []
        var hitsPanel = false
        var opening = false
        var modal = false
    }

    static let slack: CGFloat = 2

    static func screenPoint(quartz: CGPoint, primaryHeight: CGFloat) -> NSPoint {
        return NSPoint(x: quartz.x, y: primaryHeight - quartz.y)
    }

    static func movedLocation(stored: NSPoint, screen: NSPoint, frame: NSRect) -> NSPoint? {
        let current = NSPoint(x: screen.x - frame.minX, y: screen.y - frame.minY)
        guard abs(current.x - stored.x) > 1 || abs(current.y - stored.y) > 1 else {
            return nil
        }
        return current
    }

    static func isShielded(_ point: NSPoint, panel: NSRect?, shields: [NSRect]) -> Bool {
        guard let panel else {
            return false
        }
        return ([panel] + shields).contains { !$0.isEmpty && $0.insetBy(dx: -slack, dy: -slack).contains(point) }
    }

    static func decide(_ context: Context) -> Decision {
        guard context.panel != nil else {
            return .pass
        }
        let inPopup = context.popups.contains { $0.contains(context.point) }
        let shielded = inPopup || isShielded(context.point, panel: context.panel, shields: context.shields)
        switch context.source {
        case .overlay:
            if shielded || context.hitsPanel || context.opening || context.modal || !context.popups.isEmpty {
                return .pass
            }
            return .close(swallow: true)
        case .mainWindow:
            if shielded {
                return .keep(redispatch: !inPopup)
            }
            if context.opening || context.modal {
                return .pass
            }
            if !context.popups.isEmpty {
                return .dismissPopups
            }
            return .close(swallow: true)
        case .otherApp:
            if shielded {
                return .keep(redispatch: !inPopup)
            }
            if context.opening || context.modal {
                return .pass
            }
            if !context.popups.isEmpty {
                return .dismissPopups
            }
            return .close(swallow: false)
        }
    }
}
