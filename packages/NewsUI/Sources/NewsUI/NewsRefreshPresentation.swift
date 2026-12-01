import Foundation

struct NewsRefreshPresentation {
    static let diameter: CGFloat = 44
    static let activationDistance: CGFloat = 13.5
    static let topInset: CGFloat = 8

    let progress: CGFloat
    let scale: CGFloat
    let opacity: CGFloat

    init(gap: CGFloat) {
        progress = min(1, max(0, gap / NewsRefreshPresentation.activationDistance))
        let remaining = 1 - progress
        scale = 1 - 0.14 * remaining * remaining * remaining
        let fade = min(1, progress * 4)
        opacity = fade * fade * (3 - 2 * fade)
    }
}
