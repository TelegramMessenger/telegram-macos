import AppKit
import CoreGraphics
import InputDataUI

struct QrStudioExportPatternItem {
    enum Content: Equatable {
        case sticker(Int)
        case symbol
        case model
    }

    var content: Content
    var point: CGPoint
    var side: CGFloat
    var degrees: Double
    var hash: Double
}

struct QrStudioExportScene {
    enum Background {
        case mesh([QrStudioColor])
        case image(CGImage)
        case emoji(colors: [QrStudioColor], stickers: [QrStudioExportSticker], items: [QrStudioExportPatternItem])
        case gift(inner: QrStudioColor, outer: QrStudioColor, symbol: CGImage?, model: QrStudioExportSticker?, items: [QrStudioExportPatternItem])
    }

    var background: Background
    var card: CGImage
    var screenSize: CGSize
    var screenCard: CGRect
    var isLight: Bool
}

func qrStudioTinted(_ image: CGImage, color: NSColor) -> CGImage? {
    qrStudioBitmapImage(width: image.width, height: image.height) { context in
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(rect)
    }
}

private func qrStudioDrawMesh(_ colors: [QrStudioColor], in bounds: CGRect, context: CGContext) {
    let pixels = qrStudioMeshPixels(colors: colors, width: 72, height: 128, circularMask: false)
    if let mesh = qrStudioPixelsImage(pixels, width: 72, height: 128, premultipliedAlpha: false) {
        qrStudioDrawFlipped(mesh, in: bounds, context: context)
    }
}

func qrStudioExportImage(_ scene: QrStudioExportScene, canvas: QrStudioExportCanvas) -> CGImage? {
    let size = canvas.size
    let pixel = canvas.pixelSize
    return qrStudioBitmapImage(width: Int(pixel.width), height: Int(pixel.height), opaque: true) { context in
        context.translateBy(x: 0.0, y: pixel.height)
        context.scaleBy(x: pixel.width / size.width, y: -pixel.height / size.height)
        context.interpolationQuality = .high
        let card = QrStudioExportLayout.cardRect(canvas: size, cardSize: scene.screenCard.size, screenSize: scene.screenSize, screenCard: scene.screenCard)
        let bounds = CGRect(origin: .zero, size: size)
        let k = card.width / max(1.0, scene.screenCard.width)
        let squeeze = QrStudioEdgeSqueeze(size: size)
        let motion = LoomMotionPlan("qr.motion", bundle: .module)

        func draw(_ item: QrStudioExportPatternItem, image: @autoclosure () -> CGImage?) {
            let (point, scale) = squeeze.apply(QrStudioExportLayout.map(item.point, screenCard: scene.screenCard, card: card))
            let alpha = squeeze.alpha(scale)
            guard alpha > 0.0, let picture = image() else { return }
            let side = item.side * k * scale
            context.saveGState()
            context.translateBy(x: point.x, y: point.y)
            context.rotate(by: CGFloat(item.degrees * Double.pi / 180.0))
            context.scaleBy(x: 1.0, y: -1.0)
            if alpha < 1.0 { context.setAlpha(CGFloat(alpha)) }
            context.draw(picture, in: CGRect(x: -side * 0.5, y: -side * 0.5, width: side, height: side))
            context.restoreGState()
        }

        switch scene.background {
        case let .mesh(colors):
            qrStudioDrawMesh(colors, in: bounds, context: context)
        case let .image(image):
            let imageSize = CGSize(width: CGFloat(image.width), height: CGFloat(image.height))
            let fill = max(size.width / imageSize.width, size.height / imageSize.height)
            let drawSize = CGSize(width: imageSize.width * fill, height: imageSize.height * fill)
            qrStudioDrawFlipped(image, in: CGRect(x: (size.width - drawSize.width) * 0.5, y: (size.height - drawSize.height) * 0.5, width: drawSize.width, height: drawSize.height), context: context)
        case let .emoji(colors, stickers, items):
            qrStudioDrawMesh(colors, in: bounds, context: context)
            for item in items {
                guard case let .sticker(index) = item.content, stickers.indices.contains(index) else { continue }
                draw(item, image: stickers[index].image(group: qrStudioPhaseGroup(hash: item.hash), at: 0.0, motion: motion))
            }
        case let .gift(inner, outer, symbol, model, items):
            let center = QrStudioExportLayout.map(CGPoint(x: scene.screenSize.width * 0.5, y: scene.screenSize.height * 0.5), screenCard: scene.screenCard, card: card)
            context.setFillColor(outer.cgColor)
            context.fill(bounds)
            if let disc = qrStudioGiftDisc(inner: inner, outer: outer) {
                qrStudioDrawFlipped(disc, in: qrStudioGiftDiscRect(center: center, scale: k), context: context)
            }
            if let symbol {
                for item in items where item.content == .symbol { draw(item, image: symbol) }
            }
            if let model {
                for item in items where item.content == .model {
                    draw(item, image: model.image(group: qrStudioPhaseGroup(hash: item.hash), at: 0.0, motion: motion))
                }
            }
        }

        context.setShadow(offset: CGSize(width: 0.0, height: -12.0 * k * canvas.scale), blur: 22.0 * k * canvas.scale, color: NSColor.black.withAlphaComponent(scene.isLight ? 0.12 : 0.08).cgColor)
        qrStudioDrawFlipped(scene.card, in: card, context: context)
    }
}
