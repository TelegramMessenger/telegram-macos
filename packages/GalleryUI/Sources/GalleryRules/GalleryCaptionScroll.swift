import Foundation

package enum GalleryCaptionScroll {
    package static let inset: CGFloat = 5

    package static func panelSize(content: CGSize) -> CGSize {
        CGSize(width: content.width + inset * 2, height: min(120, content.height) + inset * 2)
    }

    package static func documentHeight(content: CGSize) -> CGFloat {
        content.height + inset * 2
    }

    package static func contentRect(content: CGSize, offset: CGFloat, top: CGFloat = 0) -> CGRect {
        CGRect(x: inset, y: top + inset - offset, width: content.width, height: content.height)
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

package func shouldRemoveGalleryCaptionAfterFade(completed: Bool, fadeGeneration: Int, currentGeneration: Int) -> Bool {
    completed && fadeGeneration == currentGeneration
}
