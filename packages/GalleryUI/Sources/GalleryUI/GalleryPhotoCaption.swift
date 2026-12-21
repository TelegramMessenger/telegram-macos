import Foundation
import LoomUI

final class GalleryPhotoCaption {
    let text: LoomCoreTextBackend.Label
    private(set) var layout: LoomHostTextLayout?
    var menuSelection: String?

    static func trimmed(_ caption: String) -> String {
        let string = caption as NSString
        return string.length > 0 && string.character(at: 0) == 0x0A ? string.substring(from: 1) : caption
    }

    init(_ text: LoomCoreTextBackend.Label) {
        self.text = text
    }

    var size: CGSize {
        return layout?.size ?? .zero
    }

    func measure(width: CGFloat) {
        layout = text.layout(width: width, alignment: .natural)
    }
}
