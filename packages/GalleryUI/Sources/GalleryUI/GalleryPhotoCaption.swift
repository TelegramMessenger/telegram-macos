import AppKit
import LoomUI
import TGUIKit

final class GalleryPhotoCaption {
    let text: NSAttributedString
    private(set) var layout: LoomHostTextLayout?
    var menuSelection: String?

    init(_ caption: String) {
        let string = caption as NSString
        let text = string.length > 0 && string.character(at: 0) == 0x0A ? string.substring(from: 1) : caption
        self.text = NSAttributedString.initialize(string: text, color: .white, font: .normal(.text))
    }

    var size: CGSize {
        return layout?.size ?? .zero
    }

    func measure(width: CGFloat) {
        layout = TextSystem.shapeAttributedText(text, maxWidth: width, alignment: .natural)
    }
}
