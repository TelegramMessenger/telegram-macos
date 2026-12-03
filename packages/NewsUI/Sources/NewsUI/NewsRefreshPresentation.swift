import Foundation

struct NewsRefreshPresentation {
    static let activationDistance: CGFloat = 13.5

    let progress: CGFloat
    let scale: CGFloat
    let opacity: CGFloat
    let ringOpacity: CGFloat

    init(gap: CGFloat) {
        progress = min(1, max(0, gap / NewsRefreshPresentation.activationDistance))
        let remaining = 1 - progress
        scale = 1 - 0.14 * remaining * remaining * remaining
        let fade = min(1, progress * 4)
        opacity = fade * fade * (3 - 2 * fade)
        ringOpacity = min(max((progress - 0.05) / 0.2, 0), 1)
    }
}
