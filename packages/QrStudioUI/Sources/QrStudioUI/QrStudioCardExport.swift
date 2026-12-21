import CoreGraphics
import Foundation

func qrStudioCardGradientColors(_ colors: [QrStudioColor]) -> [QrStudioColor] {
    let dimmed = colors.map { QrStudioColor.mix($0, QrStudioColor(0.0, 0.0, 0.0), 0.3) }
    return dimmed.count == 1 ? [dimmed[0], dimmed[0]] : dimmed
}

func qrStudioCardGradient(_ colors: [QrStudioColor]) -> [CGColor] {
    qrStudioCardGradientColors(colors).map(\.cgColor)
}

struct QrStudioCardState {
    let size: CGSize
    let ink: QrStudioColor
    let fillColors: [QrStudioColor]?
    let username: QrStudioUsernameLabel?
}

enum QrStudioCardExport {
    static func image(state: QrStudioCardState, code: QrStudioCodeView, scale: CGFloat, plane: CGImage?) -> CGImage? {
        let size = state.size
        guard size.width > 0.0, size.height > 0.0, scale > 0.0 else { return nil }
        let gradient = state.fillColors.flatMap { colors in
            colors.isEmpty ? nil : CGGradient(colorsSpace: qrStudioSRGB, colors: qrStudioCardGradient(colors) as CFArray, locations: nil)
        }
        let codeOrigin = QrStudioCardMetrics.codeOrigin
        let usernameImage = state.username?.image(color: state.ink, scale: scale)

        return qrStudioRenderFlippedImage(size: size, scale: scale) { context in
            context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: QrStudioCardMetrics.cornerRadius, cornerHeight: QrStudioCardMetrics.cornerRadius, transform: nil))
            context.setFillColor(CGColor(gray: 1.0, alpha: 1.0))
            context.fillPath()

            func drawGradient(clippedBy clip: () -> Void) {
                guard let gradient else { return }
                context.saveGState()
                clip()
                context.scaleBy(x: size.width, y: size.height)
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 1.0, y: 1.0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                context.restoreGState()
            }

            if let paths = code.paths {
                let shapes: [(CGPath, CGPathFillRule)] = [
                    (paths.body, .winding), (paths.frames, .evenOdd), (paths.balls, .winding),
                    (CGPath(ellipseIn: code.logoFrame, transform: nil), .winding),
                ]
                context.saveGState()
                context.translateBy(x: codeOrigin.x, y: codeOrigin.y)
                context.setFillColor(state.ink.cgColor)
                for (path, rule) in shapes { context.addPath(path); context.fillPath(using: rule) }
                for (path, rule) in shapes {
                    drawGradient {
                        context.addPath(path)
                        context.clip(using: rule)
                        context.translateBy(x: -codeOrigin.x, y: -codeOrigin.y)
                    }
                }
                context.restoreGState()

                if let planeImage = plane ?? code.planeImage {
                    qrStudioDrawFlipped(planeImage, in: code.planeFrame.offsetBy(dx: codeOrigin.x, dy: codeOrigin.y), context: context)
                }
            }

            if let frame = state.username?.frame, let usernameImage {
                qrStudioDrawFlipped(usernameImage, in: frame, context: context)
                drawGradient {
                    context.translateBy(x: frame.minX, y: frame.maxY)
                    context.scaleBy(x: 1.0, y: -1.0)
                    context.clip(to: CGRect(origin: .zero, size: frame.size), mask: usernameImage)
                    context.scaleBy(x: 1.0, y: -1.0)
                    context.translateBy(x: -frame.minX, y: -frame.maxY)
                }
            }
        }
    }
}
