import Foundation
import CoreGraphics

struct QrStudioSheetGeometry: Equatable {
    static let searchVisible: CGFloat = 146.0
    static let topRadius: CGFloat = 27.0

    let screen: CGSize
    let capsule: CGRect
    let sheet: CGRect
    let bottomRadius: CGFloat

    init(screen: CGSize, safeBottom: CGFloat, capsuleWidth: CGFloat, bottomCornerRadius: CGFloat) {
        self.screen = screen
        let height = (screen.height * 342.0 / 874.0).rounded()
        self.sheet = CGRect(x: 0.0, y: screen.height - height, width: screen.width, height: height)
        self.capsule = CGRect(x: ((screen.width - capsuleWidth) / 2.0).rounded(.down), y: screen.height - safeBottom - 44.0, width: capsuleWidth, height: 44.0)
        self.bottomRadius = bottomCornerRadius
    }

    var travel: CGFloat {
        return self.capsule.minY - self.sheet.minY
    }

    func searchLift(keyboard: CGFloat) -> CGFloat {
        return keyboard > 0.0 ? max(0.0, keyboard + QrStudioSheetGeometry.searchVisible - self.sheet.height) : 0.0
    }

    func frame(rise: CGFloat, spread: CGFloat, pull: CGFloat, lift: CGFloat) -> CGRect {
        let target = self.sheet.offsetBy(dx: 0.0, dy: pull - lift)
        let top = self.capsule.minY + (target.minY - self.capsule.minY) * rise
        let bottom = self.capsule.maxY + (target.maxY - self.capsule.maxY) * rise
        let width = self.capsule.width + (self.sheet.width - self.capsule.width) * spread
        let mid = self.capsule.midX + (self.sheet.midX - self.capsule.midX) * spread
        return CGRect(x: mid - width / 2.0, y: top, width: max(width, 1.0), height: max(bottom - top, 1.0))
    }

    func corners(rise: CGFloat, frame: CGRect) -> (top: CGFloat, bottom: CGFloat) {
        let k = QrStudioSheetGeometry.smooth(rise / 0.6)
        let radius = self.capsule.height / 2.0
        let limit = min(frame.width / 2.0, frame.height / 2.0)
        return (
            min(radius + (QrStudioSheetGeometry.topRadius - radius) * k, limit),
            min(radius + (self.bottomRadius - radius) * k, limit)
        )
    }

    static func phases(grown: CGFloat) -> (icons: CGFloat, glass: CGFloat, background: CGFloat, content: CGFloat) {
        return (
            1.0 - self.smooth(grown / 0.1),
            1.0 - self.smooth((grown - 0.04) / 0.18),
            self.smooth((grown - 0.02) / 0.18),
            self.smooth((grown - 0.1) / 0.3)
        )
    }

    static func raise(card: CGFloat, groupY: CGFloat, panelTop: CGFloat, gap: CGFloat) -> (fit: CGFloat, lift: CGFloat) {
        let below: CGFloat = 40.0
        let fit = min(1.0, max(0.4, (panelTop - gap - below - 108.0) / card))
        let top = panelTop - gap - below - card * fit
        let restTop = groupY - (card + below) / 2.0
        return (fit, min(0.0, top - restTop - card * (1.0 - fit)))
    }

    private static func smooth(_ value: CGFloat) -> CGFloat {
        let x = min(1.0, max(0.0, value))
        return x * x * (3.0 - 2.0 * x)
    }
}
