import Foundation

package enum GalleryCaptionScroll {
    package static let defaultInset = CGSize(width: 5, height: 5)

    package static func panelSize(content: CGSize, inset: CGSize = defaultInset) -> CGSize {
        CGSize(width: content.width + inset.width * 2, height: min(120, content.height) + inset.height * 2)
    }

    package static func documentHeight(content: CGSize, inset: CGSize = defaultInset) -> CGFloat {
        content.height + inset.height * 2
    }

    package static func contentRect(content: CGSize, offset: CGFloat, top: CGFloat = 0, inset: CGSize = defaultInset) -> CGRect {
        CGRect(x: inset.width, y: top + inset.height - offset, width: content.width, height: content.height)
    }
}

package enum GalleryCaptionFold {
    package static func target(base: CGRect, delta: CGFloat) -> CGRect {
        var rect = base.offsetBy(dx: 0, dy: delta)
        rect.size.height += delta
        return rect
    }

    package static func insets(of box: CGRect, in union: CGRect) -> (top: CGFloat, bottom: CGFloat) {
        (union.maxY - box.maxY, box.minY - union.minY)
    }
}
