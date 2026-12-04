import Foundation
import Cocoa
import TGUIKit

func qrStudioCardGradientColors(_ colors: [QrStudioColor]) -> [QrStudioColor] {
    let dimmed = colors.map { QrStudioColor.mix($0, QrStudioColor(0.0, 0.0, 0.0), 0.3) }
    if dimmed.count == 1 {
        return [dimmed[0], dimmed[0]]
    }
    return dimmed
}

func qrStudioCardGradient(_ colors: [QrStudioColor]) -> [CGColor] {
    return qrStudioCardGradientColors(colors).map { $0.cgColor }
}

struct QrStudioCardState {
    let size: CGSize
    let ink: QrStudioColor
    let fillColors: [QrStudioColor]?
    let username: QrStudioUsernameLabel?
}

enum QrStudioCardExport {
    private static func drawGradient(_ colors: [CGColor], size: CGSize, context: CGContext) {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else {
            return
        }
        context.saveGState()
        context.scaleBy(x: size.width, y: size.height)
        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 1.0, y: 1.0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.restoreGState()
    }

    static func image(state: QrStudioCardState, code: QrStudioCodeView, scale: CGFloat, plane: CGImage?) -> CGImage? {
        let size = state.size
        guard size.width > 0.0, size.height > 0.0, scale > 0.0 else {
            return nil
        }
        let ink = state.ink
        var gradientColors: [CGColor]?
        if let fillColors = state.fillColors, !fillColors.isEmpty {
            gradientColors = qrStudioCardGradient(fillColors)
        }
        let codeOrigin = QrStudioCardMetrics.codeOrigin
        let paths = code.paths
        let logoFrame = code.logoFrame
        let planeFrame = code.planeFrame.offsetBy(dx: codeOrigin.x, dy: codeOrigin.y)
        var planeImage: CGImage?
        if paths != nil {
            planeImage = plane ?? code.planeImage
        }
        let usernameLayout = state.username
        let usernameImage = usernameLayout?.image(color: ink.nsColor, scale: scale)

        return qrStudioRenderFlippedImage(size: size, scale: scale, { context in
            let bounds = CGRect(origin: CGPoint(), size: size)
            context.addPath(CGPath(roundedRect: bounds, cornerWidth: QrStudioCardMetrics.cornerRadius, cornerHeight: QrStudioCardMetrics.cornerRadius, transform: nil))
            context.setFillColor(NSColor.white.cgColor)
            context.fillPath()

            if let paths {
                let shapes: [(CGPath, CGPathFillRule)] = [
                    (paths.body, .winding),
                    (paths.frames, .evenOdd),
                    (paths.balls, .winding),
                    (CGPath(ellipseIn: logoFrame, transform: nil), .winding)
                ]
                context.saveGState()
                context.translateBy(x: codeOrigin.x, y: codeOrigin.y)
                context.setFillColor(ink.cgColor)
                for (path, rule) in shapes {
                    context.addPath(path)
                    context.fillPath(using: rule)
                }
                context.restoreGState()

                if let gradientColors {
                    for (path, rule) in shapes {
                        context.saveGState()
                        context.translateBy(x: codeOrigin.x, y: codeOrigin.y)
                        context.addPath(path)
                        context.clip(using: rule)
                        context.translateBy(x: -codeOrigin.x, y: -codeOrigin.y)
                        QrStudioCardExport.drawGradient(gradientColors, size: size, context: context)
                        context.restoreGState()
                    }
                }

                if let planeImage {
                    qrStudioDrawFlipped(planeImage, in: planeFrame, context: context)
                }
            }

            if let usernameLayout, let usernameImage {
                let frame = usernameLayout.frame
                qrStudioDrawFlipped(usernameImage, in: frame, context: context)
                if let gradientColors {
                    context.saveGState()
                    context.translateBy(x: frame.minX, y: frame.maxY)
                    context.scaleBy(x: 1.0, y: -1.0)
                    context.clip(to: CGRect(origin: CGPoint(), size: frame.size), mask: usernameImage)
                    context.scaleBy(x: 1.0, y: -1.0)
                    context.translateBy(x: -frame.minX, y: -frame.maxY)
                    QrStudioCardExport.drawGradient(gradientColors, size: size, context: context)
                    context.restoreGState()
                }
            }
        })
    }
}
