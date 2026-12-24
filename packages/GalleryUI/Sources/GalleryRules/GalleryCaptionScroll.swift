enum GalleryCaptionScroll {
    static let inset: CGFloat = 5

    static func panelSize(content: CGSize) -> CGSize {
        CGSize(width: content.width + inset * 2, height: min(120, content.height) + inset * 2)
    }

    static func documentHeight(content: CGSize) -> CGFloat {
        content.height + inset * 2
    }

    static func contentRect(content: CGSize, offset: CGFloat, top: CGFloat = 0) -> CGRect {
        CGRect(x: inset, y: top + inset - offset, width: content.width, height: content.height)
    }
}

enum GalleryCaptionFold {
    static func target(base: CGRect, delta: CGFloat) -> CGRect {
        var rect = base.offsetBy(dx: 0, dy: delta)
        rect.size.height += delta
        return rect
    }

    static func insets(of box: CGRect, in union: CGRect) -> (top: CGFloat, bottom: CGFloat) {
        (union.maxY - box.maxY, box.minY - union.minY)
    }
}

func shouldRemoveGalleryCaptionAfterFade(completed: Bool, fadeGeneration: Int, currentGeneration: Int) -> Bool {
    completed && fadeGeneration == currentGeneration
}
