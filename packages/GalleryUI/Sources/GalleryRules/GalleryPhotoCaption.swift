import Foundation
import LoomUI

package final class GalleryPhotoCaption {
    package let text: LoomCoreTextBackend.Label
    package private(set) var layout: LoomHostTextLayout?
    package var menuSelection: String?

    package static func trimmed(_ caption: String) -> String {
        let string = caption as NSString
        return string.length > 0 && string.character(at: 0) == 0x0A ? string.substring(from: 1) : caption
    }

    package init(_ text: LoomCoreTextBackend.Label) {
        self.text = text
    }

    package var size: CGSize {
        return layout?.size ?? .zero
    }

    package func measure(width: CGFloat) {
        layout = text.layout(width: width, alignment: .natural)
    }
}
