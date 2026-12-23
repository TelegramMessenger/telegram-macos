import Foundation; import PlatformServices

package enum LinkProgressHit: Equatable {
    case block(CGRect), button(CGRect)

    package static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case let (.block(a), .block(b)), let (.button(a), .button(b)): return NSEqualRects(a.normalized, b.normalized)
        default: return false
        }
    }

    package static func resolve(_ anchors: [(id: String, frame: CGRect)], local: CGPoint, pressed: CGPoint) -> Self? {
        guard let anchor = anchors.last(where: { NSPointInRect(local, $0.frame.normalized) }), NSPointInRect(pressed, anchor.frame.normalized) else { return nil }
        if anchor.id == "webpage" || anchor.id == "webpage:action" || anchor.id == "webpage:media" {
            return anchors.last { $0.id == "webpage" && NSPointInRect(local, $0.frame.normalized) }.map { .block($0.frame) }
        }
        return anchor.id.hasPrefix("markup:") ? .button(anchor.frame) : nil
    }
}
