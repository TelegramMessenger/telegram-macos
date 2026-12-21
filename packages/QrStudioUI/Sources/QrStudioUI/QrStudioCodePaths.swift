import Foundation
import CoreGraphics

private func addRoundedRect(_ path: CGMutablePath, rect: CGRect, topLeft: CGFloat, topRight: CGFloat, bottomRight: CGFloat, bottomLeft: CGFloat) {
    path.move(to: CGPoint(x: rect.minX + topLeft, y: rect.minY))
    path.addLine(to: CGPoint(x: rect.maxX - topRight, y: rect.minY))
    if topRight > 0.0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + topRight), radius: topRight) }
    path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRight))
    if bottomRight > 0.0 { path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - bottomRight, y: rect.maxY), radius: bottomRight) }
    path.addLine(to: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY))
    if bottomLeft > 0.0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - bottomLeft), radius: bottomLeft) }
    path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topLeft))
    if topLeft > 0.0 { path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + topLeft, y: rect.minY), radius: topLeft) }
    path.closeSubpath()
}

struct QrStudioCodePaths {
    let body: CGPath
    let frames: CGPath
    let balls: CGPath
    let logoDiameter: CGFloat

    static func logoRadius(size: Int) -> CGFloat { CGFloat(size) * 0.135 }

    static func isInLogo(x: Int, y: Int, size: Int) -> Bool {
        let center = CGFloat(size - 1) / 2.0
        return hypot(CGFloat(x) - center, CGFloat(y) - center) < self.logoRadius(size: size) + 0.5
    }

    init(matrix: QrCodeMatrix, side: CGFloat) {
        let size = matrix.size
        let unit = side / CGFloat(max(size, 1))
        func dark(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && y >= 0 && x < size && y < size && !QrCodeMatrix.isEye(x: x, y: y, size: size) && !Self.isInLogo(x: x, y: y, size: size) && matrix[x, y]
        }

        let body = CGMutablePath(), convex = unit / 3.0, concave = unit / 4.0
        for y in 0 ..< size {
            for x in 0 ..< size {
                let originX = CGFloat(x) * unit, originY = CGFloat(y) * unit
                if dark(x, y) {
                    let l = dark(x - 1, y), r = dark(x + 1, y), t = dark(x, y - 1), b = dark(x, y + 1)
                    addRoundedRect(body, rect: CGRect(x: originX, y: originY, width: unit, height: unit), topLeft: (l || t) ? 0 : convex, topRight: (r || t) ? 0 : convex, bottomRight: (r || b) ? 0 : convex, bottomLeft: (l || b) ? 0 : convex)
                } else {
                    for (dx, dy) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] where dark(x + dx, y) && dark(x, y + dy) && dark(x + dx, y + dy) {
                        let cx = dx < 0 ? originX : originX + unit, cy = dy < 0 ? originY : originY + unit
                        body.move(to: CGPoint(x: cx, y: cy))
                        body.addLine(to: CGPoint(x: cx + CGFloat(-dx) * concave, y: cy))
                        body.addQuadCurve(to: CGPoint(x: cx, y: cy + CGFloat(-dy) * concave), control: CGPoint(x: cx, y: cy))
                        body.closeSubpath()
                    }
                }
            }
        }

        let frames = CGMutablePath(), balls = CGMutablePath()
        if size >= 21 {
            for eye in matrix.eyes {
                let outer = CGRect(x: CGFloat(eye.x) * unit, y: CGFloat(eye.y) * unit, width: unit * 7.0, height: unit * 7.0)
                frames.addPath(CGPath(roundedRect: outer, cornerWidth: unit * 2.1, cornerHeight: unit * 2.1, transform: nil))
                frames.addPath(CGPath(roundedRect: outer.insetBy(dx: unit, dy: unit), cornerWidth: unit * 1.2, cornerHeight: unit * 1.2, transform: nil))
                let ball = CGRect(x: CGFloat(eye.x + 2) * unit, y: CGFloat(eye.y + 2) * unit, width: unit * 3.0, height: unit * 3.0)
                balls.addPath(CGPath(roundedRect: ball, cornerWidth: unit * 0.9, cornerHeight: unit * 0.9, transform: nil))
            }
        }

        self.body = body
        self.frames = frames
        self.balls = balls
        self.logoDiameter = size > 0 ? side * (Self.logoRadius(size: size) * 2.0 - 1.3) / CGFloat(size) : 0.0
    }
}

enum QrStudioCardMetrics {
    static let width: CGFloat = 300.0
    static let cornerRadius: CGFloat = 40.0
    static let codeSide: CGFloat = 200.0
    static let codeOrigin = CGPoint(x: (width - codeSide) * 0.5, y: 50.0)
    static let pillReserve: CGFloat = 40.0
    static let groupShift: CGFloat = -9.5

    static func height(showsUsername: Bool) -> CGFloat {
        250.0 + (showsUsername ? 69.0 : 50.0)
    }

    static func cardCenterY(screenHeight: CGFloat, showsUsername: Bool) -> CGFloat {
        let cardHeight = self.height(showsUsername: showsUsername)
        return screenHeight / 2.0 + self.groupShift - (cardHeight + self.pillReserve) / 2.0 + cardHeight / 2.0
    }
}
