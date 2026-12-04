import CoreGraphics

func walletInfoParagraphTextY(iconMidY: CGFloat, textHeight: CGFloat, topInset: CGFloat) -> CGFloat {
    if textHeight <= 20 {
        return iconMidY - textHeight / 2 + 1
    }
    return topInset
}
