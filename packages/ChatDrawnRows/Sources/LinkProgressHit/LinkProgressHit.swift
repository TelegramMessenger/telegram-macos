#if canImport(CoreGraphics)
import CoreGraphics
#else
import Foundation
#endif

package enum LinkProgressHit: Equatable {
    case block(CGRect), button(CGRect)

    package static func resolve(_ anchors: [(id: String, frame: CGRect)], local: CGPoint, pressed: CGPoint) -> Self? {
        guard let anchor = anchors.last(where: { $0.frame.contains(local) }), anchor.frame.contains(pressed) else { return nil }
        if anchor.id == "webpage" || anchor.id == "webpage:action" || anchor.id == "webpage:media" {
            return anchors.last { $0.id == "webpage" && $0.frame.contains(local) }.map { .block($0.frame) }
        }
        return anchor.id.hasPrefix("markup:") ? .button(anchor.frame) : nil
    }
}
